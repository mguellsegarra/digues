import Foundation
import SwiftUI
import Testing

@testable import Digues

@MainActor
struct ChatThemeTests {
    @Test func legacyAppearanceRemainsTheHomeTheme() throws {
        let data = Data(
            """
            {"followsSystem":false,"lightTheme":"day","darkTheme":"nightBlue","fixedTheme":"night",
             "accents":{"night":13132850},"backgrounds":{},"chats":{"7:24":{"accent":"rose"}}}
            """.utf8)
        var settings = try JSONDecoder().decode(AppearanceSettings.self, from: data)
        let home = settings.theme(.night)
        #expect(home.accent.rgbHex == 13_132_850)
        #expect(settings.currentStyleID == ChatThemeChoice.home.id)
        settings.selectStyle("spring")
        let spring = settings.theme(.night)
        #expect(spring.accent != home.accent)
        #expect(spring.bubbles.outgoingFillColors.count == 2)
        #expect(spring.wallpaper.patternId == "botanical")
        #expect(settings.theme(.night, chat: "7:24").accent != spring.accent)
        settings.selectStyle(ChatThemeChoice.home.id)
        #expect(settings.theme(.night) == home)
        #expect(settings.fixedTheme == .night)
    }

    @Test func aNamedThemeKeepsItsOwnEditsInBothAppearances() throws {
        var settings = AppearanceSettings()
        settings.selectStyle("snow")
        settings.setBackground(.solid(0x2A3656), .night, chat: nil)
        let original = ThemePaint(settings, preset: .classic)
        var draft = original
        draft.messages = [0xFFE9B0]
        draft.apply(changesFrom: original, to: &settings, preset: .classic)
        settings.saveStyle(named: "Snow at dusk")
        let saved = try #require(settings.savedStyles?.first)
        #expect(settings.theme(.classic).bubbles.outgoingFill.rgbHex == 0xFFE9B0)
        #expect(settings.background(.night, chat: nil) == .solid(0x2A3656))
        settings.setBackground(.solid(0x172842), .night, chat: nil)
        settings.selectStyle("snow")
        #expect(settings.background(.night, chat: nil) == .solid(0x2A3656))
        settings = try JSONDecoder().decode(AppearanceSettings.self, from: JSONEncoder().encode(settings))
        settings.selectStyle(saved.id)
        #expect(settings.baseStyle(for: saved.id).id == "snow")
        #expect(settings.background(.night, chat: nil) == .solid(0x172842))
        settings.removeStyle(saved)
        #expect(settings.currentStyleID == ChatThemeChoice.home.id)
        #expect(settings.backgrounds.keys.allSatisfy { !$0.hasPrefix(saved.id) })
    }

    @Test func themeFilesRoundTripColorsAndRejectLocalPhotoReferences() throws {
        var settings = AppearanceSettings()
        settings.selectStyle("spring")
        settings.saveStyle(named: "Spring at night")
        let style = try #require(settings.savedStyles?.first)
        let file = ChatThemeFile(style: style, settings: settings)
        let bytes = try JSONEncoder().encode(file)
        #expect(try ChatThemeFile.decode(bytes).settings.theme(.night) == settings.theme(.night))
        var object = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var paints = try #require(object["paints"] as? [String: [String: Any]])
        paints["night"]?["background"] = ["photo": ["file": "foreign.jpg", "blurred": false, "dimmed": false]]
        object["paints"] = paints
        let photo = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: CocoaError.self) { try ChatThemeFile.decode(photo) }
    }
}
