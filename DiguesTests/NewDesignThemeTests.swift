import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

struct NewDesignThemeTests {
    @Test func allSixFamiliesPresentAndNoTerminal() {
        let families = NewDesignThemeFamily.allCases
        #expect(families.count == 6)
        #expect(families == [.digues, .tokyoNight, .catppuccin, .gruvbox, .monokai, .cyberpunk])
        #expect(!families.map(\.rawValue).contains("terminal"))
        #expect(NewDesignThemeFlavour.allCases.count == 18)
        #expect(NewDesignWallpaperCatalog.all.count == 16)
        #expect(NewDesignMode.allCases == [.system, .light, .dark])
    }

    @Test func bundledInterFontLoadsAllFourWeights() {
        DiguesInterFont.registerIfNeeded()
        for weight: UIFont.Weight in [.regular, .medium, .semibold, .bold] {
            let name = DiguesInterFont.postScriptName(for: weight)
            let loaded = UIFont(name: name, size: 17)
            #expect(loaded != nil, "Expected bundled Inter font weight \(name)")
        }
    }

    @Test(arguments: NewDesignThemeFlavour.allCases)
    func allAccentPairsMeetWCAGAAAndAlwaysUseWhiteOutgoingText(flavour: NewDesignThemeFlavour) {
        let p = flavour.palette
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.canvas) >= 4.5)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.surface) >= 4.5)

        let plainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: NewDesignWallpaperCatalog.noneId, flavour: flavour)
        let grainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: "cobalt-slate", flavour: flavour)

        for option in flavour.family.accentOptions {
            for wallpaper in [plainWallpaper, grainWallpaper] {
                let theme = flavour.theme(accentPair: option.pair, wallpaper: wallpaper)
                let outgoingFill = theme.bubbles.outgoingFillColors[0].rgbHex
                let outgoingInk = theme.bubbles.outgoingText.rgbHex
                let incomingFill = theme.bubbles.incomingFill.rgbHex

                #expect(outgoingInk == 0xFFFFFF)
                #expect(theme.bubbles.outgoingStroke == nil)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, outgoingFill) >= 5.5)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, theme.accentFill.rgbHex) >= 5.5)
                #expect(theme.chrome.tabBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.chatList.unreadBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.composer.sendButtonIcon.rgbHex == 0xFFFFFF)

                #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingAccentText.rgbHex, incomingFill) >= 4.5)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingSecondaryText.rgbHex, incomingFill) >= 4.5)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingFileTitle.rgbHex, incomingFill) >= 4.5)
                #expect(
                    NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingFileDescription.rgbHex, incomingFill) >= 4.5)
                for color in theme.bubbles.groupAuthorPalette {
                    #expect(NewDesignThemeCatalog.wcagContrastRatio(color.rgbHex, incomingFill) >= 4.5)
                }
            }
        }
    }

    @Test(arguments: [0xFFFF00 as UInt32, 0xBFFF00, 0x00FFFF, 0x05FFA1, 0xFFFFFF, 0x000000, 0x111111, 0x331144])
    func derivedCustomColorsStaySafeAndVisibleOnPureBlack(hex: UInt32) {
        let pair = NewDesignThemeCatalog.derivedAccentPair(from: hex)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, pair.deep) >= 5.5)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(pair.deep, 0x000000) > 1.8)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(pair.bright, 0x141414) >= 5.0)
    }

    @Test func appChromeStaysNeutralDiguesWhileChatUsesSelectedFamily() {
        var settings = AppearanceSettings()
        settings.designMode = .modern
        settings.newDesign = NewDesignAppearance(family: .gruvbox, mode: .light)

        let appTheme = settings.appTheme(isDark: false)
        let chatTheme = settings.chatTheme(isDark: false)
        #expect(appTheme.chatList.background.rgbHex == NewDesignThemeFlavour.diguesLight.palette.canvas)
        #expect(chatTheme.wallpaper.baseBackground.rgbHex != NewDesignThemeFlavour.diguesLight.palette.canvas)
        #expect(appTheme.accentFill.rgbHex == NewDesignThemeFamily.gruvbox.defaultAccentPair.deep)

        settings.newDesign = NewDesignAppearance(family: .cyberpunk, mode: .dark, pureBlack: true)
        let oledApp = settings.appTheme(isDark: true)
        let oledChat = settings.chatTheme(isDark: true)
        #expect(oledApp.chatList.background.rgbHex == 0x000000)
        #expect(oledChat.wallpaper.kind == .solid)
        #expect(oledChat.wallpaper.baseBackground.rgbHex == 0x000000)
        #expect(oledChat.bubbles.incomingFill.rgbHex == NewDesignThemeFlavour.cyberpunkOLED.palette.elevatedSurface)
    }

    @Test func tolerantDecoderPreservesClassicSettingsOnUnknownValuesAndMigratesLegacyOled() throws {
        let unknownFamily = Data(
            #"{"followsSystem":false,"lightTheme":"day","darkTheme":"night","fixedTheme":"day","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"family":"terminal","mode":"mystery","accentHex":16576010}}"#
                .utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: unknownFamily)
        #expect(!decoded.followsSystem)
        #expect(decoded.fixedTheme == .day)
        #expect(decoded.resolvedNewDesign.family == .digues)
        #expect(decoded.resolvedNewDesign.mode == .system)
        #expect(decoded.resolvedNewDesign.customAccentHex == 16_576_010)

        let legacyOled = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"family":"tokyoNight","mode":"oled"}}"#
                .utf8)
        let migrated = try JSONDecoder().decode(AppearanceSettings.self, from: legacyOled)
        #expect(migrated.resolvedNewDesign.family == .tokyoNight)
        #expect(migrated.resolvedNewDesign.mode == .dark)
        #expect(migrated.resolvedNewDesign.pureBlack)
    }

    @Test @MainActor func switchingDesignModePreservesClassicChatWallpaperPhoto() async throws {
        let suiteName = "digues.tests.newDesign.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-nd-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        let key = AppearanceSettings.chatKey(accountId: 1, chatId: 42)
        let png = try makeSampleImageData()
        let file = try await store.importPhoto(png)
        let classicBg = ChatBackground.photo(file: file, blurred: false, dimmed: false)
        try await store.persistPhoto(in: classicBg)
        store.settings.setBackground(classicBg, .classic, chat: key)

        let photoURL = tempDir.appending(path: file)
        try #require(FileManager.default.fileExists(atPath: photoURL.path))

        store.settings.designMode = .modern
        store.updateNewDesignChat(key) { $0.wallpaper = .preset("warm-sand") }
        store.updateNewDesignChat(key) { $0.wallpaper = .plain }
        store.updateNewDesignChat(key) {
            $0.family = nil
            $0.accentId = nil
            $0.customAccentHex = nil
            $0.wallpaper = nil
        }

        store.settings.designMode = .classic
        #expect(store.settings.chats[key]?.background == classicBg)
        #expect(FileManager.default.fileExists(atPath: photoURL.path))
    }

    @Test @MainActor func newDesignChatPhotoCleanupAndForgetAccount() async throws {
        let suiteName = "digues.tests.newDesignForget.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-nd-forget-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        let key1 = AppearanceSettings.chatKey(accountId: 1, chatId: 10)
        let key2 = AppearanceSettings.chatKey(accountId: 2, chatId: 20)

        let png = try makeSampleImageData()
        let file1 = try await store.importPhoto(png)
        try await store.persistPhoto(in: .photo(file: file1, blurred: false, dimmed: false))
        let file2 = try await store.importPhoto(png)
        try await store.persistPhoto(in: .photo(file: file2, blurred: false, dimmed: false))
        let classicFile = try await store.importPhoto(png)
        try await store.persistPhoto(in: .photo(file: classicFile, blurred: false, dimmed: false))

        store.updateNewDesignChat(key1) { $0.wallpaper = .photo(file: file1, blurred: true, dimmed: false) }
        store.updateNewDesignChat(key2) { $0.wallpaper = .photo(file: file2, blurred: false, dimmed: true) }
        store.settings.setBackground(.photo(file: classicFile, blurred: false, dimmed: false), .classic, chat: key2)

        store.settings.forget(accountId: 1)
        #expect(store.settings.newDesignChats?[key1] == nil)
        #expect(store.settings.newDesignChats?[key2] != nil)
        #expect(store.settings.chats[key2] != nil)
        #expect(store.photo(named: file1) == nil)
        #expect(store.photo(named: file2) != nil)
        #expect(store.photo(named: classicFile) != nil)
    }

    @Test func legacyAppearanceJsonDecodesAsClassic() throws {
        let json = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{}}"#
                .utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: json)
        #expect(decoded.resolvedDesignMode == .classic)
        #expect(!decoded.usesNewDesign)
        #expect(decoded.newDesign == nil)
        #expect(decoded.newDesignChats == nil)
    }

    @Test func colorSchemeFollowsNewDesignModeAndRestoresClassic() {
        var settings = AppearanceSettings()
        settings.followsSystem = false
        settings.fixedTheme = .day
        #expect(settings.colorScheme == .light)

        settings.designMode = .modern
        settings.newDesign = NewDesignAppearance(family: .tokyoNight, mode: .system)
        #expect(settings.colorScheme == nil)

        settings.newDesign?.mode = .light
        #expect(settings.colorScheme == .light)

        settings.newDesign?.mode = .dark
        #expect(settings.colorScheme == .dark)

        settings.newDesign?.mode = .dark
        settings.newDesign?.pureBlack = true
        #expect(settings.colorScheme == .dark)
        #expect(settings.appTheme(isDark: true).chatList.background.rgbHex == 0x000000)

        settings.designMode = .classic
        #expect(settings.colorScheme == .light)
    }

    private func makeSampleImageData() throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let image = renderer.image { ctx in
            UIColor.systemPurple.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return try #require(image.pngData())
    }
}
