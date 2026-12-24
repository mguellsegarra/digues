import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

struct NewDesignThemeTests {
    @Test func catalogContainsEightSolidsEightGradientsAndFourteenWallpapersWithDiguesMagentaDefault() {
        #expect(NewDesignThemeFlavour.allCases == [.light, .dark, .pureBlack])
        #expect(NewDesignThemeCatalog.solidAccents.count == 8)
        #expect(NewDesignThemeCatalog.gradientAccents.count == 8)
        #expect(NewDesignThemeCatalog.accents.count == 16)
        #expect(NewDesignThemeCatalog.defaultAccentOption.id == "magenta")
        #expect(NewDesignThemeCatalog.defaultAccentPair.deep == 0xA9309A)
        #expect(NewDesignThemeCatalog.defaultAccentPair.bright == 0xE070CE)
        #expect(NewDesignWallpaperCatalog.all.count == 14)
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
    func allAccentsAndGradientsMeetContrastRequirements(flavour: NewDesignThemeFlavour) {
        let p = flavour.palette
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.canvas) >= 4.5)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.surface) >= 4.5)

        let plain = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.noneId, flavour: flavour)
        let grain = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.themeGrainId, flavour: flavour)
        let synthwave = NewDesignWallpaperCatalog.palette(forId: "synthwave-dusk", flavour: flavour)

        for option in NewDesignThemeCatalog.accents {
            for wallpaper in [plain, grain, synthwave] {
                let theme = flavour.theme(accentPair: option.pair, wallpaper: wallpaper)
                let expectedStops = option.gradientBottom == nil ? 1 : 2
                #expect(theme.bubbles.outgoingFillColors.count == expectedStops)
                #expect(theme.bubbles.outgoingText.rgbHex == 0xFFFFFF)
                #expect(theme.bubbles.outgoingStroke == nil)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, theme.accentFill.rgbHex) >= 4.5)
                #expect(theme.chrome.tabBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.chatList.unreadBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.composer.sendButtonIcon.rgbHex == 0xFFFFFF)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.accent.rgbHex, p.canvas) >= 4.5)
            }
        }
    }

    @Test func automaticAccentPriorityMatchesWallpaperAndFallsBackToDiguesMagenta() {
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 12)
        var settings = AppearanceSettings()

        // Default unset -> Digues Magenta.
        #expect(settings.resolvedAccentPair() == NewDesignThemeCatalog.defaultAccentPair)
        #expect(settings.resolvedChatAccentPair(for: nil) == NewDesignThemeCatalog.defaultAccentPair)

        // Global fixed wallpaper -> paired gradient accent.
        settings.wallpaper = .preset("synthwave-dusk")
        #expect(settings.resolvedAccentPair() == NewDesignThemeCatalog.accentOption(id: "gradient-synthwave")!.pair)
        #expect(settings.appTheme(isDark: true).bubbles.outgoingFillColors.count == 2)

        // Global explicit accent overrides global wallpaper.
        settings.accentId = "teal"
        #expect(settings.resolvedAccentPair() == NewDesignThemeCatalog.accentOption(id: "teal")!.pair)

        // Chat fixed wallpaper overrides global explicit accent when chat accent is Automatic.
        settings.chatStyles[chatKey] = NewDesignChatStyle(wallpaper: .preset("ocean-mist"))
        #expect(
            settings.resolvedChatAccentPair(for: settings.chatStyles[chatKey])
                == NewDesignThemeCatalog.accentOption(id: "gradient-ocean")!.pair)

        // Chat explicit accent overrides chat wallpaper.
        settings.chatStyles[chatKey] = NewDesignChatStyle(accentId: "rose", wallpaper: .preset("ocean-mist"))
        #expect(
            settings.resolvedChatAccentPair(for: settings.chatStyles[chatKey])
                == NewDesignThemeCatalog.accentOption(id: "rose")!.pair)
    }

    @Test func verticalViewportGradientPointsMapBubblesCleanlyAcrossScreen() {
        let topBubble = ViewportGradientUIView.gradientPoints(localTopY: -120, localBottomY: 732, boundsHeight: 40)
        let bottomBubble = ViewportGradientUIView.gradientPoints(localTopY: -640, localBottomY: 212, boundsHeight: 40)
        #expect(topBubble.start.x == 0.5)
        #expect(topBubble.end.x == 0.5)
        #expect(bottomBubble.start.y < topBubble.start.y)
        #expect(bottomBubble.end.y < topBubble.end.y)

        let zero = ViewportGradientUIView.gradientPoints(localTopY: 0, localBottomY: 0, boundsHeight: 0)
        #expect(zero.start == CGPoint(x: 0.5, y: 0))
        #expect(zero.end == CGPoint(x: 0.5, y: 1))
    }

    @Test func earlierNewDesignSchemasMigrateCleanly() throws {
        // Earlier chat-color schema with custom color, built-in color, auto, and preset wallpaper IDs.
        let earlierColorJSON = Data(
            """
            {
              "designMode": "modern",
              "newDesign": {
                "mode": "dark",
                "pureBlack": true,
                "chatColor": {"type": "builtIn", "id": "Fluorescent"},
                "wallpaper": {"preset": {"_0": "roseGradient"}}
              },
              "newDesignCustomColors": [
                {"id": "c1", "setting": {"solidColor": {"_0": 16724736}}, "createdAt": 1}
              ],
              "newDesignChats": {
                "1:5": {"chatColor": {"type": "custom", "id": "c1"}, "wallpaper": {"preset": {"_0": "ceruleanGradient"}}},
                "1:6": {"chatColor": {"type": "auto"}, "wallpaper": {"preset": {"_0": "blush"}}}
              }
            }
            """.utf8)
        let migratedColors = try JSONDecoder().decode(AppearanceSettings.self, from: earlierColorJSON)
        #expect(migratedColors.mode == .dark)
        #expect(migratedColors.pureBlack)
        #expect(migratedColors.accentId == "gradient-synthwave")
        #expect(migratedColors.wallpaper == .preset("synthwave-dusk"))
        #expect(migratedColors.chatStyles["1:5"]?.customAccentHex == 16_724_736)
        #expect(migratedColors.chatStyles["1:5"]?.wallpaper == .preset("ocean-mist"))
        #expect(migratedColors.chatStyles["1:6"]?.accentId == nil)
        #expect(migratedColors.chatStyles["1:6"]?.wallpaper == .preset("rose-dust"))

        // Earlier feat/new-design-v2 schema with family, mode: "oled", wallpaperId, neon-cyan, and none.
        let earlyJSON = Data(
            #"{"followsSystem":false,"lightTheme":"day","darkTheme":"night","fixedTheme":"day","accents":{},"backgrounds":{},"chats":{"1:9":{"accent":"rose"}},"designMode":"modern","newDesign":{"family":"tokyoNight","mode":"oled","accentId":"magenta","wallpaperId":"synthwave-dusk"},"newDesignChats":{"1:5":{"family":"digues","wallpaper":{"preset":{"_0":"neon-cyan"}}},"1:6":{"accentId":"gradient-ocean","wallpaper":{"preset":{"_0":"none"}}}}}"#
                .utf8)
        let decodedEarly = try JSONDecoder().decode(AppearanceSettings.self, from: earlyJSON)
        #expect(decodedEarly.mode == .dark)
        #expect(decodedEarly.pureBlack)
        #expect(decodedEarly.accentId == "magenta")
        #expect(decodedEarly.wallpaper == .preset("synthwave-dusk"))
        #expect(decodedEarly.chatStyles["1:5"]?.accentId == "magenta")
        #expect(decodedEarly.chatStyles["1:5"]?.wallpaper == .preset("ocean-mist"))
        #expect(decodedEarly.chatStyles["1:6"]?.accentId == "gradient-ocean")
        #expect(decodedEarly.chatStyles["1:6"]?.wallpaper == .plain)
        #expect(decodedEarly.chatStyles["1:9"]?.accentId == "rose")
    }

    @Test @MainActor func globalAndChatPhotoPersistenceAndPruning() async throws {
        let suiteName = "digues.tests.globalPhoto.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-nd-global-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        let key = AppearanceSettings.chatKey(accountId: 1, chatId: 42)
        let png = try makeSampleImageData()

        let sharedFile = try await store.importPhoto(png)
        try await store.persistPhoto(file: sharedFile)
        store.update { $0.wallpaper = .photo(file: sharedFile, blurred: false, dimmed: false) }
        store.updateChat(key) { $0.wallpaper = .photo(file: sharedFile, blurred: true, dimmed: false) }

        store.update { $0.wallpaper = nil }
        #expect(store.photo(named: sharedFile) != nil)
        store.updateChat(key) { $0.wallpaper = nil }
        #expect(store.photo(named: sharedFile) == nil)
    }

    @Test func darkPhotoWorstCaseBubbleHexMatchesRealComposite() {
        let composited = NewDesignThemeCatalog.mixRGB(0x1F1F23, with: 0xFFFFFF, amount: 1.0 - 0.88)
        #expect(composited == NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex)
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
