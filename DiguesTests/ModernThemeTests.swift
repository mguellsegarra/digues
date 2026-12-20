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

        #expect(outgoingText == 0xFFFFFF || outgoingText == 0x111111)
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

        for familyAccent in flavour.family.accents {
            let resolved = flavour.resolvedAccentHex(accentRGB: familyAccent)
            let customOutgoing = flavour.outgoingBubbleHex(accentRGB: familyAccent)
            let customOutgoingText = flavour.outgoingTextHex(accentRGB: familyAccent)
            #expect(
                ModernThemeCatalog.wcagContrastRatio(resolved, p.canvas) >= 3.0,
                "\(flavour.rawValue): accent \(String(familyAccent, radix: 16)) on canvas")
            #expect(
                ModernThemeCatalog.wcagContrastRatio(resolved, p.surface) >= 3.0,
                "\(flavour.rawValue): accent \(String(familyAccent, radix: 16)) on surface")
            #expect(
                ModernThemeCatalog.wcagContrastRatio(customOutgoingText, customOutgoing) >= 4.5,
                "\(flavour.rawValue): outgoingText on custom solid outgoing \(String(familyAccent, radix: 16))")
        }

        let theme = flavour.theme()
        #expect(theme.isDark == flavour.isDark)
        #expect(theme.wallpaper.kind == .solid)
        #expect(theme.bubbles.outgoingFillColors.count == 1)
        #expect((theme.bubbles.outgoingStroke != nil) == flavour.isMonospacedBordered)
        #expect((theme.bubbles.incomingStroke != nil) == (flavour.isMonospacedBordered || flavour.isOLED))
    }

    @Test func modernDeliveryIndicatorMapsAllOutgoingStates() {
        let sending = MessageDeliveryStatus.sending.modernIndicator
        #expect(sending.symbol == "clock")
        #expect(!sending.isAccent && !sending.isError)

        for state in [MessageDeliveryStatus.sent, .delivered] {
            let indicator = state.modernIndicator
            #expect(indicator.symbol == "checkmark")
            #expect(!indicator.isAccent && !indicator.isError)
        }

        let read = MessageDeliveryStatus.read.modernIndicator
        #expect(read.symbol == "checkmark.circle.fill")
        #expect(read.isAccent && !read.isError)

        let failed = MessageDeliveryStatus.failed.modernIndicator
        #expect(failed.symbol == "exclamationmark.circle.fill")
        #expect(!failed.isAccent && failed.isError)

        #expect(ModernDeliveryIndicator(coreState: 28) == read)
        #expect(ModernDeliveryIndicator(coreState: 10) == nil)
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

    @Test func monokaiAlwaysResolvesToDark() {
        var appearance = ModernAppearance(family: .monokai, scheme: .light)
        #expect(appearance.resolvedFlavour(systemIsDark: false).isDark)
        #expect(appearance.preferredColorScheme == .dark)

        appearance.darkFlavour = .monokaiOLED
        #expect(appearance.resolvedFlavour(systemIsDark: false) == .monokaiOLED)
    }

    @Test func layoutNormalizedEnforcesInvariants() {
        // Chats is always present and deduplicated.
        var missingChats = ModernLayout(tabs: [.settings, .contacts, .settings])
        missingChats = missingChats.normalized()
        #expect(missingChats.tabs == [.chats, .settings, .contacts])

        // Compose appears once: searchAndCompose forces trailing = .edit; others force trailing = .compose.
        let oneHanded = ModernLayout(trailing: .compose, bottom: .searchAndCompose).normalized()
        #expect(oneHanded.trailing == .edit)

        let pill = ModernLayout(trailing: .edit, bottom: .searchPill).normalized()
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
        let custom = ModernLayout(leading: .none, trailing: .compose, bottom: .tabs, tabs: [.chats, .settings])
        #expect(custom.matchingPreset == nil)
    }

    @Test func modernModeReturnsCatalogThemeWhileClassicIsUntouched() {
        var settings = AppearanceSettings()
        #expect(settings.resolvedHomeMode == .classic)
        #expect(settings.theme(.classic).wallpaper.kind == .meshWithPattern)

        settings.homeMode = .modern
        settings.modern = ModernAppearance(family: .catppuccin, darkFlavour: .catppuccinMocha)
        let modernDark = settings.theme(.night)
        #expect(modernDark.isDark)
        #expect(modernDark.wallpaper.kind == .solid)
        #expect(modernDark.wallpaper.baseBackground.rgbHex == 0x1E1E2E)
    }
}
