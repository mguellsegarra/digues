import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

struct NewDesignThemeTests {
    @Test func singleDiguesThemeHasThreeFlavoursSixteenAccentsAndFourteenWallpapers() {
        #expect(NewDesignThemeFlavour.allCases == [.light, .dark, .pureBlack])
        #expect(NewDesignThemeCatalog.solidAccents.count == 8)
        #expect(NewDesignThemeCatalog.gradientAccents.count == 8)
        #expect(NewDesignThemeCatalog.accents.count == 16)
        #expect(NewDesignThemeCatalog.defaultAccentOption.id == "magenta")
        #expect(NewDesignThemeCatalog.accentOption(id: "purple") != nil)
        #expect(NewDesignThemeCatalog.accentOption(id: "gradient-plum")?.gradientBottom != nil)
        #expect(NewDesignWallpaperCatalog.all.count == 14)
        #expect(!NewDesignWallpaperCatalog.all.map(\.id).contains("neon-cyan"))
        #expect(!NewDesignWallpaperCatalog.all.map(\.id).contains("midnight-neon"))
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
    func allAccentPairsMeetWCAGAAAcrossPlainGradientAndPhoto(flavour: NewDesignThemeFlavour) throws {
        let p = flavour.palette
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.canvas) >= 4.5)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(p.primaryText, p.surface) >= 4.5)

        let plainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: NewDesignWallpaperCatalog.noneId, flavour: flavour)
        let grainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: "cobalt-slate", flavour: flavour)
        let whiteImage = try makeSolidImage(color: .white)
        let photoWallpaper = DiguesTheme.WallpaperPalette(
            kind: .photo(whiteImage, blurred: false, dimmed: false),
            baseBackground: Color(hex: p.canvas),
            meshColors: [],
            patternIntensity: 0,
            patternId: "")

        for option in NewDesignThemeCatalog.accents {
            for wallpaper in [plainWallpaper, grainWallpaper, photoWallpaper] {
                let theme = flavour.theme(accentPair: option.pair, wallpaper: wallpaper)
                let outgoingStops = theme.bubbles.outgoingFillColors.map(\.rgbHex)
                let outgoingInk = theme.bubbles.outgoingText.rgbHex
                var incomingBackgrounds = [theme.bubbles.incomingFill.rgbHex]
                if flavour.isDark, case .photo = wallpaper.kind {
                    incomingBackgrounds.append(NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex)
                }

                #expect(outgoingStops.count == (option.gradientBottom == nil ? 1 : 2))
                #expect(outgoingInk == 0xFFFFFF)
                #expect(theme.bubbles.outgoingStroke == nil)
                for stop in outgoingStops {
                    #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, stop) >= 5.5)
                }
                #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, theme.bubbles.outgoingFill.rgbHex) >= 5.5)
                #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, theme.accentFill.rgbHex) >= 5.5)
                #expect(theme.chrome.tabBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.chatList.unreadBadgeText.rgbHex == 0xFFFFFF)
                #expect(theme.composer.sendButtonIcon.rgbHex == 0xFFFFFF)

                for bg in incomingBackgrounds {
                    #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingAccentText.rgbHex, bg) >= 4.5)
                    #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingSecondaryText.rgbHex, bg) >= 4.5)
                    #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingFileTitle.rgbHex, bg) >= 4.5)
                    #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingFileDescription.rgbHex, bg) >= 4.5)
                    for color in theme.bubbles.groupAuthorPalette {
                        #expect(NewDesignThemeCatalog.wcagContrastRatio(color.rgbHex, bg) >= 4.5)
                    }
                }
            }
        }
    }

    @Test func darkPhotoWorstCaseBubbleHexMatchesRealComposite() {
        let composited = NewDesignThemeCatalog.mixRGB(0x1F1F23, with: 0xFFFFFF, amount: 1.0 - 0.88)
        #expect(composited == NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex)
    }

    @Test(arguments: [0xFFFF00 as UInt32, 0xBFFF00, 0x00FFFF, 0x05FFA1, 0xFFFFFF, 0x000000, 0x111111, 0x331144])
    func derivedCustomColorsStaySafeAndVisibleOnDarkAndPureBlack(hex: UInt32) throws {
        let pair = NewDesignThemeCatalog.derivedAccentPair(from: hex)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, pair.deep) >= 5.5)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(pair.deep, 0x000000) > 1.8)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(pair.bright, 0x141414) >= 5.0)
        #expect(NewDesignThemeCatalog.wcagContrastRatio(pair.bright, 0x282828) >= 4.5)

        let whiteImage = try makeSolidImage(color: .white)
        for flavour: NewDesignThemeFlavour in [.dark, .pureBlack] {
            let photoWallpaper = DiguesTheme.WallpaperPalette(
                kind: .photo(whiteImage, blurred: false, dimmed: false),
                baseBackground: Color(hex: flavour.palette.canvas),
                meshColors: [],
                patternIntensity: 0,
                patternId: "")
            let theme = flavour.theme(accentPair: pair, wallpaper: photoWallpaper)
            let worstBg = NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex
            #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingAccentText.rgbHex, worstBg) >= 4.5)
            #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingSecondaryText.rgbHex, worstBg) >= 4.5)
            for color in theme.bubbles.groupAuthorPalette {
                #expect(NewDesignThemeCatalog.wcagContrastRatio(color.rgbHex, worstBg) >= 4.5)
            }
        }
    }

    @Test func appChromeStaysNeutralWhileChatUsesWallpaper() {
        var settings = AppearanceSettings()
        settings.designMode = .modern
        settings.newDesign = NewDesignAppearance(mode: .light, accentId: "amber", wallpaper: .preset("warm-sand"))

        let appTheme = settings.appTheme(isDark: false)
        let chatTheme = settings.chatTheme(isDark: false)
        #expect(appTheme.chatList.background.rgbHex == NewDesignThemeFlavour.light.palette.canvas)
        #expect(chatTheme.wallpaper.baseBackground.rgbHex != NewDesignThemeFlavour.light.palette.canvas)
        #expect(appTheme.accentFill.rgbHex == NewDesignThemeCatalog.accentOption(id: "amber")?.deep)

        settings.newDesign = NewDesignAppearance(mode: .dark, pureBlack: true, accentId: "rose")
        let oledApp = settings.appTheme(isDark: true)
        let oledChat = settings.chatTheme(isDark: true)
        #expect(oledApp.chatList.background.rgbHex == 0x000000)
        #expect(oledChat.wallpaper.kind == .solid)
        #expect(oledChat.wallpaper.baseBackground.rgbHex == 0x000000)
        #expect(oledChat.bubbles.incomingFill.rgbHex == NewDesignThemeFlavour.pureBlack.palette.elevatedSurface)
    }

    @Test(arguments: [
        ("digues", nil as String?, "magenta" as String?),
        ("tokyoNight", "blue", "blue"),
        ("catppuccin", "purple", "purple"),
        ("gruvbox", "amber", "amber"),
        ("monokai", "rose", "rose"),
        ("cyberpunk", "rose", "rose"),
    ])
    func legacyFamilyWithoutAccentMigratesCleanly(rawFamily: String, globalExpected: String?, chatExpected: String?) throws {
        let globalJSON = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"family":"\#(rawFamily)","mode":"dark"},"newDesignChats":{"1:5":{"family":"\#(rawFamily)"}}}"#
                .utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: globalJSON)
        #expect(decoded.resolvedNewDesign.accentId == globalExpected)
        #expect(decoded.newDesignChats?["1:5"]?.accentId == chatExpected)

        let reencoded = try JSONEncoder().encode(decoded)
        let dict = try #require(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])
        let newDesignDict = try #require(dict["newDesign"] as? [String: Any])
        #expect(newDesignDict["family"] == nil)
        #expect(newDesignDict["wallpaperId"] == nil)
        let chatDict = try #require((dict["newDesignChats"] as? [String: [String: Any]])?["1:5"])
        #expect(chatDict["family"] == nil)
    }

    @Test(arguments: [
        ("cyan", "teal"),
        ("lavender", "indigo"),
        ("violet", "purple"),
        ("orange", "amber"),
        ("yellow", "amber"),
        ("lime", "green"),
        ("mint", "green"),
        ("pink", "magenta"),
        ("monokai", "rose"),
        ("cyberpunk", "rose"),
    ])
    func legacyAccentIdsMigrateToDiguesPalette(legacy: String, expected: String) throws {
        let json = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"accentId":"\#(legacy)"},"newDesignChats":{"1:2":{"accentId":"\#(legacy)"}}}"#
                .utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: json)
        #expect(decoded.resolvedNewDesign.accentId == expected)
        #expect(decoded.newDesignChats?["1:2"]?.accentId == expected)
    }

    @Test func tolerantDecoderPreservesClassicSettingsAndMigratesOledAndRetiredWallpapers() throws {
        let unknownAndLegacyHex = Data(
            #"{"followsSystem":false,"lightTheme":"day","darkTheme":"night","fixedTheme":"day","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"family":"terminal","mode":"mystery","accentHex":16576010,"wallpaperId":"neon-cyan"},"newDesignChats":{"1:7":{"wallpaper":{"preset":{"_0":"midnight-neon"}}},"1:8":{"wallpaper":{"preset":{"_0":"none"}}}}}"#
                .utf8)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: unknownAndLegacyHex)
        #expect(!decoded.followsSystem)
        #expect(decoded.fixedTheme == .day)
        #expect(decoded.resolvedNewDesign.mode == .system)
        #expect(decoded.resolvedNewDesign.customAccentHex == 16_576_010)
        #expect(decoded.resolvedNewDesign.wallpaper == .preset("ocean-mist"))
        #expect(decoded.newDesignChats?["1:7"]?.wallpaper == .preset("plum-dust"))
        #expect(decoded.newDesignChats?["1:8"]?.wallpaper == .plain)

        let legacyOled = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{},"designMode":"modern","newDesign":{"family":"tokyoNight","mode":"oled","wallpaperId":"none"}}"#
                .utf8)
        let migrated = try JSONDecoder().decode(AppearanceSettings.self, from: legacyOled)
        #expect(migrated.resolvedNewDesign.accentId == "blue")
        #expect(migrated.resolvedNewDesign.mode == .dark)
        #expect(migrated.resolvedNewDesign.pureBlack)
        #expect(migrated.resolvedNewDesign.wallpaper == .plain)
    }

    @Test func explicitGrainSurvivesPureBlackAndPinnedChatAccentSurvivesGlobalChange() {
        var settings = AppearanceSettings()
        settings.designMode = .modern
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 99)

        settings.newDesign = NewDesignAppearance(mode: .dark, pureBlack: true)
        #expect(settings.chatTheme(isDark: true).wallpaper.kind == .solid)

        settings.newDesign?.wallpaper = .preset(NewDesignWallpaperCatalog.themeGrainId)
        let pureBlackGrain = settings.chatTheme(isDark: true)
        #expect(pureBlackGrain.wallpaper.kind == .gradient)
        #expect(pureBlackGrain.wallpaper.patternId == NewDesignWallpaperCatalog.grainPatternId)

        settings.newDesign = NewDesignAppearance(mode: .light, accentId: "blue")
        settings.newDesignChats = [chatKey: NewDesignChatStyle(accentId: "blue")]
        settings.newDesign?.accentId = "amber"
        #expect(
            settings.chatTheme(isDark: false, chat: chatKey).accentFill.rgbHex
                == NewDesignThemeCatalog.accentOption(id: "blue")?.deep)
        #expect(settings.chatTheme(isDark: false).accentFill.rgbHex == NewDesignThemeCatalog.accentOption(id: "amber")?.deep)
    }

    @Test @MainActor func globalPhotoPersistenceAndPruningLeaveClassicPhotosUntouched() async throws {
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

        let globalFile = try await store.importPhoto(png)
        try await store.persistPhoto(in: .photo(file: globalFile, blurred: false, dimmed: false))
        store.settings.designMode = .modern
        store.updateNewDesign { $0.wallpaper = .photo(file: globalFile, blurred: true, dimmed: false) }

        if case .photo = store.chatTheme(isDark: false, chat: key).wallpaper.kind {
        } else {
            Issue.record("Expected inheriting chat to render the global photo wallpaper")
        }

        store.updateNewDesign { $0.wallpaper = nil }
        #expect(store.photo(named: globalFile) == nil)
        #expect(store.chatTheme(isDark: false, chat: key).wallpaper.kind == .gradient)
        #expect(store.settings.chats[key]?.background == classicBg)
        #expect(store.photo(named: classicFile) != nil)

        // When a chat pins the same photo file (e.g. toggling Blur), resetting global wallpaper keeps it alive.
        let sharedFile = try await store.importPhoto(png)
        try await store.persistPhoto(in: .photo(file: sharedFile, blurred: false, dimmed: false))
        store.updateNewDesign { $0.wallpaper = .photo(file: sharedFile, blurred: false, dimmed: false) }
        store.updateNewDesignChat(key) { $0.wallpaper = .photo(file: sharedFile, blurred: true, dimmed: false) }

        store.updateNewDesign { $0.wallpaper = nil }
        #expect(store.photo(named: sharedFile) != nil)

        store.updateNewDesignChat(key) { $0.wallpaper = nil }
        #expect(store.photo(named: sharedFile) == nil)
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
        settings.newDesign = NewDesignAppearance(mode: .system, accentId: "blue")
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

    @Test func gradientAccentPresetsRoundTripAndProduceTwoStopOutgoingBubbles() throws {
        var settings = AppearanceSettings()
        settings.designMode = .modern
        settings.newDesign = NewDesignAppearance(mode: .dark, accentId: "gradient-plum")
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 77)
        settings.newDesignChats = [chatKey: NewDesignChatStyle(accentId: "gradient-synthwave")]

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppearanceSettings.self, from: data)
        #expect(decoded.resolvedNewDesign.accentId == "gradient-plum")
        #expect(decoded.newDesignChats?[chatKey]?.accentId == "gradient-synthwave")

        let globalTheme = decoded.chatTheme(isDark: true)
        #expect(globalTheme.bubbles.outgoingFillColors.count == 2)
        #expect(globalTheme.bubbles.outgoingFillColors.map(\.rgbHex) == [0x9932C8, 0x5F57C9])

        let chatTheme = decoded.chatTheme(isDark: true, chat: chatKey)
        #expect(chatTheme.bubbles.outgoingFillColors.count == 2)
        #expect(chatTheme.bubbles.outgoingFillColors.map(\.rgbHex) == [0xA42BC2, 0x067185])
    }

    @Test(arguments: NewDesignThemeFlavour.allCases)
    func everyFixedWallpaperDefaultAccentExistsAndMeetsWCAGAA(flavour: NewDesignThemeFlavour) throws {
        let fixedPresets = NewDesignWallpaperCatalog.all.filter { !$0.isAdaptive }
        #expect(fixedPresets.count == 10)
        for preset in fixedPresets {
            let accentId = try #require(preset.defaultAccentId, "Missing defaultAccentId for \(preset.id)")
            let option = try #require(NewDesignThemeCatalog.accentOption(id: accentId))
            let wallpaper = NewDesignWallpaperCatalog.palette(for: preset, flavour: flavour, accentDeep: option.deep)
            let theme = flavour.theme(accentPair: option.pair, wallpaper: wallpaper)
            for stop in theme.bubbles.outgoingFillColors.map(\.rgbHex) {
                #expect(NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, stop) >= 5.5)
            }
            let bg = theme.bubbles.incomingFill.rgbHex
            #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingAccentText.rgbHex, bg) >= 4.5)
            #expect(NewDesignThemeCatalog.wcagContrastRatio(theme.bubbles.incomingSecondaryText.rgbHex, bg) >= 4.5)
            for color in theme.bubbles.groupAuthorPalette {
                #expect(NewDesignThemeCatalog.wcagContrastRatio(color.rgbHex, bg) >= 4.5)
            }
        }

        for adaptive in NewDesignWallpaperCatalog.all where adaptive.isAdaptive {
            #expect(adaptive.defaultAccentId == nil)
            #expect(NewDesignWallpaperCatalog.defaultAccentId(for: .preset(adaptive.id)) == nil)
        }
        #expect(NewDesignWallpaperCatalog.defaultAccentId(for: nil) == nil)
        #expect(NewDesignWallpaperCatalog.defaultAccentId(for: .plain) == nil)
        #expect(NewDesignWallpaperCatalog.defaultAccentId(for: .photo(file: "a.jpg", blurred: false, dimmed: false)) == nil)
    }

    @Test func automaticAccentPriorityChain() throws {
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 12)
        var settings = AppearanceSettings()
        settings.designMode = .modern

        func expectedFill(_ id: String) throws -> [UInt32] {
            let pair = try #require(NewDesignThemeCatalog.accentOption(id: id)?.pair)
            return pair.bubbleFillColors.map(\.rgbHex)
        }

        // 5. Default when accent and wallpaper are unset -> Magenta.
        #expect(try settings.chatTheme(isDark: true).bubbles.outgoingFillColors.map(\.rgbHex) == expectedFill("magenta"))
        #expect(try settings.appTheme(isDark: true).bubbles.outgoingFillColors.map(\.rgbHex) == expectedFill("magenta"))

        // 4. Global fixed wallpaper with Automatic accent -> matches wallpaper on both chat and app chrome.
        settings.newDesign = NewDesignAppearance(mode: .dark, wallpaper: .preset("ocean-mist"))
        #expect(
            try settings.chatTheme(isDark: true).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("gradient-ocean"))
        #expect(
            try settings.appTheme(isDark: true).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("gradient-ocean"))

        // Retired aliases resolve through canonicalId.
        settings.newDesign?.wallpaper = .preset("neon-cyan")
        #expect(
            try settings.chatTheme(isDark: true).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("gradient-ocean"))
        settings.newDesignChats = [chatKey: NewDesignChatStyle(wallpaper: .preset("midnight-neon"))]
        #expect(
            try settings.chatTheme(isDark: true, chat: chatKey).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("gradient-plum"))

        // 3. Explicit global Magenta stays Magenta over a fixed wallpaper instead of falling back to Automatic.
        settings.newDesign = NewDesignAppearance(mode: .dark, accentId: "magenta", wallpaper: .preset("ocean-mist"))
        settings.newDesignChats = nil
        #expect(try settings.chatTheme(isDark: true).bubbles.outgoingFillColors.map(\.rgbHex) == expectedFill("magenta"))
        #expect(try settings.appTheme(isDark: true).bubbles.outgoingFillColors.map(\.rgbHex) == expectedFill("magenta"))

        // 2. Per-chat fixed wallpaper with Automatic chat accent overrides global explicit accent.
        settings.newDesign = NewDesignAppearance(mode: .dark, accentId: "amber")
        settings.newDesignChats = [chatKey: NewDesignChatStyle(wallpaper: .preset("warm-sand"))]
        #expect(
            try settings.chatTheme(isDark: true, chat: chatKey).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("gradient-sand"))

        // Per-chat plain/photo with Automatic chat accent falls back to global explicit accent.
        settings.newDesignChats = [chatKey: NewDesignChatStyle(wallpaper: .plain)]
        #expect(
            try settings.chatTheme(isDark: true, chat: chatKey).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("amber"))
        settings.newDesignChats = [chatKey: NewDesignChatStyle(wallpaper: .photo(file: "p.jpg", blurred: false, dimmed: false))]
        #expect(
            try settings.chatTheme(isDark: true, chat: chatKey).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("amber"))

        // When global is also Automatic over a fixed wallpaper, per-chat plain falls back to global wallpaper match.
        settings.newDesign = NewDesignAppearance(mode: .dark, wallpaper: .preset("ocean-mist"))
        settings.newDesignChats = [chatKey: NewDesignChatStyle(wallpaper: .plain)]
        #expect(
            try settings.chatTheme(isDark: true, chat: chatKey).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("gradient-ocean"))

        // 1. Per-chat explicit accent overrides per-chat fixed wallpaper.
        settings.newDesignChats = [chatKey: NewDesignChatStyle(accentId: "rose", wallpaper: .preset("warm-sand"))]
        #expect(
            try settings.chatTheme(isDark: true, chat: chatKey).bubbles.outgoingFillColors.map(\.rgbHex)
                == expectedFill("rose"))
    }

    @Test func viewportGradientPointsMath() {
        let topBubble = ViewportGradientUIView.gradientPoints(localTopY: -150, localBottomY: 702, boundsHeight: 40)
        #expect(topBubble.start == CGPoint(x: 0.5, y: -3.75))
        #expect(topBubble.end == CGPoint(x: 0.5, y: 17.55))

        let bottomBubble = ViewportGradientUIView.gradientPoints(localTopY: -650, localBottomY: 202, boundsHeight: 40)
        #expect(bottomBubble.start == CGPoint(x: 0.5, y: -16.25))
        #expect(bottomBubble.end == CGPoint(x: 0.5, y: 5.05))
        #expect(bottomBubble.start.y < topBubble.start.y)

        let zeroHeight = ViewportGradientUIView.gradientPoints(localTopY: 0, localBottomY: 800, boundsHeight: 0)
        #expect(zeroHeight.start == CGPoint(x: 0.5, y: 0))
        #expect(zeroHeight.end == CGPoint(x: 0.5, y: 1))

        let degenerateViewport = ViewportGradientUIView.gradientPoints(localTopY: 10, localBottomY: 10.5, boundsHeight: 40)
        #expect(degenerateViewport.start == CGPoint(x: 0.5, y: 0))
        #expect(degenerateViewport.end == CGPoint(x: 0.5, y: 1))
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
