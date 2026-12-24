import Foundation
import Testing

@testable import Digues

@MainActor
struct ChatHeaderSettingsTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "dev.ondori.Digues.ChatHeaderSettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test func defaultsToClassicWithAudioAndVideoCallButtons() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = ChatHeaderSettings(defaults: defaults)
        #expect(settings.style == .classic)
        #expect(settings.actions == [.audioCall, .videoCall])
        #expect(settings.isAtLimit)
        #expect(settings.isDefault)
        #expect(ChatHeaderStyle.allCases == [.classic, .centered, .capsule])
    }

    @Test func enforcesTwoButtonCapAndPersistsAcrossReloads() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = ChatHeaderSettings(defaults: defaults)
        // Third action is rejected while 2 are active.
        settings.setEnabled(true, for: .search)
        #expect(settings.actions == [.audioCall, .videoCall])

        // Turning one off lets another be enabled, kept in canonical order.
        settings.setEnabled(false, for: .videoCall)
        settings.setEnabled(true, for: .mute)
        settings.style = .capsule
        #expect(!settings.isDefault)
        #expect(settings.actions == [.audioCall, .mute])

        let reloaded = ChatHeaderSettings(defaults: defaults)
        #expect(reloaded.style == .capsule)
        #expect(reloaded.actions == [.audioCall, .mute])

        defaults.set("invalid-style", forKey: ChatHeaderSettings.styleKey)
        defaults.set(["unknown", "search", "search", "videoCall", "mute"], forKey: ChatHeaderSettings.actionsKey)
        let fallback = ChatHeaderSettings(defaults: defaults)
        #expect(fallback.style == .classic)
        #expect(fallback.actions == [.videoCall, .search])

        fallback.reset()
        #expect(fallback.style == .classic)
        #expect(fallback.actions == [.audioCall, .videoCall])
        #expect(fallback.isDefault)
    }

    @Test(
        arguments: [
            // Style, enabled actions, canCall, canSearch, canMute, expected
            (
                ChatHeaderStyle.centered, [ChatHeaderAction.audioCall, .videoCall], true, true, true,
                [ChatHeaderAction.audioCall, .videoCall]
            ),
            (ChatHeaderStyle.centered, [.audioCall, .videoCall], false, true, true, []),
            (ChatHeaderStyle.centered, [.search, .mute], false, true, true, [.search, .mute]),
            (ChatHeaderStyle.centered, [.search, .mute], false, true, false, [.search]),
            (ChatHeaderStyle.centered, [.search, .mute], false, false, false, []),
            (ChatHeaderStyle.capsule, [.audioCall, .search], true, true, true, [.audioCall, .search]),
            (ChatHeaderStyle.classic, [.audioCall, .videoCall], true, true, true, []),
            (ChatHeaderStyle.classic, [.search, .mute], false, true, true, []),
        ]
    )
    func resolvedActionsRespectsStyleLimitAndChatCapabilities(
        style: ChatHeaderStyle,
        enabled: [ChatHeaderAction],
        canCall: Bool,
        canSearch: Bool,
        canMute: Bool,
        expected: [ChatHeaderAction]
    ) {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = ChatHeaderSettings(defaults: defaults)
        for action in ChatHeaderAction.allCases {
            settings.setEnabled(false, for: action)
        }
        settings.style = style
        for action in enabled {
            settings.setEnabled(true, for: action)
        }
        #expect(settings.resolvedActions(canCall: canCall, canSearch: canSearch, canMute: canMute) == expected)
    }
}
