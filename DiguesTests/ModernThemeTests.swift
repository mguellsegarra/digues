import SwiftUI
import Testing
import UIKit

@testable import Digues

struct ModernThemeTests {
    @Test(arguments: ModernThemeFlavour.allCases)
    func flavourPassesWCAGAA(_ flavour: ModernThemeFlavour) {
        let p = flavour.palette
        let outgoing = flavour.outgoingBubbleHex()
        let outgoingText = flavour.outgoingTextHex()
        let accent = flavour.resolvedAccentHex()

        #expect(ModernThemeFamily.allCases.count == 7)
        #expect(ModernThemeFlavour.allCases.count == 21)
        #expect(outgoingText == 0xFFFFFF || outgoingText == 0x17140A)
        #expect(
            ModernThemeCatalog.wcagContrastRatio(p.primaryText, p.canvas) >= 4.5,
            "\(flavour.rawValue): primaryText on canvas")
        #expect(
            ModernThemeCatalog.wcagContrastRatio(p.primaryText, p.surface) >= 4.5,
            "\(flavour.rawValue): primaryText on surface")
        #expect(
            ModernThemeCatalog.wcagContrastRatio(p.primaryText, p.incomingBubble) >= 4.5,
            "\(flavour.rawValue): primaryText on incomingBubble")
        #expect(
            ModernThemeCatalog.wcagContrastRatio(outgoingText, outgoing) >= 4.5,
            "\(flavour.rawValue): outgoingText on solid outgoingBubble")
        #expect(
            ModernThemeCatalog.wcagContrastRatio(p.secondaryText, p.canvas) >= 4.5,
            "\(flavour.rawValue): secondaryText on canvas")
        #expect(
            ModernThemeCatalog.wcagContrastRatio(p.secondaryText, p.surface) >= 4.5,
            "\(flavour.rawValue): secondaryText on surface")
        #expect(
            ModernThemeCatalog.wcagContrastRatio(accent, p.canvas) >= 3.0,
            "\(flavour.rawValue): defaultAccent on canvas")
        #expect(
            ModernThemeCatalog.wcagContrastRatio(accent, p.surface) >= 3.0,
            "\(flavour.rawValue): defaultAccent on surface")

        for option in flavour.family.accentOptions {
            let optionPalette = flavour.resolvedPalette(accentRGB: option.rgb)
            let resolved = flavour.resolvedAccentHex(accentRGB: option.rgb)
            let customOutgoing = flavour.outgoingBubbleHex(accentRGB: option.rgb)
            let customOutgoingText = flavour.outgoingTextHex(accentRGB: option.rgb)
            #expect(!option.name.isEmpty)
            #expect(
                ModernThemeCatalog.wcagContrastRatio(resolved, optionPalette.canvas) >= 3.0,
                "\(flavour.rawValue): accent \(String(option.rgb, radix: 16)) on canvas")
            #expect(
                ModernThemeCatalog.wcagContrastRatio(resolved, optionPalette.surface) >= 3.0,
                "\(flavour.rawValue): accent \(String(option.rgb, radix: 16)) on surface")
            #expect(
                ModernThemeCatalog.wcagContrastRatio(customOutgoingText, customOutgoing) >= 4.5,
                "\(flavour.rawValue): outgoingText on custom solid outgoing \(String(option.rgb, radix: 16))")
        }

        let theme = flavour.theme()
        #expect(theme.isDark == flavour.isDark)
        #expect(theme.wallpaper.kind == .gradient)
        #expect(theme.wallpaper.patternId == "modern-grain")
        #expect(theme.bubbles.outgoingFillColors.count == 1)
        #expect((theme.bubbles.outgoingStroke != nil) == flavour.palette.bordered)
        #expect((theme.bubbles.incomingStroke != nil) == (flavour.palette.bordered || flavour.isOLED))

        for fill in ModernBubbleFill.allCases {
            let filledTheme = flavour.theme(
                accentRGB: nil,
                secondaryAccentRGB: flavour.family.defaultSecondaryAccent,
                bubbleFill: fill
            )
            let textHex = filledTheme.bubbles.outgoingText.rgbHex
            for stop in filledTheme.bubbles.outgoingFillColors {
                #expect(
                    ModernThemeCatalog.wcagContrastRatio(textHex, stop.rgbHex) >= 4.5,
                    "\(flavour.rawValue) fill \(fill.rawValue): outgoingText on stop \(String(stop.rgbHex, radix: 16))")
            }
        }
    }

    @Test(arguments: ModernFontFamily.allCases)
    func unifiedTypographyResolvesModernFamiliesAndMatchesLineSpacing(_ family: ModernFontFamily) {
        let token = DiguesTypography.messageBody()
        let defaultFont = token.uiFont(for: .large, family: family)
        let largerFont = token.uiFont(for: .xxxLarge, family: family)
        #expect(largerFont.pointSize > defaultFont.pointSize)

        let spacing = DiguesTypography.messageLineSpacing(for: DiguesTypography.defaultBaseSize, family: family)
        #expect(spacing == DiguesTypography.messageLineSpacing(for: defaultFont))

        // Code spans stay monospaced regardless of Modern font family.
        let codeFont = MessageTextStyle.uiFont(.code, base: 17, family: family)
        #expect(codeFont.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
    }

    @Test func modernAppearanceDecodesLegacyFieldsGracefully() throws {
        let legacyOLED = Data(#"{"family":"catppuccin","scheme":"dark","darkFlavour":"catppuccinOLED"}"#.utf8)
        let decodedOLED = try JSONDecoder().decode(ModernAppearance.self, from: legacyOLED)
        #expect(decodedOLED.family == .catppuccin)
        #expect(decodedOLED.mode == .oled)

        let removedFamily = Data(#"{"family":"solarized","scheme":"light"}"#.utf8)
        let decodedRemoved = try JSONDecoder().decode(ModernAppearance.self, from: removedFamily)
        #expect(decodedRemoved.family == .digues)
        #expect(decodedRemoved.mode == .light)
    }

    @Test func layoutNormalizedEnforcesInvariants() {
        // Chats is always present and deduplicated.
        var missingChats = ModernLayout(tabs: [.settings, .contacts, .settings])
        missingChats = missingChats.normalized()
        #expect(missingChats.tabs == [.chats, .settings, .contacts])

        // Trailing button is derived from bottom bar style.
        let oneHanded = ModernLayout(bottom: .searchAndCompose).normalized()
        #expect(oneHanded.trailing == .edit)

        let pill = ModernLayout(bottom: .searchPill).normalized()
        #expect(pill.trailing == .compose)

        // Settings always reachable: when not in bottom tabs, leading must be .profile.
        let noSettingsTab = ModernLayout(leading: .none, bottom: .tabs, tabs: [.chats, .contacts]).normalized()
        #expect(noSettingsTab.leading == .profile)

        let nonTabs = ModernLayout(leading: .edit, bottom: .searchPill).normalized()
        #expect(nonTabs.leading == .profile)

        // When settings IS in bottom tabs, leading .edit or .none is allowed.
        let withSettingsTab = ModernLayout(leading: .edit, bottom: .tabs, tabs: [.chats, .contacts, .settings])
            .normalized()
        #expect(withSettingsTab.leading == .edit)
    }

    @Test(arguments: ModernLayout.Preset.allCases)
    func presetRoundTripsMatchingPreset(_ preset: ModernLayout.Preset) {
        let layout = ModernLayout.preset(preset)
        #expect(layout == layout.normalized())
        #expect(layout.matchingPreset == preset)
    }

    @Test func customLayoutHasNoMatchingPreset() {
        let custom = ModernLayout(leading: .none, bottom: .tabs, tabs: [.chats, .settings])
        #expect(custom.matchingPreset == nil)
    }

    @Test func legacyCapsuleFolderStyleDecodesToPills() throws {
        let legacy = Data(#"{"folders":"capsule","density":"compact","avatarShape":"squircle"}"#.utf8)
        let decoded = try JSONDecoder().decode(ModernLayout.self, from: legacy)
        #expect(decoded.folders == .pills)
        #expect(decoded.tabBarTrailing == .search)
        #expect(!decoded.swipeToSettings)
        #expect(decoded.trailingOverride == nil)
    }

    @Test func layoutEnforcesMinimumTwoTabsAndSupportsReorderAndVisibility() {
        let single = ModernLayout(bottom: .tabs, tabs: [.chats]).normalized()
        #expect(single.tabs == [.chats, .contacts])
        #expect(!single.canHide(.chats))
        #expect(!single.canHide(.contacts))

        let all = ModernLayout(bottom: .tabs, tabs: [.contacts, .chats, .settings]).normalized()
        #expect(all.canHide(.contacts))
        #expect(all.canHide(.settings))

        let reordered = all.movingTab(.settings, by: -1)
        #expect(reordered.tabs == [.contacts, .settings, .chats])

        let moved = reordered.movingTabs(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(moved.tabs == [.chats, .contacts, .settings])

        let hidden = moved.settingVisible(false, for: .settings)
        #expect(hidden.tabs == [.chats, .contacts])
        #expect(hidden.hiddenTabs == [.settings])
        #expect(hidden.settingVisible(false, for: .contacts).tabs == [.chats, .contacts])

        let restored = hidden.settingVisible(true, for: .settings)
        #expect(restored.tabs == [.chats, .contacts, .settings])
    }

    @Test func tabBarTrailingAndTrailingOverrideWorkAsExpected() {
        let focused = ModernLayout.preset(.focused)
        #expect(focused.showsTabBarSearch)
        #expect(focused.showsTabBarCompose)
        #expect(focused.trailing == .edit)
        #expect(focused.swipeToSettings)

        var overridden = focused
        overridden.trailingOverride = .archive
        #expect(overridden.trailing == .archive)
        #expect(overridden.matchingPreset == nil)

        let composeOnly = ModernLayout(bottom: .tabs, tabBarTrailing: .compose, tabs: [.chats, .settings])
        #expect(!composeOnly.showsTabBarSearch)
        #expect(composeOnly.showsTabBarCompose)
        #expect(composeOnly.trailing == .edit)

        let tabsOnly = ModernLayout(bottom: .tabs, tabBarTrailing: .none, tabs: [.chats, .settings])
        #expect(!tabsOnly.showsTabBarSearch)
        #expect(!tabsOnly.showsTabBarCompose)
        #expect(tabsOnly.trailing == .compose)
    }

    @Test(
        arguments: [
            (430, 440, false, true),
            (416, 440, false, true),
            (415, 440, false, false),
            (200, 440, false, false),
            (10, 440, true, true),
            (24, 440, true, true),
            (25, 440, true, false),
            (430, 440, true, false),
            (10, 0, false, false),
        ] as [(CGFloat, CGFloat, Bool, Bool)])
    func trailingEdgeDetectionRespectsLTRAndRTL(startX: CGFloat, width: CGFloat, isRTL: Bool, expected: Bool) {
        #expect(SettingsEdgeSwipe.isInTrailingEdge(startX: startX, width: width, isRTL: isRTL) == expected)
    }

    @Test func settingsSearchFindsHomeNavigationForNewKeywords() {
        let items = SettingsSearchEngine.catalog(hasAvatar: false, canLinkDevice: true, isModernMode: true)
        #expect(SettingsSearchEngine.search(items: items, query: "photos").contains { $0.action == .homeNavigation })
        #expect(SettingsSearchEngine.search(items: items, query: "tab bar").contains { $0.action == .homeNavigation })
        #expect(SettingsSearchEngine.search(items: items, query: "swipe settings").contains { $0.action == .homeNavigation })
        #expect(SettingsSearchEngine.search(items: items, query: "floating").contains { $0.action == .homeNavigation })
    }

    @Test func modernModeReturnsCatalogThemeWhileClassicIsUntouched() {
        var settings = AppearanceSettings()
        #expect(settings.resolvedHomeMode == .classic)
        #expect(settings.theme(.classic).wallpaper.kind == .meshWithPattern)

        settings.homeMode = .modern
        settings.modern = ModernAppearance(family: .catppuccin, mode: .dark)
        let modernDark = settings.theme(.night)
        #expect(modernDark.isDark)
        #expect(modernDark.wallpaper.hasWallpaper)
        let expectedCatppuccinBg = ModernWallpaperCatalog.palette(
            forId: ModernThemeFamily.catppuccin.defaultWallpaperId, flavour: .catppuccinMocha
        ).baseBackground.rgbHex
        #expect(modernDark.wallpaper.baseBackground.rgbHex == expectedCatppuccinBg)

        settings.setModernWallpaperChoice(.none, chat: nil)
        let modernSolid = settings.theme(.night)
        #expect(modernSolid.wallpaper.kind == .solid)
        #expect(modernSolid.wallpaper.baseBackground.rgbHex == 0x1E1E2E)
    }

    @Test func brightOutgoingBubblesUseDarkInk() {
        #expect(ModernThemeFlavour.cyberpunkDark.outgoingTextHex() == 0x17140A)
        #expect(ModernThemeFlavour.cyberpunkDark.outgoingBubbleHex() == 0xFCEE0A)
        #expect(ModernThemeFlavour.cyberpunkOLED.outgoingTextHex() == 0x17140A)
        #expect(ModernThemeFlavour.cyberpunkOLED.outgoingBubbleHex() == 0xFCEE0A)
        #expect(ModernThemeFlavour.diguesLight.outgoingTextHex() == 0xFFFFFF)

        let cyberpunkTheme = ModernThemeFlavour.cyberpunkDark.theme()
        #expect(cyberpunkTheme.bubbles.outgoingText.rgbHex == 0x17140A)
    }

    @Test func removedVibrantFamiliesMigrateToDiguesWithVividAccent() throws {
        let cases: [(String, UInt32)] = [
            ("solar", 0xFACC15),
            ("sunset", 0xFF5A36),
            ("cobalt", 0x2C6BED),
        ]
        for (rawFamily, expectedHex) in cases {
            let modernJSON = Data(#"{"family":"\#(rawFamily)","mode":"dark"}"#.utf8)
            let decodedModern = try JSONDecoder().decode(ModernAppearance.self, from: modernJSON)
            #expect(decodedModern.family == .digues)
            #expect(decodedModern.customAccentHex == expectedHex)

            let chatJSON = Data(#"{"modernFamily":"\#(rawFamily)"}"#.utf8)
            let decodedChat = try JSONDecoder().decode(ChatStyle.self, from: chatJSON)
            #expect(decodedChat.modernFamily == .digues)
            #expect(decodedChat.modernCustomAccentHex == expectedHex)
        }
    }

    @Test func themeDocumentRoundTripsJSONAndRejectsUnsupportedVersion() throws {
        let appearance = ModernAppearance(
            family: .cyberpunk,
            mode: .dark,
            customAccentHex: 0xFCEE0A,
            secondaryAccentHex: 0x00F0FF,
            bubbleShape: .square,
            bubbleFill: .outline,
            iconStyle: .tinted,
            font: .monospaced,
            wallpaperGrain: 0.72
        )
        let doc = DiguesThemeDocument(
            name: "Night City HUD",
            theme: appearance,
            wallpaperPreset: "neon-cyan"
        )
        let data = try doc.encodeJSON()
        let decoded = try DiguesThemeDocument.decodeJSON(data)
        #expect(decoded.schemaVersion == DiguesThemeDocument.currentSchemaVersion)
        #expect(decoded.id != doc.id)
        #expect(decoded.name == "Night City HUD")
        #expect(decoded.theme.family == .cyberpunk)
        #expect(decoded.theme.customAccentHex == 0xFCEE0A)
        #expect(decoded.theme.secondaryAccentHex == 0x00F0FF)
        #expect(decoded.theme.bubbleShape == .square)
        #expect(decoded.theme.bubbleFill == .outline)
        #expect(decoded.theme.iconStyle == .tinted)
        #expect(decoded.wallpaperPreset == "neon-cyan")

        let outOfRangeHex = Data(#"{"family":"digues","customAccentHex":4294967295}"#.utf8)
        let decodedOutOfRange = try JSONDecoder().decode(ModernAppearance.self, from: outOfRangeHex)
        #expect(decodedOutOfRange.customAccentHex == nil)

        let unsupported = Data(#"{"schemaVersion":99,"name":"Future","theme":{"family":"digues"}}"#.utf8)
        #expect(throws: DiguesThemeDocument.ImportError.unsupportedVersion(99)) {
            _ = try DiguesThemeDocument.decodeJSON(unsupported)
        }
    }

    @Test func chatStyleDecodesLegacyJSONWithoutModernFields() throws {
        let json = Data(#"{"accent":"blue"}"#.utf8)
        let decoded = try JSONDecoder().decode(ChatStyle.self, from: json)
        #expect(decoded.accent == "blue")
        #expect(decoded.background == nil)
        #expect(decoded.modernFamily == nil)
        #expect(decoded.modernAccentIndex == nil)
    }

    @Test func setChatModernThemeUpdatesAndPrunesEmptyChatStyle() {
        var settings = AppearanceSettings()
        let key = AppearanceSettings.chatKey(accountId: 1, chatId: 42)

        settings.setChatModernTheme(family: .tokyoNight, accentIndex: 2, chat: key)
        #expect(settings.chats[key]?.modernFamily == .tokyoNight)
        #expect(settings.chats[key]?.modernAccentIndex == 2)

        settings.setChatModernTheme(family: nil, accentIndex: nil, chat: key)
        #expect(settings.chats[key] == nil)
    }

    @Test func perChatModernThemeAndWallpaperChoiceApplyWithoutLeakingToGlobal() {
        var settings = AppearanceSettings()
        settings.homeMode = .modern
        settings.modern = ModernAppearance(family: .digues, mode: .system)

        let chatA = AppearanceSettings.chatKey(accountId: 1, chatId: 10)
        let chatB = AppearanceSettings.chatKey(accountId: 1, chatId: 11)
        settings.setChatModernTheme(family: .gruvbox, accentIndex: 1, chat: chatA)
        settings.setModernWallpaperChoice(.photo(.gradient(colors: [0x112233, 0x445566])), chat: chatA)
        settings.setModernWallpaperChoice(.none, chat: chatB)

        let themeA = settings.theme(.night, chat: chatA)
        let expectedAccentA = ModernThemeFamily.gruvbox.darkFlavour.resolvedAccentHex(
            accentRGB: ModernThemeFamily.gruvbox.accents[1])
        #expect(themeA.accent.rgbHex == expectedAccentA)
        #expect(themeA.wallpaper.kind == .gradient)
        #expect(themeA.wallpaper.meshColors.map(\.rgbHex) == [0x112233, 0x445566])

        let themeB = settings.theme(.night, chat: chatB)
        #expect(themeB.wallpaper.kind == .solid)
        #expect(themeB.wallpaper.baseBackground.rgbHex == ModernThemeFlavour.diguesDark.palette.canvas)

        let globalTheme = settings.theme(.night, chat: nil)
        #expect(globalTheme.accent.rgbHex == ModernThemeFlavour.diguesDark.resolvedAccentHex())
        #expect(globalTheme.wallpaper.hasWallpaper)
        let expectedDiguesBg = ModernWallpaperCatalog.palette(
            forId: nil, flavour: .diguesDark
        ).baseBackground.rgbHex
        #expect(globalTheme.wallpaper.baseBackground.rgbHex == expectedDiguesBg)
    }

    @Test func wallpaperCatalogAndChoiceResolution() throws {
        #expect(ModernWallpaperCatalog.all.count == 16)
        #expect(Set(ModernWallpaperCatalog.all.map(\.id)).count == 16)
        #expect(ModernWallpaperCatalog.all.filter(\.isAdaptive).count == 4)
        #expect(ModernWallpaperCatalog.all.filter { !$0.isAdaptive }.count == 12)
        #expect(ModernWallpaperCatalog.all.filter(\.isAdaptive).allSatisfy { $0.suggestedAccent == nil })
        #expect(ModernWallpaperCatalog.all.filter { !$0.isAdaptive }.allSatisfy { $0.suggestedAccent != nil })

        for preset in ModernBubbleGradientPreset.all {
            #expect(ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, preset.primaryHex) >= 4.5)
            #expect(ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, preset.secondaryHex) >= 4.5)
            #expect(ModernThemeCatalog.wcagContrastRatio(preset.primaryHex, 0x000000) >= 3.0)
            #expect(ModernThemeCatalog.wcagContrastRatio(preset.secondaryHex, 0x000000) >= 3.0)
        }

        let sandLight = ModernWallpaperCatalog.palette(forId: "warm-sand", flavour: .diguesLight)
        let sandDark = ModernWallpaperCatalog.palette(forId: "warm-sand", flavour: .diguesDark)
        #expect(sandLight.kind == .gradient)
        #expect(sandLight.patternId == "modern-grain")
        #expect(sandLight.baseBackground.rgbHex != sandDark.baseBackground.rgbHex)

        let smooth = ModernWallpaperCatalog.palette(forId: ModernWallpaperCatalog.themeSmoothId, flavour: .tokyoNight)
        #expect(smooth.kind == .gradient)
        #expect(smooth.meshColors.count == 4)
        #expect(smooth.patternId.isEmpty)

        let solid = ModernWallpaperCatalog.palette(forId: ModernWallpaperCatalog.themeSolidId, flavour: .cyberpunkLight)
        #expect(solid.kind == .solid)

        let fallback = ModernWallpaperCatalog.palette(forId: "removed-legacy-id", flavour: .diguesDark)
        #expect(fallback.kind == .gradient)
        #expect(fallback.patternId == "modern-grain")

        var settings = AppearanceSettings()
        settings.homeMode = .modern
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 99)

        settings.setModernWallpaperChoice(.preset("warm-sand"), chat: nil)
        #expect(settings.modernWallpaperChoice(forChat: nil) == .preset("warm-sand"))

        settings.setModernWallpaperChoice(.preset(ModernWallpaperCatalog.themeGrainId), chat: nil)
        #expect(settings.modernWallpaperId == nil)

        settings.setModernWallpaperChoice(.preset("cobalt-slate"), chat: chatKey)
        #expect(settings.modernWallpaperChoice(forChat: chatKey) == .preset("cobalt-slate"))

        settings.setModernWallpaperChoice(.inherit, chat: chatKey)
        #expect(settings.chats[chatKey] == nil)
    }

    @Test(arguments: ModernThemeFlavour.allCases)
    func adaptiveWallpapersAreDistinctFromNone(_ flavour: ModernThemeFlavour) {
        let none = ModernWallpaperCatalog.palette(forId: ModernWallpaperCatalog.noneId, flavour: flavour)
        let grain = ModernWallpaperCatalog.palette(forId: ModernWallpaperCatalog.themeGrainId, flavour: flavour)
        let smooth = ModernWallpaperCatalog.palette(forId: ModernWallpaperCatalog.themeSmoothId, flavour: flavour)
        let solid = ModernWallpaperCatalog.palette(forId: ModernWallpaperCatalog.themeSolidId, flavour: flavour)

        #expect(none.kind == .solid)
        #expect(grain.kind == .gradient)
        #expect(grain.patternId == "modern-grain")
        #expect(grain.meshColors.first?.rgbHex != none.baseBackground.rgbHex)
        #expect(smooth.kind == .gradient)
        #expect(smooth.meshColors.count == 4)
        #expect(smooth.patternId.isEmpty)
        #expect(solid.kind == .solid)
        #expect(solid.baseBackground.rgbHex != none.baseBackground.rgbHex)
    }

    @Test func customAccentSupportsCodableWCAGAndPerChatOverride() throws {
        let legacyJSON = Data(#"{"family":"tokyoNight","mode":"dark","accentIndex":1}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(ModernAppearance.self, from: legacyJSON)
        #expect(legacyDecoded.customAccentHex == nil)
        #expect(legacyDecoded.accentIndex == 1)

        for flavour in [ModernThemeFlavour.diguesLight, .diguesDark, .diguesOLED, .cyberpunkDark, .monokaiDark] {
            for extremeHex: UInt32 in [0xFFFF00, 0x000000, 0xFF2E97, 0x06D6A0] {
                let p = flavour.palette
                let resolved = flavour.resolvedAccentHex(accentRGB: extremeHex)
                let outgoing = flavour.outgoingBubbleHex(accentRGB: extremeHex)
                let outgoingText = flavour.outgoingTextHex(accentRGB: extremeHex)
                #expect(
                    ModernThemeCatalog.wcagContrastRatio(resolved, p.canvas) >= 3.0,
                    "\(flavour.rawValue): custom \(String(extremeHex, radix: 16)) on canvas")
                #expect(
                    ModernThemeCatalog.wcagContrastRatio(resolved, p.surface) >= 3.0,
                    "\(flavour.rawValue): custom \(String(extremeHex, radix: 16)) on surface")
                #expect(
                    ModernThemeCatalog.wcagContrastRatio(outgoingText, outgoing) >= 4.5,
                    "\(flavour.rawValue): custom \(String(extremeHex, radix: 16)) outgoing text")
            }
        }

        var settings = AppearanceSettings()
        settings.homeMode = .modern
        settings.modern = ModernAppearance(family: .digues, mode: .dark)
        let chatKey = AppearanceSettings.chatKey(accountId: 1, chatId: 55)

        settings.setChatModernTheme(family: nil, accentIndex: nil, customAccentHex: 0xFF2E97, chat: chatKey)
        let chatModern = settings.resolvedModern(forChat: chatKey)
        #expect(chatModern.customAccentHex == 0xFF2E97)
        #expect(chatModern.accentIndex == nil)
        #expect(
            settings.theme(.night, chat: chatKey).accent.rgbHex
                == ModernThemeFlavour.diguesDark.resolvedAccentHex(accentRGB: 0xFF2E97))

        settings.setChatModernTheme(family: nil, accentIndex: nil, customAccentHex: nil, chat: chatKey)
        #expect(settings.chats[chatKey] == nil)
    }

    @Test(arguments: [ModernThemeFlavour.terminalPhosphor, .terminalAmber])
    func terminalDarkAndOLEDShiftPaletteToCustomAccent(_ flavour: ModernThemeFlavour) {
        let defaultPalette = flavour.resolvedPalette(accentRGB: nil)
        #expect(defaultPalette == flavour.palette)

        for accent: UInt32 in [0x22D3EE, 0xFB7185, 0x93C5FD, 0x8B5CF6, 0xFFB000, 0x33FF66] {
            let p = flavour.resolvedPalette(accentRGB: accent)
            #expect(
                ModernThemeCatalog.wcagContrastRatio(p.primaryText, p.canvas) >= 4.5,
                "\(flavour.rawValue) accent \(String(accent, radix: 16)): primaryText on canvas")
            #expect(
                ModernThemeCatalog.wcagContrastRatio(p.primaryText, p.surface) >= 4.5,
                "\(flavour.rawValue) accent \(String(accent, radix: 16)): primaryText on surface")
            #expect(
                ModernThemeCatalog.wcagContrastRatio(p.secondaryText, p.canvas) >= 4.5,
                "\(flavour.rawValue) accent \(String(accent, radix: 16)): secondaryText on canvas")
            #expect(
                ModernThemeCatalog.wcagContrastRatio(p.secondaryText, p.surface) >= 4.5,
                "\(flavour.rawValue) accent \(String(accent, radix: 16)): secondaryText on surface")
            if accent != flavour.palette.defaultAccent {
                #expect(p.primaryText != flavour.palette.primaryText)
                #expect(p.border != flavour.palette.border)
            }
            let theme = flavour.theme(accentRGB: accent)
            #expect(theme.list.primaryText.rgbHex == p.primaryText)
            #expect(theme.chrome.navBarPrimaryText.rgbHex == p.primaryText)
        }
    }

    @Test func perChatFamilyOverrideResetsPerFamilyDefaultsAndSameFamilyInheritsWallpaper() {
        var settings = AppearanceSettings()
        settings.homeMode = .modern
        settings.modern = ModernAppearance(
            family: .digues,
            mode: .dark,
            secondaryAccentHex: 0xFF00AA,
            bubbleShape: .pill,
            bubbleFill: .gradient,
            iconStyle: .monochrome,
            font: .inter
        )
        settings.setModernWallpaperChoice(.preset("warm-sand"), chat: nil)

        let differentChat = AppearanceSettings.chatKey(accountId: 1, chatId: 77)
        settings.setChatModernTheme(family: .cyberpunk, accentIndex: nil, chat: differentChat)
        let cyberpunkChat = settings.resolvedModern(forChat: differentChat)
        #expect(cyberpunkChat.resolvedFont == .monospaced)
        #expect(cyberpunkChat.resolvedBubbleShape == .square)
        #expect(cyberpunkChat.resolvedBubbleFill == .outline)
        #expect(cyberpunkChat.secondaryAccentHex == nil)
        #expect(settings.resolvedModern(forChat: nil).resolvedFont == .inter)

        let sameFamilyChat = AppearanceSettings.chatKey(accountId: 1, chatId: 78)
        settings.setChatModernTheme(family: .digues, accentIndex: 1, chat: sameFamilyChat)
        let expectedSand = ModernWallpaperCatalog.palette(
            forId: "warm-sand",
            flavour: .diguesDark,
            accentRGB: ModernThemeFamily.digues.accents[1]
        ).baseBackground.rgbHex
        #expect(settings.theme(.night, chat: sameFamilyChat).wallpaper.baseBackground.rgbHex == expectedSand)
    }

    @Test func automaticTrailingAvoidsDuplicatingLeadingEdit() {
        let layout = ModernLayout(
            leading: .edit,
            trailingOverride: nil,
            bottom: .tabs,
            tabBarTrailing: .searchAndCompose,
            tabs: [.chats, .contacts, .settings]
        ).normalized()
        #expect(layout.trailing == .none)

        let withProfile = ModernLayout(
            leading: .profile,
            trailingOverride: nil,
            bottom: .tabs,
            tabBarTrailing: .searchAndCompose,
            tabs: [.chats, .contacts, .settings]
        ).normalized()
        #expect(withProfile.trailing == .edit)
    }
}
