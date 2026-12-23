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
    }

    @Test(arguments: NewDesignThemeFlavour.allCases)
    func contrastMeetsWCAGAA(flavour: NewDesignThemeFlavour) {
        let p = flavour.palette
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.canvas) >= 4.5)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.surface) >= 4.5)

        let plainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: NewDesignWallpaperCatalog.noneId, flavour: flavour)
        let plainTheme = flavour.theme(wallpaper: plainWallpaper)
        let outgoingFill = plainTheme.bubbles.outgoingFillColors[0].rgbHex
        let outgoingInk = plainTheme.bubbles.outgoingText.rgbHex
        #expect(NewDesignThemeCatalog.wcagContrastRatio(outgoingInk, outgoingFill) >= 4.5)
        #expect(plainTheme.bubbles.outgoingStroke == nil)

        for color in plainTheme.bubbles.groupAuthorPalette {
            #expect(NewDesignThemeCatalog.wcagContrastRatio(color.rgbHex, p.incomingBubble) >= 4.5)
        }

        let grainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: "cobalt-slate", flavour: flavour)
        let grainTheme = flavour.theme(wallpaper: grainWallpaper)
        let harmonizedBg = grainTheme.bubbles.incomingFill.rgbHex
        for color in grainTheme.bubbles.groupAuthorPalette {
            #expect(NewDesignThemeCatalog.wcagContrastRatio(color.rgbHex, harmonizedBg) >= 4.5)
        }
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
            $0.accentHex = nil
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

        settings.newDesign?.mode = .oled
        #expect(settings.colorScheme == .dark)
        #expect(settings.theme(isDark: true).chatList.background.rgbHex == 0x000000)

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
