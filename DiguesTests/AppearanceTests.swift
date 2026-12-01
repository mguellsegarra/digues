import Foundation
import SwiftUI
import Testing

@testable import Digues

@MainActor
struct AppearanceTests {
    @Test func settingsSurviveAnEncodeDecodeRoundTrip() throws {
        var settings = AppearanceSettings()
        settings.followsSystem = false
        settings.fixedTheme = .nightBlue
        settings.accents = ["nightBlue": 0x007AFF]
        settings.backgrounds = [
            "classic": .pattern(id: "doodles", colors: [0x112233, 0x445566], intensity: -0.4),
            "day": .gradient(colors: [0xFFFFFF, 0x000000]),
            "night": .photo(file: "a.jpg", blurred: true, dimmed: false),
            "nightBlue": .solid(0x123456),
        ]
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppearanceSettings.self, from: data) == settings)
    }

    @Test func storePersistsAndFallsBackOnUnreadableData() {
        let defaults = UserDefaults(suiteName: "AppearanceTests-\(UUID().uuidString)")!
        // Changing settings prunes the photo directory: never the app's own.
        let photos = FileManager.default.temporaryDirectory.appending(path: "AppearanceTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: photos) }
        func open() -> AppearanceStore { AppearanceStore(defaults: defaults, photoDirectory: photos) }
        let store = open()
        store.settings.accents["day"] = 0xE5484D
        #expect(open().settings.accents["day"] == 0xE5484D)

        defaults.set(Data("nonsense".utf8), forKey: AppearanceStore.defaultsKey)
        #expect(open().settings == AppearanceSettings())
    }

    @Test func systemModeFollowsTheAppearanceAndFixedModeDoesNot() {
        var settings = AppearanceSettings()
        settings.lightTheme = .day
        settings.darkTheme = .nightBlue
        #expect(settings.preset(isDark: false) == .day)
        #expect(settings.preset(isDark: true) == .nightBlue)
        #expect(settings.colorScheme == nil)

        settings.followsSystem = false
        settings.fixedTheme = .night
        #expect(settings.preset(isDark: false) == .night)
        #expect(settings.preset(isDark: true) == .night)
        #expect(settings.colorScheme == .dark)
    }

    @Test func selectingAThemeForTheOtherAppearanceFixesIt() {
        var settings = AppearanceSettings()
        settings.select(.day, currentlyDark: false)
        #expect(settings.followsSystem && settings.lightTheme == .day)

        settings.select(.nightBlue, currentlyDark: false)
        #expect(!settings.followsSystem && settings.fixedTheme == .nightBlue)

        settings.setFollowsSystem(true, currentlyDark: false)
        #expect(settings.followsSystem && settings.darkTheme == .nightBlue && settings.lightTheme == .day)
        settings.setFollowsSystem(false, currentlyDark: false)
        #expect(settings.fixedTheme == .day)
    }

    @Test func accentOverrideRetintsAccentTokens() {
        let blue = Color(hex: 0x007AFF)
        var settings = AppearanceSettings()
        settings.accents = ["classic": 0x007AFF, "day": 0x007AFF, "night": 0x007AFF]

        let classic = settings.theme(.classic)
        #expect(classic.accent == blue)
        #expect(classic.chatList.unreadBadgeActiveBackground == blue)
        #expect(classic.composer.sendButtonBackground == blue)
        #expect(classic.bubbles.incomingAccentText == blue)
        // Every theme derives the outgoing bubble from the accent.
        #expect(classic.bubbles.outgoingFillColors != DiguesTheme.classic.bubbles.outgoingFillColors)
        #expect(settings.theme(.day).bubbles.outgoingFillColors != DiguesTheme.day.bubbles.outgoingFillColors)
        let night = settings.theme(.night)
        #expect(night.accent == blue)
        #expect(night.chrome.tabBarIconSelected == blue)
        #expect(night.bubbles.outgoingFillColors != DiguesTheme.night.bubbles.outgoingFillColors)
        // Tokens that never used the accent stay.
        #expect(night.chrome.tabBarLabelSelected == DiguesTheme.night.chrome.tabBarLabelSelected)

        #expect(AppearanceSettings().theme(.classic) == DiguesTheme.classic)
        // Each theme keeps its own accent: one without an entry is untouched.
        #expect(settings.theme(.nightBlue) == DiguesTheme.nightBlue)
    }

    @Test func backgroundsResolvePerTheme() {
        var settings = AppearanceSettings()
        settings.backgrounds["day"] = .solid(0x123456)
        settings.backgrounds["night"] = .gradient(colors: [0x111111, 0x222222])
        #expect(settings.theme(.day).wallpaper.kind == .solid)
        #expect(settings.theme(.day).wallpaper.baseBackground == Color(hex: 0x123456))
        #expect(settings.theme(.night).wallpaper.kind == .gradient)
        #expect(settings.theme(.classic).wallpaper == DiguesTheme.classic.wallpaper)

        // A missing photo or an empty gradient keeps the theme's own wallpaper.
        settings.backgrounds["day"] = .photo(file: "gone.jpg", blurred: false, dimmed: false)
        settings.backgrounds["night"] = .gradient(colors: [])
        #expect(settings.theme(.day).wallpaper == DiguesTheme.day.wallpaper)
        #expect(settings.theme(.night).wallpaper == DiguesTheme.night.wallpaper)

        let image = UIImage()
        settings.backgrounds["day"] = .photo(file: "here.jpg", blurred: true, dimmed: true)
        #expect(
            settings.theme(.day) { $0 == "here.jpg" ? image : nil }.wallpaper.kind
                == .photo(image, blurred: true, dimmed: true))
    }

    @Test func unknownPatternFallsBackToDefault() {
        #expect(WallpaperPattern.resolvedId("no-such-pattern") == WallpaperPattern.defaultId)
        #expect(WallpaperPattern.resolvedId(WallpaperPattern.defaultId) == WallpaperPattern.defaultId)
        #expect(WallpaperPattern.available.contains(WallpaperPattern.defaultId))

        var settings = AppearanceSettings()
        settings.backgrounds["classic"] = .pattern(id: "no-such-pattern", colors: [0xFFFFFF], intensity: 0.5)
        #expect(settings.theme(.classic).wallpaper.patternId == WallpaperPattern.defaultId)
    }

    @Test func themeDefaultsConvertBackToTheirBackground() {
        // The gallery marks the theme's own wallpaper as selected through this conversion.
        #expect(
            ChatBackground(DiguesTheme.classic.wallpaper)
                == .pattern(id: WallpaperPattern.defaultId, colors: [0xDBDDBB, 0x6BA587, 0xD5D88D, 0x88B884], intensity: 0.5))
        #expect(ChatBackground(DiguesTheme.day.wallpaper) == .solid(0xFFFFFF))
    }

    @Test func accentChoiceBringsItsWallpaperToPatternThemesOnly() {
        let teal = AccentChoice.all.first { $0.id == "teal" }!
        var settings = AppearanceSettings()
        settings.accents = ["classic": teal.light, "night": teal.dark, "day": teal.light]

        let classic = settings.theme(.classic)
        #expect(classic.wallpaper.meshColors == teal.lightMesh.map { Color(hex: $0) })
        #expect(classic.wallpaper.patternId == WallpaperPattern.resolvedId(teal.pattern))
        #expect(settings.theme(.night).wallpaper.meshColors == teal.darkMesh.map { Color(hex: $0) })
        // A plain wallpaper stays plain.
        #expect(settings.theme(.day).wallpaper == DiguesTheme.day.wallpaper)
        // A custom background still wins over the accent's.
        settings.backgrounds["classic"] = .solid(0x123456)
        #expect(settings.theme(.classic).wallpaper.kind == .solid)
    }

    @Test func chatStyleOverridesOnlyThatChat() {
        let violet = AccentChoice.all.first { $0.id == "violet" }!
        var settings = AppearanceSettings()
        settings.accents["classic"] = 0x007AFF
        let chat = AppearanceSettings.chatKey(accountId: 1, chatId: 10)
        settings.setChatAccent("violet", chat: chat)
        settings.setBackground(.solid(0x123456), .classic, chat: chat)

        let styled = settings.theme(.classic, chat: chat)
        #expect(styled.accent == Color(hex: violet.light))
        #expect(styled.wallpaper.kind == .solid)
        // The chat's accent follows the appearance, its background doesn't.
        #expect(settings.theme(.night, chat: chat).accent == Color(hex: violet.dark))
        #expect(settings.theme(.night, chat: chat).wallpaper.kind == .solid)
        // Other chats and the global theme keep the global settings.
        let other = AppearanceSettings.chatKey(accountId: 1, chatId: 11)
        #expect(settings.theme(.classic, chat: other) == settings.theme(.classic))
        #expect(settings.theme(.classic).accent == Color(hex: 0x007AFF))

        // Clearing both overrides forgets the chat.
        settings.setChatAccent(nil, chat: chat)
        settings.setBackground(nil, .classic, chat: chat)
        #expect(settings.chats.isEmpty)
    }
}
