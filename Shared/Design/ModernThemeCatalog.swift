import Foundation
import SwiftUI

enum ModernFontFamily: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case inter
    case system
    case rounded
    case monospaced

    var id: String { rawValue }
}

enum ModernThemeFamily: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case digues
    case catppuccin
    case tokyoNight
    case monokai
    case gruvbox
    case everforest
    case solarized
    case terminal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .digues: "Digues"
        case .catppuccin: "Catppuccin"
        case .tokyoNight: "Tokyo Night"
        case .monokai: "Monokai"
        case .gruvbox: "Gruvbox"
        case .everforest: "Everforest"
        case .solarized: "Solarized"
        case .terminal: "Terminal"
        }
    }

    var flavours: [ModernThemeFlavour] {
        switch self {
        case .digues: [.diguesLight, .diguesDark, .diguesOLED]
        case .catppuccin: [.catppuccinLatte, .catppuccinFrappe, .catppuccinMacchiato, .catppuccinMocha, .catppuccinOLED]
        case .tokyoNight: [.tokyoDay, .tokyoMoon, .tokyoStorm, .tokyoNight, .tokyoOLED]
        case .monokai: [.monokaiClassic, .monokaiOLED]
        case .gruvbox: [.gruvboxLight, .gruvboxDarkSoft, .gruvboxDarkMedium, .gruvboxDarkHard, .gruvboxOLED]
        case .everforest: [.everforestLight, .everforestDark]
        case .solarized: [.solarizedLight, .solarizedDark]
        case .terminal: [.terminalPaper, .terminalPhosphor, .terminalAmber]
        }
    }

    var defaultLightFlavour: ModernThemeFlavour {
        switch self {
        case .digues: .diguesLight
        case .catppuccin: .catppuccinLatte
        case .tokyoNight: .tokyoDay
        case .monokai: .monokaiClassic
        case .gruvbox: .gruvboxLight
        case .everforest: .everforestLight
        case .solarized: .solarizedLight
        case .terminal: .terminalPaper
        }
    }

    var defaultDarkFlavour: ModernThemeFlavour {
        switch self {
        case .digues: .diguesDark
        case .catppuccin: .catppuccinMocha
        case .tokyoNight: .tokyoNight
        case .monokai: .monokaiClassic
        case .gruvbox: .gruvboxDarkMedium
        case .everforest: .everforestDark
        case .solarized: .solarizedDark
        case .terminal: .terminalPhosphor
        }
    }

    var supportsLightMode: Bool {
        self != .monokai
    }

    var defaultFont: ModernFontFamily {
        self == .terminal ? .monospaced : .inter
    }

    var accents: [UInt32] {
        switch self {
        case .digues:
            [0xA9309A, 0x2563EB, 0x0D9488, 0x16A34A, 0xD97706, 0xE11D48, 0x6366F1]
        case .catppuccin:
            [0x8839EF, 0x1E66F5, 0x7287FD, 0x179299, 0xFE640B, 0xEA76CB, 0xD20F39]
        case .tokyoNight:
            [0x7AA2F7, 0x2AC3DE, 0xBB9AF7, 0x9ECE6A, 0xFF9E64, 0xF7768E]
        case .monokai:
            [0xA6E22E, 0xF92672, 0x66D9EF, 0xFD971F, 0xE6DB74, 0xAE81FF]
        case .gruvbox:
            [0xFE8019, 0xFABD2F, 0xB8BB26, 0x8EC07C, 0x83A598, 0xD3869B, 0xFB4934]
        case .everforest:
            [0xA7C080, 0x83C092, 0x7FBBB3, 0xDBBC7F, 0xE69875, 0xE67E80, 0xD699B6]
        case .solarized:
            [0x268BD2, 0x2AA198, 0x859900, 0xB58900, 0xCB4B16, 0xD33682, 0x6C71C4]
        case .terminal:
            [0x33FF66, 0xFFB000, 0x22D3EE, 0x93C5FD, 0xFB7185, 0x166534]
        }
    }

    var groupAuthorPalette: [UInt32] {
        switch self {
        case .digues:
            [0xE05A4F, 0xD97706, 0x16A34A, 0x0D9488, 0x2563EB, 0x9333EA]
        case .catppuccin:
            [0xE78284, 0xEF9F76, 0xA6D189, 0x81C8BE, 0x8CAAEE, 0xCA9EE6]
        case .tokyoNight:
            [0xF7768E, 0xFF9E64, 0x9ECE6A, 0x2AC3DE, 0x7AA2F7, 0xBB9AF7]
        case .monokai:
            [0xF92672, 0xFD971F, 0xE6DB74, 0xA6E22E, 0x66D9EF, 0xAE81FF]
        case .gruvbox:
            [0xFB4934, 0xFE8019, 0xB8BB26, 0x8EC07C, 0x83A598, 0xD3869B]
        case .everforest:
            [0xE67E80, 0xE69875, 0xA7C080, 0x83C092, 0x7FBBB3, 0xD699B6]
        case .solarized:
            [0xDC322F, 0xCB4B16, 0x859900, 0x2AA198, 0x268BD2, 0xD33682]
        case .terminal:
            [0x33FF66, 0xFFB000, 0x22D3EE, 0x93C5FD, 0xFB7185, 0xC084FC]
        }
    }
}

struct ModernFlavourPalette: Equatable, Hashable, Sendable {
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

enum ModernThemeFlavour: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case diguesLight
    case diguesDark
    case diguesOLED

    case catppuccinLatte
    case catppuccinFrappe
    case catppuccinMacchiato
    case catppuccinMocha
    case catppuccinOLED

    case tokyoDay
    case tokyoMoon
    case tokyoStorm
    case tokyoNight
    case tokyoOLED

    case monokaiClassic
    case monokaiOLED

    case gruvboxLight
    case gruvboxDarkSoft
    case gruvboxDarkMedium
    case gruvboxDarkHard
    case gruvboxOLED

    case everforestLight
    case everforestDark

    case solarizedLight
    case solarizedDark

    case terminalPaper
    case terminalPhosphor
    case terminalAmber

    var id: String { rawValue }

    var family: ModernThemeFamily {
        switch self {
        case .diguesLight, .diguesDark, .diguesOLED: .digues
        case .catppuccinLatte, .catppuccinFrappe, .catppuccinMacchiato, .catppuccinMocha, .catppuccinOLED: .catppuccin
        case .tokyoDay, .tokyoMoon, .tokyoStorm, .tokyoNight, .tokyoOLED: .tokyoNight
        case .monokaiClassic, .monokaiOLED: .monokai
        case .gruvboxLight, .gruvboxDarkSoft, .gruvboxDarkMedium, .gruvboxDarkHard, .gruvboxOLED: .gruvbox
        case .everforestLight, .everforestDark: .everforest
        case .solarizedLight, .solarizedDark: .solarized
        case .terminalPaper, .terminalPhosphor, .terminalAmber: .terminal
        }
    }

    var name: String {
        switch self {
        case .diguesLight: "Light"
        case .diguesDark: "Dark"
        case .diguesOLED: "OLED"
        case .catppuccinLatte: "Latte"
        case .catppuccinFrappe: "Frappé"
        case .catppuccinMacchiato: "Macchiato"
        case .catppuccinMocha: "Mocha"
        case .catppuccinOLED: "OLED"
        case .tokyoDay: "Day"
        case .tokyoMoon: "Moon"
        case .tokyoStorm: "Storm"
        case .tokyoNight: "Night"
        case .tokyoOLED: "OLED"
        case .monokaiClassic: "Classic"
        case .monokaiOLED: "OLED"
        case .gruvboxLight: "Light"
        case .gruvboxDarkSoft: "Dark Soft"
        case .gruvboxDarkMedium: "Dark Medium"
        case .gruvboxDarkHard: "Dark Hard"
        case .gruvboxOLED: "OLED"
        case .everforestLight: "Light"
        case .everforestDark: "Dark"
        case .solarizedLight: "Light"
        case .solarizedDark: "Dark"
        case .terminalPaper: "Paper"
        case .terminalPhosphor: "Phosphor"
        case .terminalAmber: "Amber"
        }
    }

    var isDark: Bool {
        switch self {
        case .diguesLight, .catppuccinLatte, .tokyoDay, .gruvboxLight, .everforestLight, .solarizedLight, .terminalPaper:
            false
        default:
            true
        }
    }

    var isOLED: Bool {
        switch self {
        case .diguesOLED, .catppuccinOLED, .tokyoOLED, .monokaiOLED, .gruvboxOLED:
            true
        default:
            false
        }
    }

    var isMonospacedBordered: Bool {
        family == .terminal
    }

    var palette: ModernFlavourPalette {
        switch self {
        case .diguesLight:
            ModernFlavourPalette(
                canvas: 0xFFFFFF, surface: 0xF2F2F7, elevatedSurface: 0xE5E5EA,
                primaryText: 0x111111, secondaryText: 0x595960, tertiaryText: 0x76767D,
                incomingBubble: 0xF2F2F7, border: 0xDCDCE2, defaultAccent: 0xA9309A)
        case .diguesDark:
            ModernFlavourPalette(
                canvas: 0x141414, surface: 0x1E1E1E, elevatedSurface: 0x282828,
                primaryText: 0xF5F5F5, secondaryText: 0xA3A3A8, tertiaryText: 0x7A7A80,
                incomingBubble: 0x1E1E1E, border: 0x2E2E30, defaultAccent: 0xD860C4)
        case .diguesOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x121212, elevatedSurface: 0x1E1E1E,
                primaryText: 0xF5F5F5, secondaryText: 0xA1A1A6, tertiaryText: 0x76767B,
                incomingBubble: 0x121212, border: 0x262628, defaultAccent: 0xD860C4)

        case .catppuccinLatte:
            ModernFlavourPalette(
                canvas: 0xEFF1F5, surface: 0xE6E9EF, elevatedSurface: 0xDCE0E8,
                primaryText: 0x4C4F69, secondaryText: 0x5C5F77, tertiaryText: 0x6C6F85,
                incomingBubble: 0xE6E9EF, border: 0xCCD0DA, defaultAccent: 0x8839EF)
        case .catppuccinFrappe:
            ModernFlavourPalette(
                canvas: 0x303446, surface: 0x383C4F, elevatedSurface: 0x484D63,
                primaryText: 0xC6D0F5, secondaryText: 0xB5BFE2, tertiaryText: 0xA5ADCE,
                incomingBubble: 0x383C4F, border: 0x51576D, defaultAccent: 0xCA9EE6)
        case .catppuccinMacchiato:
            ModernFlavourPalette(
                canvas: 0x24273A, surface: 0x363A4F, elevatedSurface: 0x494D64,
                primaryText: 0xCAD3F5, secondaryText: 0xB8C0E0, tertiaryText: 0xA5ADCB,
                incomingBubble: 0x363A4F, border: 0x494D64, defaultAccent: 0xC6A0F6)
        case .catppuccinMocha:
            ModernFlavourPalette(
                canvas: 0x1E1E2E, surface: 0x313244, elevatedSurface: 0x45475A,
                primaryText: 0xCDD6F4, secondaryText: 0xBAC2DE, tertiaryText: 0xA6ADC8,
                incomingBubble: 0x313244, border: 0x45475A, defaultAccent: 0xCBA6F7)
        case .catppuccinOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x11111B, elevatedSurface: 0x1E1E2E,
                primaryText: 0xCDD6F4, secondaryText: 0xBAC2DE, tertiaryText: 0xA6ADC8,
                incomingBubble: 0x11111B, border: 0x313244, defaultAccent: 0xCBA6F7)

        case .tokyoDay:
            ModernFlavourPalette(
                canvas: 0xE1E2E7, surface: 0xD5D6DB, elevatedSurface: 0xC8C9D0,
                primaryText: 0x343B58, secondaryText: 0x4A5270, tertiaryText: 0x616B8A,
                incomingBubble: 0xD5D6DB, border: 0xBFC1CC, defaultAccent: 0x2E7DE9)
        case .tokyoMoon:
            ModernFlavourPalette(
                canvas: 0x222436, surface: 0x2F334D, elevatedSurface: 0x3B4261,
                primaryText: 0xC8D3F5, secondaryText: 0xA4B0D8, tertiaryText: 0x828BB8,
                incomingBubble: 0x2F334D, border: 0x3B4261, defaultAccent: 0x82AAFF)
        case .tokyoStorm:
            ModernFlavourPalette(
                canvas: 0x24283B, surface: 0x2F354D, elevatedSurface: 0x3B4261,
                primaryText: 0xC0CAF5, secondaryText: 0xA4B0D8, tertiaryText: 0x7E89B0,
                incomingBubble: 0x2F354D, border: 0x3B4261, defaultAccent: 0x7AA2F7)
        case .tokyoNight:
            ModernFlavourPalette(
                canvas: 0x1A1B26, surface: 0x24283B, elevatedSurface: 0x343B58,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x24283B, border: 0x343B58, defaultAccent: 0x7AA2F7)
        case .tokyoOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x13141C, elevatedSurface: 0x1F2335,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x13141C, border: 0x292E42, defaultAccent: 0x7AA2F7)

        case .monokaiClassic:
            ModernFlavourPalette(
                canvas: 0x272822, surface: 0x32332B, elevatedSurface: 0x3E3D32,
                primaryText: 0xF8F8F2, secondaryText: 0xB8B5A1, tertiaryText: 0x8E8A78,
                incomingBubble: 0x32332B, border: 0x49483E, defaultAccent: 0xA6E22E)
        case .monokaiOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x161613, elevatedSurface: 0x272822,
                primaryText: 0xF8F8F2, secondaryText: 0xB8B5A1, tertiaryText: 0x8E8A78,
                incomingBubble: 0x161613, border: 0x3E3D32, defaultAccent: 0xA6E22E)

        case .gruvboxLight:
            ModernFlavourPalette(
                canvas: 0xFBF1C7, surface: 0xEBDBB2, elevatedSurface: 0xD5C4A1,
                primaryText: 0x282828, secondaryText: 0x504945, tertiaryText: 0x665C54,
                incomingBubble: 0xEBDBB2, border: 0xD5C4A1, defaultAccent: 0xAF3A03)
        case .gruvboxDarkSoft:
            ModernFlavourPalette(
                canvas: 0x32302F, surface: 0x3C3836, elevatedSurface: 0x504945,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x3C3836, border: 0x504945, defaultAccent: 0xFE8019)
        case .gruvboxDarkMedium:
            ModernFlavourPalette(
                canvas: 0x282828, surface: 0x3C3836, elevatedSurface: 0x504945,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x3C3836, border: 0x504945, defaultAccent: 0xFE8019)
        case .gruvboxDarkHard:
            ModernFlavourPalette(
                canvas: 0x1D2021, surface: 0x282828, elevatedSurface: 0x3C3836,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x282828, border: 0x3C3836, defaultAccent: 0xFE8019)
        case .gruvboxOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x161616, elevatedSurface: 0x282828,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x161616, border: 0x3C3836, defaultAccent: 0xFE8019)

        case .everforestLight:
            ModernFlavourPalette(
                canvas: 0xFDF6E3, surface: 0xF4F0D9, elevatedSurface: 0xE6E2CC,
                primaryText: 0x3C474D, secondaryText: 0x54626A, tertiaryText: 0x7A8478,
                incomingBubble: 0xF4F0D9, border: 0xDDD8BE, defaultAccent: 0x4F7A28)
        case .everforestDark:
            ModernFlavourPalette(
                canvas: 0x272E33, surface: 0x323B40, elevatedSurface: 0x3D484D,
                primaryText: 0xDFD5BC, secondaryText: 0xB6BFA9, tertiaryText: 0x859289,
                incomingBubble: 0x323B40, border: 0x475258, defaultAccent: 0xA7C080)

        case .solarizedLight:
            ModernFlavourPalette(
                canvas: 0xFDF6E3, surface: 0xEEE8D5, elevatedSurface: 0xE2DCC8,
                primaryText: 0x073642, secondaryText: 0x485E64, tertiaryText: 0x657B83,
                incomingBubble: 0xEEE8D5, border: 0xD8D1BC, defaultAccent: 0x268BD2)
        case .solarizedDark:
            ModernFlavourPalette(
                canvas: 0x002B36, surface: 0x073642, elevatedSurface: 0x0F4654,
                primaryText: 0xEEE8D5, secondaryText: 0xA8B8B8, tertiaryText: 0x839496,
                incomingBubble: 0x073642, border: 0x144B59, defaultAccent: 0x268BD2)

        case .terminalPaper:
            ModernFlavourPalette(
                canvas: 0xF7F6F2, surface: 0xECEAE3, elevatedSurface: 0xE0DDD4,
                primaryText: 0x141413, secondaryText: 0x4D4C48, tertiaryText: 0x6E6C66,
                incomingBubble: 0xECEAE3, border: 0xC9C6BC, defaultAccent: 0x166534)
        case .terminalPhosphor:
            ModernFlavourPalette(
                canvas: 0x0A0F0A, surface: 0x101810, elevatedSurface: 0x172317,
                primaryText: 0x33FF66, secondaryText: 0x26B84D, tertiaryText: 0x1B8A3A,
                incomingBubble: 0x101810, border: 0x1E3A24, defaultAccent: 0x33FF66)
        case .terminalAmber:
            ModernFlavourPalette(
                canvas: 0x100C06, surface: 0x1A140B, elevatedSurface: 0x251C10,
                primaryText: 0xFFB000, secondaryText: 0xCC8E14, tertiaryText: 0x996B14,
                incomingBubble: 0x1A140B, border: 0x3D2D16, defaultAccent: 0xFFB000)
        }
    }

    func resolvedAccentHex(accentRGB: UInt32? = nil) -> UInt32 {
        let base = accentRGB ?? palette.defaultAccent
        return ModernThemeCatalog.ensureMinimumContrast(
            base, against: [palette.canvas, palette.surface], minRatio: 3.0, isDark: isDark)
    }

    func outgoingTextHex(accentRGB: UInt32? = nil) -> UInt32 {
        0xFFFFFF
    }

    func outgoingBubbleHex(accentRGB: UInt32? = nil) -> UInt32 {
        let accent = resolvedAccentHex(accentRGB: accentRGB)
        if ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accent) >= 4.5 {
            return accent
        }
        return ModernThemeCatalog.ensureMinimumContrast(
            accent, against: [0xFFFFFF], minRatio: 4.5, isDark: false)
    }

    func theme(accentRGB: UInt32? = nil) -> DiguesTheme {
        let p = palette
        let accentHex = resolvedAccentHex(accentRGB: accentRGB)
        let outgoingHex = outgoingBubbleHex(accentRGB: accentRGB)
        let outgoingTextHex = outgoingTextHex(accentRGB: accentRGB)
        let outgoingHighlightedHex = ModernThemeCatalog.mixRGB(
            outgoingHex, with: outgoingTextHex, amount: 0.14)
        let outgoingBorderHex = ModernThemeCatalog.mixRGB(
            p.border, with: accentHex, amount: 0.45)
        let selectedRowHex = ModernThemeCatalog.mixRGB(
            p.surface, with: accentHex, amount: isDark ? 0.22 : 0.16)

        let accentColor = Color(hex: accentHex)
        let outgoingTextColor = Color(hex: outgoingTextHex)
        let outgoingSecondaryColor = Color(hex: outgoingTextHex, alpha: 0.78)
        let accentOnText: Color =
            ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accentHex)
                >= ModernThemeCatalog.wcagContrastRatio(0x000000, accentHex)
            ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)

        let destructiveHex: UInt32 = isDark ? 0xF36868 : 0xCC2E2E
        let destructiveColor = Color(hex: destructiveHex)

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
                blocksBackground: Color(hex: p.canvas),
                blockCardBackground: Color(hex: p.surface),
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
                incomingFill: Color(hex: p.incomingBubble),
                incomingStroke: (isMonospacedBordered || isOLED) ? Color(hex: p.border) : nil,
                incomingHighlightedFill: Color(hex: p.elevatedSurface),
                incomingText: Color(hex: p.primaryText),
                incomingSecondaryText: Color(hex: p.secondaryText),
                incomingAccentText: accentColor,
                outgoingFillColors: [Color(hex: outgoingHex)],
                outgoingStroke: isMonospacedBordered ? Color(hex: outgoingBorderHex) : nil,
                outgoingHighlightedFill: Color(hex: outgoingHighlightedHex),
                outgoingText: outgoingTextColor,
                outgoingSecondaryText: outgoingSecondaryColor,
                outgoingAccentText: outgoingTextColor,
                outgoingCheckmark: outgoingTextColor,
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
                groupAuthorPalette: family.groupAuthorPalette.map { Color(hex: $0) },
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
            wallpaper: DiguesTheme.WallpaperPalette(
                kind: .solid,
                baseBackground: Color(hex: p.canvas),
                meshColors: [Color(hex: p.canvas)],
                patternIntensity: 0
            )
        )
    }
}

enum ModernThemeCatalog {
    static func theme(for appearance: ModernAppearance, isDark: Bool) -> DiguesTheme {
        let flavour = appearance.resolvedFlavour(systemIsDark: isDark)
        let accentRGB = appearance.accentIndex == nil ? nil : appearance.resolvedAccentRGB
        return flavour.theme(accentRGB: accentRGB)
    }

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
        let lighter = max(lumA, lumB)
        let darker = min(lumA, lumB)
        return (lighter + 0.05) / (darker + 0.05)
    }

    nonisolated static func mixRGB(_ base: UInt32, with overlay: UInt32, amount: Double) -> UInt32 {
        let t = min(max(amount, 0), 1)
        func channel(_ shift: UInt32) -> UInt32 {
            let b = Double((base >> shift) & 0xFF)
            let o = Double((overlay >> shift) & 0xFF)
            let mixed = (b * (1.0 - t) + o * t).rounded()
            return UInt32(min(max(mixed, 0), 255))
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }

    /// Nudge an accent toward light/dark only when its contrast against a flavour's canvas or surface is below `minRatio`.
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
