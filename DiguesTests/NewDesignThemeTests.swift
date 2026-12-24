import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

struct NewDesignThemeTests {
    @Test func catalogContainsTwentyTwoColorsAndTwentyOneWallpapers() {
        #expect(NewDesignThemeFlavour.allCases == [.light, .dark, .pureBlack])
        #expect(NewDesignPaletteColor.allCases.count == 22)
        #expect(NewDesignPaletteColor.defaultColor == .ultramarine)
        #expect(NewDesignWallpaperCatalog.all.count == 21)
        #expect(NewDesignWallpaperCatalog.all.filter { !$0.isGradient }.count == 12)
        #expect(NewDesignWallpaperCatalog.all.filter(\.isGradient).count == 9)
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
    func allTwentyTwoColorsAndIncomingTokensMeetLegibility(flavour: NewDesignThemeFlavour) throws {
        let p = flavour.palette
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.canvas) >= 4.5)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.surface) >= 4.5)

        let plain = NewDesignWallpaperCatalog.plainPalette(for: flavour)
        let solidWallpaper = try NewDesignWallpaperCatalog.palette(
            for: #require(NewDesignWallpaperCatalog.preset(id: "sky")), flavour: flavour, dimInDarkMode: true)
        let gradientWallpaper = try NewDesignWallpaperCatalog.palette(
            for: #require(NewDesignWallpaperCatalog.preset(id: "roseGradient")), flavour: flavour, dimInDarkMode: true)
        let whiteImage = try makeSolidImage(color: .white)
        let photoWallpaper = DiguesTheme.WallpaperPalette(
            kind: .photo(whiteImage, blurred: false, dimmed: false),
            baseBackground: Color(hex: p.canvas),
            meshColors: [],
            patternIntensity: 0,
            patternId: "",
            gradientAngle: 0,
            hasCustomWallpaper: true)

        #expect(!plain.hasWallpaper)
        #expect(solidWallpaper.hasWallpaper)
        #expect(gradientWallpaper.hasWallpaper)
        #expect(photoWallpaper.hasWallpaper)

        for paletteColor in NewDesignPaletteColor.allCases {
            for wallpaper in [plain, solidWallpaper, gradientWallpaper, photoWallpaper] {
                let theme = flavour.theme(chatColor: paletteColor.colorSetting, wallpaper: wallpaper, dimInDarkMode: true)
                let expectedStops = paletteColor.colorSetting.isGradient ? 2 : 1
                #expect(theme.bubbles.outgoingFillColors.count == expectedStops)
                #expect(theme.bubbles.outgoingText.rgbHex == (flavour.isDark ? 0xF2F2F7 : 0xFFFFFF))
                #expect(theme.bubbles.outgoingStroke == nil)
                #expect(theme.bubbles.incomingBlurStyle == (wallpaper.hasWallpaper ? (flavour.isDark ? .ultraThin : .thin) : nil))
                #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, theme.accentFill.rgbHex) >= 4.5)
                #expect(theme.chrome.tabBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.chatList.unreadBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.composer.sendButtonIcon.rgbHex == 0xFFFFFF)

                let bg =
                    wallpaper.hasWallpaper
                    ? (flavour.isDark ? NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex : 0xE5E5EA)
                    : p.incomingBubble
                #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingAccentText.rgbHex, bg) >= 4.5)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingSecondaryText.rgbHex, bg) >= 4.5)
                for color in theme.bubbles.groupAuthorPalette {
                    #expect(NewDesignThemeCatalog.wcagContrastRatio(color.rgbHex, bg) >= 4.5)
                }
            }
        }
    }

    @Test func everyWallpaperMapsToValidDefaultChatColor() throws {
        for preset in NewDesignWallpaperCatalog.all {
            let color = try #require(NewDesignPaletteColor(rawValue: preset.defaultChatColorId))
            #expect(NewDesignWallpaperCatalog.defaultChatColor(for: .preset(preset.id)) == color.colorSetting)
        }
        #expect(NewDesignWallpaperCatalog.defaultChatColor(for: nil) == nil)
        #expect(NewDesignWallpaperCatalog.defaultChatColor(for: .plain) == nil)
        #expect(NewDesignWallpaperCatalog.defaultChatColor(for: .photo(file: "a.jpg", blurred: false, dimmed: false)) == nil)
    }

    @Test func autoChatColorPriorityChainAndPreviewWallpaper() {
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 12)
        var settings = AppearanceSettings()
        settings.designMode = .modern

        // 5. Fallback when unset -> Ultramarine.
        #expect(settings.resolvedNewDesignChatColor(for: nil) == NewDesignPaletteColor.ultramarine.colorSetting)
        #expect(settings.resolvedNewDesignChatColor(for: chatKey) == NewDesignPaletteColor.ultramarine.colorSetting)

        // 4. Global wallpaper default matches both chat and app chrome.
        settings.newDesign = NewDesignAppearance(mode: .dark, wallpaper: .preset("ceruleanGradient"))
        #expect(settings.resolvedNewDesignChatColor(for: nil) == NewDesignPaletteColor.lagoon.colorSetting)
        #expect(
            settings.appTheme(isDark: true).bubbles.outgoingFillColors == NewDesignPaletteColor.lagoon.colorSetting.fillColors)

        // 3. Global explicit color overrides global wallpaper default.
        settings.newDesign = NewDesignAppearance(
            mode: .dark, chatColor: .builtIn(NewDesignPaletteColor.plum.rawValue), wallpaper: .preset("ceruleanGradient"))
        #expect(settings.resolvedNewDesignChatColor(for: nil) == NewDesignPaletteColor.plum.colorSetting)
        #expect(settings.resolvedNewDesignChatColor(for: chatKey) == NewDesignPaletteColor.plum.colorSetting)

        // 2. Chat wallpaper overrides global explicit color when chat color is Auto.
        settings.newDesignChats = [chatKey: NewDesignChatStyle(wallpaper: .preset("starshipGradient"))]
        #expect(settings.resolvedNewDesignChatColor(for: chatKey) == NewDesignPaletteColor.ember.colorSetting)

        // 1. Chat explicit color overrides chat wallpaper.
        settings.newDesignChats = [
            chatKey: NewDesignChatStyle(
                chatColor: .builtIn(NewDesignPaletteColor.crimson.rawValue), wallpaper: .preset("starshipGradient"))
        ]
        #expect(settings.resolvedNewDesignChatColor(for: chatKey) == NewDesignPaletteColor.crimson.colorSetting)

        // Preview wallpaper updates Auto color live, without overriding an explicit color on that scope.
        #expect(
            settings.resolvedNewDesignChatColor(for: nil, previewWallpaper: .preset("roseGradient"))
                == NewDesignPaletteColor.plum.colorSetting)
        settings.newDesign?.chatColor = .auto
        #expect(
            settings.resolvedNewDesignChatColor(for: nil, previewWallpaper: .preset("roseGradient"))
                == NewDesignPaletteColor.fluorescent.colorSetting)
    }

    @Test func dimWallpaperInDarkModeControlsDarkVsLightColorsAndBlurStyle() {
        var settings = AppearanceSettings()
        settings.designMode = .modern
        settings.newDesign = NewDesignAppearance(
            mode: .dark, wallpaper: .preset("coralGradient"), dimWallpaperInDarkMode: true)
        let dimmed = settings.chatTheme(isDark: true)
        #expect(dimmed.wallpaper.meshColors.map(\.rgbHex) == [0xB6202A, 0x362D76])
        #expect(dimmed.bubbles.incomingBlurStyle == .ultraThin)

        settings.newDesign?.dimWallpaperInDarkMode = false
        let bright = settings.chatTheme(isDark: true)
        #expect(bright.wallpaper.meshColors.map(\.rgbHex) == [0xF53844, 0x42378F])
        #expect(bright.bubbles.incomingBlurStyle == .thin)
    }

    @Test func angleAwareViewportGradientMathMatchesUnitDirections() {
        let vertical = ColorOrGradientSetting.gradientPoints(angleRadians: 0, isCircle: false)
        #expect(abs(vertical.start.x - 0.5) < 0.001)
        #expect(abs(vertical.start.y - 0.0) < 0.001)
        #expect(abs(vertical.end.x - 0.5) < 0.001)
        #expect(abs(vertical.end.y - 1.0) < 0.001)

        let topBubble = ViewportGradientUIView.gradientPoints(
            referenceFrame: CGRect(x: -150, y: -150, width: 390, height: 852),
            bounds: CGRect(x: 0, y: 0, width: 200, height: 40),
            angleRadians: 0)
        let bottomBubble = ViewportGradientUIView.gradientPoints(
            referenceFrame: CGRect(x: -150, y: -650, width: 390, height: 852),
            bounds: CGRect(x: 0, y: 0, width: 200, height: 40),
            angleRadians: 0)
        #expect(bottomBubble.start.y < topBubble.start.y)

        let angled = ViewportGradientUIView.gradientPoints(
            referenceFrame: CGRect(x: -150, y: -200, width: 390, height: 852),
            bounds: CGRect(x: 0, y: 0, width: 200, height: 40),
            angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(192))
        #expect(abs(angled.start.x - angled.end.x) > 0.1)

        let zero = ViewportGradientUIView.gradientPoints(referenceFrame: .zero, bounds: .zero, angleRadians: 0.5)
        #expect(zero.start == CGPoint(x: 0.5, y: 0))
        #expect(zero.end == CGPoint(x: 0.5, y: 1))
    }

    @Test func colorSpectrumRoundTripsHueAndSaturation() {
        #expect(abs(NewDesignColorSpectrum.lightness(forHueAlpha: 0.0) - 0.45) < 0.001)
        #expect(abs(NewDesignColorSpectrum.lightness(forHueAlpha: 240.0 / 360.0) - 0.50) < 0.001)
        let hex = NewDesignColorSpectrum.rgbHex(hueAlpha: 0.58, saturationAlpha: 0.85)
        let recovered = NewDesignColorSpectrum.hueAndSaturation(from: hex)
        #expect(abs(recovered.hueAlpha - 0.58) < 0.02)
        #expect(abs(recovered.saturationAlpha - 0.85) < 0.02)
    }

    @Test @MainActor func customColorCrudAndDeleteResetsReferencesToAuto() throws {
        let suiteName = "digues.tests.customColors.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-nd-cc-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        store.settings.designMode = .modern
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 8)
        let custom = NewDesignCustomChatColor(setting: .gradient(color1: 0xAA2244, color2: 0x2244AA, angleRadians: 0.4))
        store.upsertNewDesignCustomColor(custom)
        store.updateNewDesign { $0.chatColor = .custom(custom.id) }
        store.updateNewDesignChat(chatKey) { $0.chatColor = .custom(custom.id) }

        #expect(store.customColorUsageCount(id: custom.id) == 2)
        #expect(store.chatTheme(isDark: false, chat: chatKey).bubbles.outgoingFillColors.count == 2)

        store.deleteNewDesignCustomColor(id: custom.id)
        #expect(store.settings.newDesignCustomColors == nil)
        #expect(store.settings.resolvedNewDesign.chatColor == .auto)
        #expect(store.settings.newDesignChats == nil)
    }

    @Test func legacyAppearanceAndChatMigrationsStayTolerant() throws {
        let json = Data(
            #"{"followsSystem":false,"lightTheme":"day","darkTheme":"night","fixedTheme":"day","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"family":"tokyoNight","mode":"oled","accentId":"magenta","wallpaperId":"synthwave-dusk"},"newDesignChats":{"1:5":{"family":"digues","wallpaper":{"preset":{"_0":"neon-cyan"}}},"1:6":{"accentId":"gradient-ocean","wallpaper":{"preset":{"_0":"none"}}}}}"#
                .utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: json)
        #expect(!decoded.followsSystem)
        #expect(decoded.fixedTheme == .day)
        #expect(decoded.resolvedNewDesign.mode == .dark)
        #expect(decoded.resolvedNewDesign.pureBlack)
        #expect(decoded.resolvedNewDesign.chatColor == .builtIn(NewDesignPaletteColor.plum.rawValue))
        #expect(decoded.resolvedNewDesign.wallpaper == .preset("roseGradient"))
        #expect(decoded.newDesignChats?["1:5"]?.chatColor == .builtIn(NewDesignPaletteColor.plum.rawValue))
        #expect(decoded.newDesignChats?["1:5"]?.wallpaper == .preset("ceruleanGradient"))
        #expect(decoded.newDesignChats?["1:6"]?.chatColor == .builtIn(NewDesignPaletteColor.lagoon.rawValue))
        #expect(decoded.newDesignChats?["1:6"]?.wallpaper == nil)

        let legacyHex = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"customAccentHex":11141120}}"#
                .utf8)
        let decodedHex = try JSONDecoder().decode(AppearanceSettings.self, from: legacyHex)
        #expect(decodedHex.resolvedNewDesign.inlineCustomColor == .solidColor(11_141_120))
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

        let classicFile = try await store.importPhoto(png)
        let classicBg = ChatBackground.photo(file: classicFile, blurred: false, dimmed: false)
        try await store.persistPhoto(in: classicBg)
        store.settings.setBackground(classicBg, .classic, chat: key)

        let sharedFile = try await store.importPhoto(png)
        try await store.persistPhoto(in: .photo(file: sharedFile, blurred: false, dimmed: false))
        store.settings.designMode = .modern
        store.updateNewDesign { $0.wallpaper = .photo(file: sharedFile, blurred: false, dimmed: false) }
        store.updateNewDesignChat(key) { $0.wallpaper = .photo(file: sharedFile, blurred: true, dimmed: false) }

        store.updateNewDesign { $0.wallpaper = nil }
        #expect(store.photo(named: sharedFile) != nil)
        store.updateNewDesignChat(key) { $0.wallpaper = nil }
        #expect(store.photo(named: sharedFile) == nil)
        #expect(store.photo(named: classicFile) != nil)
    }

    @Test func legacyAppearanceJsonDecodesAsClassic() throws {
        let json = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{}}"#
                .utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: json)
        #expect(decoded.resolvedDesignMode == .classic)
        #expect(!decoded.usesNewDesign)
    }

    @Test func darkPhotoWorstCaseBubbleHexMatchesRealComposite() {
        let composited = NewDesignThemeCatalog.mixRGB(0x1F1F23, with: 0xFFFFFF, amount: 1.0 - 0.88)
        #expect(composited == NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex)
    }

    private func makeSolidImage(color: UIColor) throws -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        return renderer.image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func makeSampleImageData() throws -> Data {
        try #require(makeSolidImage(color: .systemPurple).pngData())
    }
}
