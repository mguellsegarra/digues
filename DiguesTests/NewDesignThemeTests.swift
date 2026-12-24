import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

struct NewDesignThemeTests {
    @Test func catalogContainsEightSolidsEightGradientsAndFourteenWallpapersWithDiguesMagentaDefault() {
        #expect(NewDesignThemeFlavour.allCases == [.light, .dark])
        #expect(NewDesignThemeCatalog.solidAccents.count == 8)
        #expect(NewDesignThemeCatalog.gradientAccents.count == 8)
        #expect(NewDesignThemeCatalog.accents.count == 16)
        #expect(NewDesignThemeCatalog.defaultAccentOption.id == "magenta")
        #expect(NewDesignThemeCatalog.defaultAccentPair.deep == 0xA9309A)
        #expect(NewDesignThemeCatalog.defaultAccentPair.bright == 0xE070CE)
        #expect(NewDesignWallpaperCatalog.all.count == 15)
        #expect(NewDesignWallpaperCatalog.defaultWallpaperId(for: .light) == NewDesignWallpaperCatalog.noneId)
        #expect(NewDesignWallpaperCatalog.defaultWallpaperId(for: .dark) == NewDesignWallpaperCatalog.noneId)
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
        let pureBlack = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.pureBlackId, flavour: flavour)
        let grain = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.themeGrainId, flavour: flavour)
        let synthwave = NewDesignWallpaperCatalog.palette(forId: "synthwave-dusk", flavour: flavour)

        for option in NewDesignThemeCatalog.accents {
            for wallpaper in [plain, pureBlack, grain, synthwave] {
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

    @Test func selectingThemeSetsBothAndSelectingWallpaperOnlyKeepsAccent() {
        let teal = NewDesignThemeCatalog.accentOption(id: "teal")!
        let magenta = NewDesignThemeCatalog.defaultAccentOption
        var settings = AppearanceSettings()
        #expect(settings.effectiveAccentId == "magenta")
        #expect(settings.selectedThemeId == AppearanceSettings.defaultThemeId)

        // Theme order places Plum..Synthwave before Rose, Terracotta, Sand, Ochre.
        #expect(
            NewDesignWallpaperCatalog.themes.map(\.id) == [
                "plum-dust", "cobalt-slate", "ocean-mist", "sage-dust", "graphite-chrome",
                "synthwave-dusk", "rose-dust", "terracotta-dust", "warm-sand", "ochre-dust",
            ])

        // Picking a theme sets its paired accent and resets the chat wallpaper to Default; pill selection follows the accent.
        settings.selectAccent(teal)
        #expect(settings.selectedThemeId == nil)
        settings.selectTheme("ocean-mist")
        #expect(settings.accentId == "gradient-ocean")
        #expect(settings.wallpaper == nil)
        #expect(settings.customAccentHex == nil)
        #expect(settings.effectiveAccentId == "gradient-ocean")
        #expect(settings.selectedThemeId == "ocean-mist")

        // Picking a wallpaper in the wallpaper picker preserves the current accent (so Ocean pill stays ringed).
        settings.selectWallpaperOnly(.preset(NewDesignWallpaperCatalog.themeSmoothId))
        #expect(settings.accentId == "gradient-ocean")
        #expect(settings.selectedThemeId == "ocean-mist")

        // Picking a theme background in the wallpaper picker when on Default keeps Magenta (Default pill stays ringed).
        settings.selectTheme(nil)
        #expect(settings.selectedThemeId == AppearanceSettings.defaultThemeId)
        settings.selectWallpaperOnly(.preset("ocean-mist"))
        #expect(settings.accentId == magenta.id)
        #expect(settings.selectedThemeId == AppearanceSettings.defaultThemeId)

        // Dark mode Default wallpaper matches the dark canvas (#141414) used by Chat List & Settings,
        // while Pure Black is #000000; both keep standard dark incoming bubbles.
        let darkDefault = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.noneId, flavour: .dark)
        #expect(darkDefault.baseBackground.rgbHex == NewDesignThemeFlavour.dark.palette.canvas)
        #expect(NewDesignWallpaperCatalog.harmonizedIncomingBubble(for: darkDefault, flavour: .dark) == nil)
        let darkPureBlack = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.pureBlackId, flavour: .dark)
        #expect(darkPureBlack.baseBackground.rgbHex == 0x000000)
        #expect(NewDesignWallpaperCatalog.harmonizedIncomingBubble(for: darkPureBlack, flavour: .dark) == nil)
        let lightDefault = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.noneId, flavour: .light)
        #expect(lightDefault.baseBackground.rgbHex == NewDesignThemeFlavour.light.palette.canvas)
        let lightPureBlack = NewDesignWallpaperCatalog.palette(forId: NewDesignWallpaperCatalog.pureBlackId, flavour: .light)
        #expect(lightPureBlack.baseBackground.rgbHex == 0x000000)

        // Per-chat theme matching and wallpaper-only selection.
        var chatStyle = NewDesignChatStyle()
        chatStyle.selectTheme("synthwave-dusk")
        #expect(settings.selectedChatThemeId(for: chatStyle) == "synthwave-dusk")
        chatStyle.selectWallpaperOnly(.plain, fallbackAccentId: "magenta", fallbackCustomHex: nil)
        #expect(chatStyle.accentId == "gradient-synthwave")
        #expect(settings.selectedChatThemeId(for: chatStyle) == "synthwave-dusk")
    }

    @Test func customGradientRoundTripsMeetsContrastAndClearsOnSolidOrPreset() throws {
        var settings = AppearanceSettings()
        settings.selectCustomAccent(0xFFFF00, gradientBottom: 0x0000FF, gradientAngleDegrees: 195)
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: data)
        #expect(decoded.customAccentHex == 0xFFFF00)
        #expect(decoded.customAccentGradientBottomHex == 0x0000FF)
        #expect(decoded.customAccentGradientAngleDegrees == 195)
        #expect(decoded.resolvedAccentPair().gradientAngleDegrees == 195)

        // Extreme stops (yellow, white, black, pure blue) always clear WCAG white-text contrast.
        for (top, bottom) in [(0xFFFF00 as UInt32, 0x0000FF as UInt32), (0xFFFFFF, 0x000000)] {
            let pair = NewDesignThemeCatalog.derivedAccentPair(from: top, gradientBottom: bottom)
            #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, pair.deep) >= 5.6)
            #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, pair.gradientBottom!) >= 5.6)
        }

        // Chat inherits stops and angle when picking a preset wallpaper.
        var chatStyle = NewDesignChatStyle()
        chatStyle.selectWallpaperOnly(
            .preset("ocean-mist"),
            fallbackAccentId: nil,
            fallbackCustomHex: settings.customAccentHex,
            fallbackCustomBottomHex: settings.customAccentGradientBottomHex,
            fallbackCustomAngleDegrees: settings.customAccentGradientAngleDegrees
        )
        #expect(chatStyle.customAccentHex == 0xFFFF00)
        #expect(chatStyle.customAccentGradientBottomHex == 0x0000FF)
        #expect(chatStyle.customAccentGradientAngleDegrees == 195)

        // Switching to a custom solid or built-in preset clears the bottom stop and angle.
        settings.selectCustomAccent(0x2459D6, gradientBottom: nil)
        #expect(settings.customAccentGradientBottomHex == nil)
        #expect(settings.customAccentGradientAngleDegrees == nil)
        settings.selectCustomAccent(0x2459D6, gradientBottom: 0x9932C8, gradientAngleDegrees: 165)
        settings.selectAccent(NewDesignThemeCatalog.accentOption(id: "teal")!)
        #expect(settings.customAccentHex == nil)
        #expect(settings.customAccentGradientBottomHex == nil)
        #expect(settings.customAccentGradientAngleDegrees == nil)
    }

    @Test func viewportGradientPointsMapVerticalAndAngledBubblesCleanlyAcrossScreen() {
        let bubbleBounds = CGRect(x: 0, y: 0, width: 160, height: 40)
        let topViewport = CGRect(x: -214, y: -120, width: 390, height: 852)
        let bottomViewport = CGRect(x: -214, y: -640, width: 390, height: 852)

        let topBubble = ViewportGradientUIView.gradientPoints(
            referenceRectInLocal: topViewport, bounds: bubbleBounds, angleDegrees: 180)
        let bottomBubble = ViewportGradientUIView.gradientPoints(
            referenceRectInLocal: bottomViewport, bounds: bubbleBounds, angleDegrees: 180)
        #expect(abs(topBubble.start.x - topBubble.end.x) < 0.0001)
        #expect(bottomBubble.start.y < topBubble.start.y)
        #expect(bottomBubble.end.y < topBubble.end.y)

        // Angled gradients tilt horizontally across the viewport rather than staying purely vertical.
        let tiltedRight = ViewportGradientUIView.gradientPoints(
            referenceRectInLocal: topViewport, bounds: bubbleBounds, angleDegrees: 192)
        let tiltedLeft = ViewportGradientUIView.gradientPoints(
            referenceRectInLocal: topViewport, bounds: bubbleBounds, angleDegrees: 168)
        #expect(tiltedRight.start.x > tiltedRight.end.x)
        #expect(tiltedLeft.start.x < tiltedLeft.end.x)

        let zero = ViewportGradientUIView.gradientPoints(
            referenceRectInLocal: .zero, bounds: .zero, angleDegrees: 180)
        #expect(abs(zero.start.x - 0.5) < 0.0001 && abs(zero.start.y - 0) < 0.0001)
        #expect(abs(zero.end.x - 0.5) < 0.0001 && abs(zero.end.y - 1) < 0.0001)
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
        #expect(decodedEarly.accentId == "magenta")
        #expect(decodedEarly.wallpaper == .preset("synthwave-dusk"))
        #expect(decodedEarly.chatStyles["1:5"]?.accentId == "magenta")
        #expect(decodedEarly.chatStyles["1:5"]?.wallpaper == .preset("ocean-mist"))
        #expect(decodedEarly.chatStyles["1:6"]?.accentId == "gradient-ocean")
        #expect(decodedEarly.chatStyles["1:6"]?.wallpaper == .plain)
        #expect(decodedEarly.chatStyles["1:9"]?.accentId == "rose")

        // Earlier New Design custom gradient + pureBlack without wallpaper preserves both gradient stops and Pure Black.
        let earlierGradientJSON = Data(
            """
            {
              "designMode": "modern",
              "newDesign": {
                "mode": "dark",
                "pureBlack": true,
                "chatColor": {"type": "custom", "id": "g1"}
              },
              "newDesignCustomColors": [
                {"id": "g1", "setting": {"gradient": {"color1": 11023062, "color2": 4929720, "angleRadians": 3.141592653589793}}, "createdAt": 1}
              ]
            }
            """.utf8)
        let migratedGradient = try JSONDecoder().decode(AppearanceSettings.self, from: earlierGradientJSON)
        #expect(migratedGradient.mode == .dark)
        #expect(migratedGradient.wallpaper == .preset(NewDesignWallpaperCatalog.pureBlackId))
        #expect(migratedGradient.customAccentHex == 11_023_062)
        #expect(migratedGradient.customAccentGradientBottomHex == 4_929_720)
        #expect(migratedGradient.customAccentGradientAngleDegrees == 180)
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
