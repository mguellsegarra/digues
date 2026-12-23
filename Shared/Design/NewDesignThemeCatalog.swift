import Foundation
import SwiftUI

enum DesignMode: String, Codable, Hashable, Sendable {
    case classic
    case modern
}

enum NewDesignMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case system
    case light
    case dark
    case oled

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        case .oled: String(localized: "OLED")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark, .oled: .dark
        }
    }
}

struct NewDesignAccentOption: Sendable {
    let rgb: UInt32
    let name: LocalizedStringResource
}

enum NewDesignThemeFamily: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case digues
    case tokyoNight
    case catppuccin
    case gruvbox
    case monokai
    case cyberpunk

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .digues: "Digues"
        case .tokyoNight: "Tokyo Night"
        case .catppuccin: "Catppuccin"
        case .gruvbox: "Gruvbox"
        case .monokai: "Monokai"
        case .cyberpunk: String(localized: "Cyberpunk")
        }
    }

    var lightFlavour: NewDesignThemeFlavour {
        switch self {
        case .digues: .diguesLight
        case .tokyoNight: .tokyoDay
        case .catppuccin: .catppuccinLatte
        case .gruvbox: .gruvboxLight
        case .monokai: .monokaiLight
        case .cyberpunk: .cyberpunkLight
        }
    }

    var darkFlavour: NewDesignThemeFlavour {
        switch self {
        case .digues: .diguesDark
        case .tokyoNight: .tokyoNight
        case .catppuccin: .catppuccinMocha
        case .gruvbox: .gruvboxDark
        case .monokai: .monokaiDark
        case .cyberpunk: .cyberpunkDark
        }
    }

    var oledFlavour: NewDesignThemeFlavour {
        switch self {
        case .digues: .diguesOLED
        case .tokyoNight: .tokyoOLED
        case .catppuccin: .catppuccinOLED
        case .gruvbox: .gruvboxOLED
        case .monokai: .monokaiOLED
        case .cyberpunk: .cyberpunkOLED
        }
    }

    var defaultWallpaperId: String {
        switch self {
        case .digues, .gruvbox, .cyberpunk: NewDesignWallpaperCatalog.themeGrainId
        case .tokyoNight, .catppuccin: NewDesignWallpaperCatalog.themeSmoothId
        case .monokai: NewDesignWallpaperCatalog.noneId
        }
    }

    var accentOptions: [NewDesignAccentOption] {
        switch self {
        case .digues: Self.diguesAccents
        case .tokyoNight: Self.tokyoAccents
        case .catppuccin: Self.catppuccinAccents
        case .gruvbox: Self.gruvboxAccents
        case .monokai: Self.monokaiAccents
        case .cyberpunk: Self.cyberpunkAccents
        }
    }

    var rawGroupAuthorPalette: [UInt32] {
        switch self {
        case .digues: [0xE05A4F, 0xD97706, 0x16A34A, 0x0D9488, 0x2563EB, 0x9333EA]
        case .tokyoNight: [0xF7768E, 0xFF9E64, 0x9ECE6A, 0x2AC3DE, 0x7AA2F7, 0xBB9AF7]
        case .catppuccin: [0xE78284, 0xEF9F76, 0xA6D189, 0x81C8BE, 0x8CAAEE, 0xCA9EE6]
        case .gruvbox: [0xFB4934, 0xFE8019, 0xB8BB26, 0x8EC07C, 0x83A598, 0xD3869B]
        case .monokai: [0xF92672, 0xFD971F, 0xE6DB74, 0xA6E22E, 0x66D9EF, 0xAE81FF]
        case .cyberpunk: [0xF0287F, 0xE0531A, 0xA88A00, 0x00976A, 0x0091B5, 0xA45CFF]
        }
    }

    nonisolated private static let diguesAccents: [NewDesignAccentOption] = [
        .init(rgb: 0xA9309A, name: "Magenta"),
        .init(rgb: 0x2563EB, name: "Blue"),
        .init(rgb: 0x077D92, name: "Teal"),
        .init(rgb: 0x1D8663, name: "Green"),
        .init(rgb: 0xB45309, name: "Amber"),
        .init(rgb: 0xE11D48, name: "Rose"),
        .init(rgb: 0x6058CA, name: "Indigo"),
    ]

    nonisolated private static let tokyoAccents: [NewDesignAccentOption] = [
        .init(rgb: 0x7AA2F7, name: "Blue"),
        .init(rgb: 0x2AC3DE, name: "Cyan"),
        .init(rgb: 0xBB9AF7, name: "Purple"),
        .init(rgb: 0x9ECE6A, name: "Green"),
        .init(rgb: 0xFF9E64, name: "Orange"),
        .init(rgb: 0xF7768E, name: "Rose"),
    ]

    nonisolated private static let catppuccinAccents: [NewDesignAccentOption] = [
        .init(rgb: 0x8839EF, name: "Purple"),
        .init(rgb: 0x1E66F5, name: "Blue"),
        .init(rgb: 0x7287FD, name: "Indigo"),
        .init(rgb: 0x179299, name: "Teal"),
        .init(rgb: 0xFE640B, name: "Orange"),
        .init(rgb: 0xEA76CB, name: "Pink"),
        .init(rgb: 0xD20F39, name: "Red"),
    ]

    nonisolated private static let gruvboxAccents: [NewDesignAccentOption] = [
        .init(rgb: 0xFE8019, name: "Orange"),
        .init(rgb: 0xFABD2F, name: "Yellow"),
        .init(rgb: 0xB8BB26, name: "Lime"),
        .init(rgb: 0x8EC07C, name: "Green"),
        .init(rgb: 0x83A598, name: "Cyan"),
        .init(rgb: 0xD3869B, name: "Purple"),
        .init(rgb: 0xFB4934, name: "Red"),
    ]

    nonisolated private static let monokaiAccents: [NewDesignAccentOption] = [
        .init(rgb: 0xA6E22E, name: "Lime"),
        .init(rgb: 0xF92672, name: "Magenta"),
        .init(rgb: 0x66D9EF, name: "Cyan"),
        .init(rgb: 0xFD971F, name: "Orange"),
        .init(rgb: 0xE6DB74, name: "Yellow"),
        .init(rgb: 0xAE81FF, name: "Purple"),
    ]

    nonisolated private static let cyberpunkAccents: [NewDesignAccentOption] = [
        .init(rgb: 0xFF2A85, name: "Pink"),
        .init(rgb: 0x00F0FF, name: "Cyan"),
        .init(rgb: 0xFCEE0A, name: "Yellow"),
        .init(rgb: 0xB967FF, name: "Violet"),
        .init(rgb: 0x05FFA1, name: "Mint"),
        .init(rgb: 0xFF6B2B, name: "Orange"),
    ]
}

struct NewDesignPalette: Equatable, Hashable, Sendable {
    let canvas: UInt32
    let surface: UInt32
    let elevatedSurface: UInt32
    let primaryText: UInt32
    let secondaryText: UInt32
    let tertiaryText: UInt32
    let incomingBubble: UInt32
    let border: UInt32
    let defaultAccent: UInt32
}

enum NewDesignThemeFlavour: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case diguesLight, diguesDark, diguesOLED
    case tokyoDay, tokyoNight, tokyoOLED
    case catppuccinLatte, catppuccinMocha, catppuccinOLED
    case gruvboxLight, gruvboxDark, gruvboxOLED
    case monokaiLight, monokaiDark, monokaiOLED
    case cyberpunkLight, cyberpunkDark, cyberpunkOLED

    var id: String { rawValue }

    var family: NewDesignThemeFamily {
        switch self {
        case .diguesLight, .diguesDark, .diguesOLED: .digues
        case .tokyoDay, .tokyoNight, .tokyoOLED: .tokyoNight
        case .catppuccinLatte, .catppuccinMocha, .catppuccinOLED: .catppuccin
        case .gruvboxLight, .gruvboxDark, .gruvboxOLED: .gruvbox
        case .monokaiLight, .monokaiDark, .monokaiOLED: .monokai
        case .cyberpunkLight, .cyberpunkDark, .cyberpunkOLED: .cyberpunk
        }
    }

    var isDark: Bool {
        switch self {
        case .diguesLight, .tokyoDay, .catppuccinLatte, .gruvboxLight, .monokaiLight, .cyberpunkLight:
            false
        default:
            true
        }
    }

    var isOLED: Bool {
        switch self {
        case .diguesOLED, .tokyoOLED, .catppuccinOLED, .gruvboxOLED, .monokaiOLED, .cyberpunkOLED:
            true
        default:
            false
        }
    }

    var palette: NewDesignPalette {
        switch self {
        case .diguesLight:
            .init(
                canvas: 0xFFFFFF, surface: 0xF2F2F7, elevatedSurface: 0xE5E5EA,
                primaryText: 0x111111, secondaryText: 0x595960, tertiaryText: 0x76767D,
                incomingBubble: 0xF2F2F7, border: 0xDCDCE2, defaultAccent: 0xA9309A)
        case .diguesDark:
            .init(
                canvas: 0x141414, surface: 0x1E1E1E, elevatedSurface: 0x282828,
                primaryText: 0xF5F5F5, secondaryText: 0xA3A3A8, tertiaryText: 0x7A7A80,
                incomingBubble: 0x1E1E1E, border: 0x2E2E30, defaultAccent: 0xD860C4)
        case .diguesOLED:
            .init(
                canvas: 0x000000, surface: 0x121212, elevatedSurface: 0x1E1E1E,
                primaryText: 0xF5F5F5, secondaryText: 0xA1A1A6, tertiaryText: 0x76767B,
                incomingBubble: 0x121212, border: 0x262628, defaultAccent: 0xD860C4)

        case .catppuccinLatte:
            .init(
                canvas: 0xEFF1F5, surface: 0xE6E9EF, elevatedSurface: 0xDCE0E8,
                primaryText: 0x4C4F69, secondaryText: 0x5C5F77, tertiaryText: 0x6C6F85,
                incomingBubble: 0xE6E9EF, border: 0xCCD0DA, defaultAccent: 0x8839EF)
        case .catppuccinMocha:
            .init(
                canvas: 0x1E1E2E, surface: 0x313244, elevatedSurface: 0x45475A,
                primaryText: 0xCDD6F4, secondaryText: 0xBAC2DE, tertiaryText: 0xA6ADC8,
                incomingBubble: 0x313244, border: 0x45475A, defaultAccent: 0xCBA6F7)
        case .catppuccinOLED:
            .init(
                canvas: 0x000000, surface: 0x11111B, elevatedSurface: 0x1E1E2E,
                primaryText: 0xCDD6F4, secondaryText: 0xBAC2DE, tertiaryText: 0xA6ADC8,
                incomingBubble: 0x11111B, border: 0x313244, defaultAccent: 0xCBA6F7)

        case .gruvboxLight:
            .init(
                canvas: 0xFBF1C7, surface: 0xEBDBB2, elevatedSurface: 0xD5C4A1,
                primaryText: 0x282828, secondaryText: 0x504945, tertiaryText: 0x665C54,
                incomingBubble: 0xEBDBB2, border: 0xD5C4A1, defaultAccent: 0xAF3A03)
        case .gruvboxDark:
            .init(
                canvas: 0x282828, surface: 0x3C3836, elevatedSurface: 0x504945,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x3C3836, border: 0x504945, defaultAccent: 0xFE8019)
        case .gruvboxOLED:
            .init(
                canvas: 0x000000, surface: 0x161616, elevatedSurface: 0x282828,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x161616, border: 0x3C3836, defaultAccent: 0xFE8019)

        case .tokyoDay:
            .init(
                canvas: 0xE1E2E7, surface: 0xD5D6DB, elevatedSurface: 0xC8C9D0,
                primaryText: 0x343B58, secondaryText: 0x4A5270, tertiaryText: 0x616B8A,
                incomingBubble: 0xD5D6DB, border: 0xBFC1CC, defaultAccent: 0x2E7DE9)
        case .tokyoNight:
            .init(
                canvas: 0x1A1B26, surface: 0x24283B, elevatedSurface: 0x343B58,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x24283B, border: 0x343B58, defaultAccent: 0x7AA2F7)
        case .tokyoOLED:
            .init(
                canvas: 0x000000, surface: 0x13141C, elevatedSurface: 0x1F2335,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x13141C, border: 0x292E42, defaultAccent: 0x7AA2F7)

        case .monokaiLight:
            .init(
                canvas: 0xFAF4F2, surface: 0xEFE8E5, elevatedSurface: 0xE3DAD6,
                primaryText: 0x272822, secondaryText: 0x57554C, tertiaryText: 0x75715E,
                incomingBubble: 0xEFE8E5, border: 0xDDD4CF, defaultAccent: 0xF92672)
        case .monokaiDark:
            .init(
                canvas: 0x272822, surface: 0x33342C, elevatedSurface: 0x3E3D32,
                primaryText: 0xF8F8F2, secondaryText: 0xC2C0B4, tertiaryText: 0x8F8E80,
                incomingBubble: 0x33342C, border: 0x49483E, defaultAccent: 0xA6E22E)
        case .monokaiOLED:
            .init(
                canvas: 0x000000, surface: 0x141411, elevatedSurface: 0x24241E,
                primaryText: 0xF8F8F2, secondaryText: 0xC2C0B4, tertiaryText: 0x8F8E80,
                incomingBubble: 0x141411, border: 0x2E2E26, defaultAccent: 0xA6E22E)

        case .cyberpunkLight:
            .init(
                canvas: 0xF2F6FA, surface: 0xE6EEF6, elevatedSurface: 0xDAE5F0,
                primaryText: 0x0B1324, secondaryText: 0x3B4D6B, tertiaryText: 0x5B6E8C,
                incomingBubble: 0xE6EEF6, border: 0x9EC5D6, defaultAccent: 0xD1006B)
        case .cyberpunkDark:
            .init(
                canvas: 0x090418, surface: 0x140E2A, elevatedSurface: 0x1E163D,
                primaryText: 0xE6FBFF, secondaryText: 0x89C4D6, tertiaryText: 0x628FA3,
                incomingBubble: 0x140E2A, border: 0x1F5D73, defaultAccent: 0xFCEE0A)
        case .cyberpunkOLED:
            .init(
                canvas: 0x000000, surface: 0x0B0718, elevatedSurface: 0x160F2E,
                primaryText: 0xE6FBFF, secondaryText: 0x89C4D6, tertiaryText: 0x628FA3,
                incomingBubble: 0x0B0718, border: 0x1F6E88, defaultAccent: 0xFCEE0A)
        }
    }

    func resolvedAccentHex(accentRGB: UInt32? = nil) -> UInt32 {
        let p = palette
        let base = accentRGB ?? p.defaultAccent
        return NewDesignThemeCatalog.ensureMinimumContrast(
            base, against: [p.canvas, p.surface], minRatio: 3.0, isDark: isDark)
    }

    func outgoingTextHex(accentRGB: UInt32? = nil) -> UInt32 {
        let rawAccent = accentRGB ?? palette.defaultAccent
        let darkInk: UInt32 = 0x17140A
        return NewDesignThemeCatalog.wcagContrastRatio(darkInk, rawAccent) >= 6.5 ? darkInk : 0xFFFFFF
    }

    func outgoingBubbleHex(accentRGB: UInt32? = nil) -> UInt32 {
        let rawAccent = accentRGB ?? palette.defaultAccent
        if outgoingTextHex(accentRGB: accentRGB) != 0xFFFFFF {
            return rawAccent
        }
        let accent = resolvedAccentHex(accentRGB: accentRGB)
        if NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, accent) >= 4.5 {
            return accent
        }
        return NewDesignThemeCatalog.ensureMinimumContrast(accent, against: [0xFFFFFF], minRatio: 4.5, isDark: false)
    }

    /// Clamps every group author color to WCAG AA against both the base incoming bubble and harmonized wallpaper bubbles.
    func groupAuthorColors(additionalBackgrounds: [UInt32] = []) -> [Color] {
        let p = palette
        let defaults: [UInt32] = isDark ? [p.incomingBubble, p.surface] : [p.incomingBubble, 0xFFFFFF]
        let backgrounds = defaults + additionalBackgrounds
        return family.rawGroupAuthorPalette.map { hex in
            Color(
                hex: NewDesignThemeCatalog.ensureMinimumContrast(
                    hex, against: backgrounds, minRatio: 4.5, isDark: isDark))
        }
    }

    func theme(
        accentRGB: UInt32? = nil,
        wallpaper: DiguesTheme.WallpaperPalette? = nil
    ) -> DiguesTheme {
        let p = palette
        let accentHex = resolvedAccentHex(accentRGB: accentRGB)
        let outgoingHex = outgoingBubbleHex(accentRGB: accentRGB)
        let outgoingText = outgoingTextHex(accentRGB: accentRGB)
        let selectedRowHex = NewDesignThemeCatalog.mixRGB(p.surface, with: accentHex, amount: isDark ? 0.22 : 0.16)
        let outgoingHighlightedHex = NewDesignThemeCatalog.mixRGB(outgoingHex, with: outgoingText, amount: 0.14)

        let accentColor = Color(hex: accentHex)
        let outgoingTextColor = Color(hex: outgoingText)
        let outgoingSecondaryColor = outgoingTextColor.opacity(0.72)
        let accentOnText: Color =
            NewDesignThemeCatalog.wcagContrastRatio(0xFFFFFF, accentHex)
                >= NewDesignThemeCatalog.wcagContrastRatio(0x000000, accentHex)
            ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)
        let destructiveHex: UInt32 = isDark ? 0xF36868 : 0xCC2E2E
        let destructiveColor = Color(hex: destructiveHex)

        let resolvedWallpaper =
            wallpaper ?? NewDesignWallpaperCatalog.palette(forId: family.defaultWallpaperId, flavour: self, accentRGB: accentRGB)
        let harmonized = NewDesignWallpaperCatalog.harmonizedIncomingBubble(for: resolvedWallpaper, flavour: self)
        let incomingFill = harmonized?.fill ?? Color(hex: p.incomingBubble)
        let incomingHighlightedFill = harmonized?.highlightedFill ?? Color(hex: p.elevatedSurface)
        let incomingStroke = harmonized?.stroke ?? (isOLED ? Color(hex: p.border) : nil)
        let extraAuthorBg = harmonized.map { [$0.fill.rgbHex] } ?? []

        return DiguesTheme(
            preset: isDark ? .nightBlue : .day,
            isDark: isDark,
            accent: accentColor,
            chrome: DiguesTheme.Chrome(
                navBarBackground: Color(hex: p.canvas, alpha: 0.92),
                navBarPrimaryText: Color(hex: p.primaryText),
                navBarSecondaryText: Color(hex: p.secondaryText),
                navBarDisabledText: Color(hex: p.tertiaryText),
                navBarSeparator: Color(hex: p.border),
                tabBarBackground: Color(hex: p.canvas, alpha: 0.92),
                tabBarSeparator: Color(hex: p.border),
                tabBarIconUnselected: Color(hex: p.secondaryText),
                tabBarIconSelected: accentColor,
                tabBarLabelUnselected: Color(hex: p.secondaryText),
                tabBarLabelSelected: accentColor,
                tabBadgeBackground: accentColor,
                tabBadgeText: accentOnText,
                searchInputFill: Color(hex: p.surface),
                searchPlaceholder: Color(hex: p.secondaryText),
                glassPanelTint: Color(hex: p.surface, alpha: isDark ? 0.35 : 0.25),
                glassClearTint: isDark ? Color(hex: p.canvas, alpha: 0.28) : nil
            ),
            list: DiguesTheme.ListColors(
                plainBackground: Color(hex: p.canvas),
                blocksBackground: Color(hex: isDark ? p.canvas : p.surface),
                blockCardBackground: Color(hex: isDark ? p.surface : p.canvas),
                modalCardBackground: Color(hex: p.elevatedSurface),
                highlightedBackground: Color(hex: p.elevatedSurface),
                separator: Color(hex: p.border),
                primaryText: Color(hex: p.primaryText),
                secondaryText: Color(hex: p.secondaryText),
                sectionHeaderText: Color(hex: p.secondaryText),
                disclosureChevron: Color(hex: p.tertiaryText),
                destructive: destructiveColor,
                switchOn: accentColor,
                switchOff: Color(hex: p.border)
            ),
            chatList: DiguesTheme.ChatListColors(
                background: Color(hex: p.canvas),
                pinnedBackground: Color(hex: p.surface),
                selectedBackground: Color(hex: selectedRowHex),
                highlightedBackground: Color(hex: p.surface),
                pinnedHighlightedBackground: Color(hex: p.elevatedSurface),
                titleText: Color(hex: p.primaryText),
                authorPrefixText: Color(hex: p.primaryText),
                previewText: Color(hex: p.secondaryText),
                timestampText: Color(hex: p.secondaryText),
                checkmark: accentColor,
                secretGreen: Color(hex: isDark ? 0x4CC91F : 0x00A629),
                verifiedSystemBlue: accentColor,
                mutedIcon: Color(hex: p.tertiaryText),
                pinnedIcon: Color(hex: p.tertiaryText),
                draftText: destructiveColor,
                reactionHeart: Color(hex: isDark ? 0xFF5A79 : 0xD9264B),
                onlineDot: Color(hex: isDark ? 0x4CC91F : 0x2EA043),
                unreadBadgeActiveBackground: accentColor,
                unreadBadgeMutedBackground: Color(hex: p.tertiaryText),
                unreadBadgeText: accentOnText,
                swipeUnread: accentColor,
                swipePin: Color(hex: isDark ? 0x2EA043 : 0x1A7F37),
                swipeMute: Color(hex: isDark ? 0xD29922 : 0xBF8700),
                swipeDelete: destructiveColor,
                swipeArchive: Color(hex: p.tertiaryText)
            ),
            bubbles: DiguesTheme.BubbleColors(
                incomingFill: incomingFill,
                incomingStroke: incomingStroke,
                incomingHighlightedFill: incomingHighlightedFill,
                incomingText: Color(hex: p.primaryText),
                incomingSecondaryText: Color(hex: p.secondaryText),
                incomingAccentText: accentColor,
                outgoingFillColors: [Color(hex: outgoingHex)],
                outgoingStroke: nil,
                outgoingHighlightedFill: Color(hex: outgoingHighlightedHex),
                outgoingText: outgoingTextColor,
                outgoingSecondaryText: outgoingSecondaryColor,
                outgoingAccentText: outgoingTextColor,
                outgoingCheckmark: outgoingTextColor.opacity(0.88),
                outgoingAccentControl: outgoingTextColor,
                failedIndicator: destructiveColor,
                unencryptedWarning: Color(hex: isDark ? 0xE5A037 : 0xB86E00),
                mediaOverlayPillBackground: Color(hex: 0x000000, alpha: 0.45),
                mediaOverlayPillText: Color(hex: 0xFFFFFF),
                datePillBackground: Color(hex: p.surface, alpha: 0.92),
                servicePillBackground: Color(hex: p.surface, alpha: 0.92),
                pillText: Color(hex: p.secondaryText),
                unreadBannerBackground: Color(hex: p.surface),
                unreadBannerStroke: Color(hex: p.border),
                unreadBannerText: Color(hex: p.secondaryText),
                groupAuthorPalette: groupAuthorColors(additionalBackgrounds: extraAuthorBg),
                incomingReaction: .init(
                    inactiveBackground: accentColor.opacity(0.12),
                    inactiveForeground: accentColor,
                    activeBackground: accentColor,
                    activeForeground: accentOnText
                ),
                outgoingReaction: .init(
                    inactiveBackground: outgoingTextColor.opacity(0.18),
                    inactiveForeground: outgoingTextColor,
                    activeBackground: outgoingTextColor,
                    activeForeground: Color(hex: outgoingHex)
                ),
                incomingFileTitle: accentColor,
                incomingFileDescription: Color(hex: p.secondaryText),
                outgoingFileTitle: outgoingTextColor,
                outgoingFileDescription: outgoingSecondaryColor
            ),
            composer: DiguesTheme.ComposerColors(
                inputFill: Color(hex: p.surface),
                inputStroke: Color(hex: p.border),
                placeholderText: Color(hex: p.secondaryText),
                inputText: Color(hex: p.primaryText),
                buttonTint: Color(hex: p.secondaryText),
                sendButtonBackground: accentColor,
                sendButtonIcon: accentOnText,
                recordingDot: destructiveColor
            ),
            contextMenu: DiguesTheme.ContextMenuColors(
                dimBackdrop: Color(hex: 0x000000, alpha: isDark ? 0.55 : 0.20),
                cardBackground: Color(hex: p.elevatedSurface, alpha: 0.94),
                separator: Color(hex: p.border),
                groupDivider: Color(hex: p.border),
                itemText: Color(hex: p.primaryText),
                destructiveText: destructiveColor
            ),
            wallpaper: resolvedWallpaper
        )
    }
}

enum NewDesignThemeCatalog {
    nonisolated static func relativeLuminance(_ rgb: UInt32) -> Double {
        func linear(_ byte: UInt32) -> Double {
            let c = Double(byte & 0xFF) / 255.0
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
    }

    nonisolated static func wcagContrastRatio(_ a: UInt32, _ b: UInt32) -> Double {
        let lumA = relativeLuminance(a)
        let lumB = relativeLuminance(b)
        return (max(lumA, lumB) + 0.05) / (min(lumA, lumB) + 0.05)
    }

    nonisolated static func mixRGB(_ base: UInt32, with overlay: UInt32, amount: Double) -> UInt32 {
        let t = min(max(amount, 0), 1)
        func channel(_ shift: UInt32) -> UInt32 {
            let b = Double((base >> shift) & 0xFF)
            let o = Double((overlay >> shift) & 0xFF)
            return UInt32(min(max((b * (1.0 - t) + o * t).rounded(), 0), 255))
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }

    nonisolated static func ensureMinimumContrast(
        _ rgb: UInt32, against backgrounds: [UInt32], minRatio: Double, isDark: Bool
    ) -> UInt32 {
        if backgrounds.allSatisfy({ wcagContrastRatio(rgb, $0) >= minRatio }) {
            return rgb
        }
        let target: UInt32 = isDark ? 0xFFFFFF : 0x000000
        for step in 1...20 {
            let candidate = mixRGB(rgb, with: target, amount: Double(step) * 0.05)
            if backgrounds.allSatisfy({ wcagContrastRatio(candidate, $0) >= minRatio }) {
                return candidate
            }
        }
        return target
    }
}
