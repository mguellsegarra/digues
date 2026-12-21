import Foundation
import SwiftUI

enum ModernFontFamily: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case inter
    case system
    case rounded
    case monospaced

    var id: String { rawValue }
}

enum ModernBubbleShape: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case rounded
    case pill
    case square
    case classic

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .rounded: String(localized: "Rounded")
        case .pill: String(localized: "Pill")
        case .square: String(localized: "Square")
        case .classic: String(localized: "Classic")
        }
    }

    var mainRadius: CGFloat {
        switch self {
        case .rounded: 18
        case .pill: 22
        case .square: 6
        case .classic: 16
        }
    }

    var auxiliaryRadius: CGFloat {
        switch self {
        case .rounded: 4
        case .pill: 8
        case .square: 2
        case .classic: 6
        }
    }

    var tailWidth: CGFloat {
        self == .classic ? 6 : 0
    }
}

enum ModernBubbleFill: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case solid
    case gradient
    case outline

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .solid: String(localized: "Solid")
        case .gradient: String(localized: "Gradient")
        case .outline: String(localized: "Outline")
        }
    }
}

enum ModernIconStyle: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case colorful
    case tinted
    case monochrome

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .colorful: String(localized: "Colorful")
        case .tinted: String(localized: "Tinted")
        case .monochrome: String(localized: "Monochrome")
        }
    }
}

struct AccentOption: Hashable, Sendable {
    let rgb: UInt32
    let name: String
}

struct ModernBubbleGradientPreset: Identifiable, Hashable, Sendable {
    let id: String
    let localizedName: String
    let primaryHex: UInt32
    let secondaryHex: UInt32

    static var all: [ModernBubbleGradientPreset] {
        [
            .init(id: "slate", localizedName: String(localized: "Slate"), primaryHex: 0x2C6BED, secondaryHex: 0x0552F0),
            .init(id: "plum", localizedName: String(localized: "Plum"), primaryHex: 0x9932C8, secondaryHex: 0x6058CA),
            .init(id: "rose", localizedName: String(localized: "Rose"), primaryHex: 0xCF163E, secondaryHex: 0xAA377A),
            .init(
                id: "terracotta", localizedName: String(localized: "Terracotta"), primaryHex: 0xC73F0A,
                secondaryHex: 0xAA2244),
            .init(id: "ocean", localizedName: String(localized: "Ocean"), primaryHex: 0x077D92, secondaryHex: 0x336BA3),
            .init(id: "sage", localizedName: String(localized: "Sage"), primaryHex: 0x1D8663, secondaryHex: 0x3B7845),
            .init(
                id: "synthwave", localizedName: String(localized: "Synthwave"), primaryHex: 0xA62BC4,
                secondaryHex: 0x077D92),
            .init(id: "sand", localizedName: String(localized: "Sand"), primaryHex: 0x8F616A, secondaryHex: 0x6F6A58),
        ]
    }
}

enum ModernAccentPalette: String, CaseIterable, Identifiable, Hashable, Sendable {
    case theme
    case vivid
    case pastel
    case earth
    case neon

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .theme: String(localized: "Theme")
        case .vivid: String(localized: "Vivid")
        case .pastel: String(localized: "Pastel")
        case .earth: String(localized: "Earth")
        case .neon: String(localized: "Neon")
        }
    }

    func options(for family: ModernThemeFamily) -> [AccentOption] {
        switch self {
        case .theme:
            family.accentOptions
        case .vivid:
            [
                AccentOption(rgb: 0xFACC15, name: String(localized: "Yellow")),
                AccentOption(rgb: 0xFF5A36, name: String(localized: "Coral")),
                AccentOption(rgb: 0xEC4899, name: String(localized: "Magenta")),
                AccentOption(rgb: 0x9932C8, name: String(localized: "Violet")),
                AccentOption(rgb: 0x2563EB, name: String(localized: "Cobalt")),
                AccentOption(rgb: 0x06D6A0, name: String(localized: "Mint")),
                AccentOption(rgb: 0x84CC16, name: String(localized: "Lime")),
            ]
        case .pastel:
            [
                AccentOption(rgb: 0xC4B5FD, name: String(localized: "Lavender")),
                AccentOption(rgb: 0x7DD3FC, name: String(localized: "Sky")),
                AccentOption(rgb: 0x6EE7B7, name: String(localized: "Mint")),
                AccentOption(rgb: 0xFDBA74, name: String(localized: "Peach")),
                AccentOption(rgb: 0xFDA4AF, name: String(localized: "Rose")),
                AccentOption(rgb: 0xFDE047, name: String(localized: "Butter")),
                AccentOption(rgb: 0xD8B4FE, name: String(localized: "Lilac")),
            ]
        case .earth:
            [
                AccentOption(rgb: 0xD97757, name: String(localized: "Terracotta")),
                AccentOption(rgb: 0xD99B26, name: String(localized: "Ochre")),
                AccentOption(rgb: 0x5B6E24, name: String(localized: "Olive")),
                AccentOption(rgb: 0x1D8663, name: String(localized: "Sage")),
                AccentOption(rgb: 0xB45309, name: String(localized: "Rust")),
                AccentOption(rgb: 0xAA377A, name: String(localized: "Plum")),
                AccentOption(rgb: 0x71717F, name: String(localized: "Slate")),
            ]
        case .neon:
            [
                AccentOption(rgb: 0x33FF66, name: String(localized: "Phosphor")),
                AccentOption(rgb: 0x22D3EE, name: String(localized: "Cyan")),
                AccentOption(rgb: 0xFF2E97, name: String(localized: "Pink")),
                AccentOption(rgb: 0xFFB000, name: String(localized: "Amber")),
                AccentOption(rgb: 0xCCFF00, name: String(localized: "Lime")),
                AccentOption(rgb: 0x3B82F6, name: String(localized: "Blue")),
                AccentOption(rgb: 0xC084FC, name: String(localized: "Purple")),
            ]
        }
    }
}

enum ModernThemeFamily: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case digues
    case tokyoNight
    case catppuccin
    case gruvbox
    case monokai
    case cyberpunk
    case terminal

    var id: String { rawValue }

    private struct FamilyDefinition {
        let localizedName: String
        let lightFlavour: ModernThemeFlavour
        let darkFlavour: ModernThemeFlavour
        let oledFlavour: ModernThemeFlavour
        let accentOptions: [AccentOption]
        let groupAuthorPalette: [UInt32]
        let defaultBubbleShape: ModernBubbleShape
        let defaultBubbleFill: ModernBubbleFill
        let defaultFont: ModernFontFamily
        let defaultIconStyle: ModernIconStyle
        let defaultWallpaperId: String
        let defaultSecondaryAccent: UInt32?
    }

    private var definition: FamilyDefinition {
        switch self {
        case .digues:
            FamilyDefinition(
                localizedName: "Digues",
                lightFlavour: .diguesLight,
                darkFlavour: .diguesDark,
                oledFlavour: .diguesOLED,
                accentOptions: [
                    AccentOption(rgb: 0xA9309A, name: String(localized: "Magenta")),
                    AccentOption(rgb: 0x2563EB, name: String(localized: "Blue")),
                    AccentOption(rgb: 0x077D92, name: String(localized: "Teal")),
                    AccentOption(rgb: 0x1D8663, name: String(localized: "Green")),
                    AccentOption(rgb: 0xB45309, name: String(localized: "Amber")),
                    AccentOption(rgb: 0xE11D48, name: String(localized: "Rose")),
                    AccentOption(rgb: 0x6058CA, name: String(localized: "Indigo")),
                ],
                groupAuthorPalette: [0xE05A4F, 0xD97706, 0x16A34A, 0x0D9488, 0x2563EB, 0x9333EA],
                defaultBubbleShape: .rounded,
                defaultBubbleFill: .solid,
                defaultFont: .inter,
                defaultIconStyle: .colorful,
                defaultWallpaperId: ModernWallpaperCatalog.themeGrainId,
                defaultSecondaryAccent: nil
            )
        case .tokyoNight:
            FamilyDefinition(
                localizedName: "Tokyo Night",
                lightFlavour: .tokyoDay,
                darkFlavour: .tokyoNight,
                oledFlavour: .tokyoOLED,
                accentOptions: [
                    AccentOption(rgb: 0x7AA2F7, name: String(localized: "Blue")),
                    AccentOption(rgb: 0x2AC3DE, name: String(localized: "Cyan")),
                    AccentOption(rgb: 0xBB9AF7, name: String(localized: "Purple")),
                    AccentOption(rgb: 0x9ECE6A, name: String(localized: "Green")),
                    AccentOption(rgb: 0xFF9E64, name: String(localized: "Orange")),
                    AccentOption(rgb: 0xF7768E, name: String(localized: "Rose")),
                ],
                groupAuthorPalette: [0xF7768E, 0xFF9E64, 0x9ECE6A, 0x2AC3DE, 0x7AA2F7, 0xBB9AF7],
                defaultBubbleShape: .rounded,
                defaultBubbleFill: .gradient,
                defaultFont: .inter,
                defaultIconStyle: .tinted,
                defaultWallpaperId: ModernWallpaperCatalog.themeSmoothId,
                defaultSecondaryAccent: 0xBB9AF7
            )
        case .catppuccin:
            FamilyDefinition(
                localizedName: "Catppuccin",
                lightFlavour: .catppuccinLatte,
                darkFlavour: .catppuccinMocha,
                oledFlavour: .catppuccinOLED,
                accentOptions: [
                    AccentOption(rgb: 0x8839EF, name: String(localized: "Purple")),
                    AccentOption(rgb: 0x1E66F5, name: String(localized: "Blue")),
                    AccentOption(rgb: 0x7287FD, name: String(localized: "Indigo")),
                    AccentOption(rgb: 0x179299, name: String(localized: "Teal")),
                    AccentOption(rgb: 0xFE640B, name: String(localized: "Orange")),
                    AccentOption(rgb: 0xEA76CB, name: String(localized: "Pink")),
                    AccentOption(rgb: 0xD20F39, name: String(localized: "Red")),
                ],
                groupAuthorPalette: [0xE78284, 0xEF9F76, 0xA6D189, 0x81C8BE, 0x8CAAEE, 0xCA9EE6],
                defaultBubbleShape: .pill,
                defaultBubbleFill: .solid,
                defaultFont: .rounded,
                defaultIconStyle: .tinted,
                defaultWallpaperId: ModernWallpaperCatalog.themeSmoothId,
                defaultSecondaryAccent: nil
            )
        case .gruvbox:
            FamilyDefinition(
                localizedName: "Gruvbox",
                lightFlavour: .gruvboxLight,
                darkFlavour: .gruvboxDark,
                oledFlavour: .gruvboxOLED,
                accentOptions: [
                    AccentOption(rgb: 0xFE8019, name: String(localized: "Orange")),
                    AccentOption(rgb: 0xFABD2F, name: String(localized: "Yellow")),
                    AccentOption(rgb: 0xB8BB26, name: String(localized: "Lime")),
                    AccentOption(rgb: 0x8EC07C, name: String(localized: "Green")),
                    AccentOption(rgb: 0x83A598, name: String(localized: "Cyan")),
                    AccentOption(rgb: 0xD3869B, name: String(localized: "Purple")),
                    AccentOption(rgb: 0xFB4934, name: String(localized: "Red")),
                ],
                groupAuthorPalette: [0xFB4934, 0xFE8019, 0xB8BB26, 0x8EC07C, 0x83A598, 0xD3869B],
                defaultBubbleShape: .classic,
                defaultBubbleFill: .solid,
                defaultFont: .inter,
                defaultIconStyle: .tinted,
                defaultWallpaperId: ModernWallpaperCatalog.themeGrainId,
                defaultSecondaryAccent: nil
            )
        case .monokai:
            FamilyDefinition(
                localizedName: "Monokai",
                lightFlavour: .monokaiLight,
                darkFlavour: .monokaiDark,
                oledFlavour: .monokaiOLED,
                accentOptions: [
                    AccentOption(rgb: 0xA6E22E, name: String(localized: "Lime")),
                    AccentOption(rgb: 0xF92672, name: String(localized: "Magenta")),
                    AccentOption(rgb: 0x66D9EF, name: String(localized: "Cyan")),
                    AccentOption(rgb: 0xFD971F, name: String(localized: "Orange")),
                    AccentOption(rgb: 0xE6DB74, name: String(localized: "Yellow")),
                    AccentOption(rgb: 0xAE81FF, name: String(localized: "Purple")),
                ],
                groupAuthorPalette: [0xF92672, 0xFD971F, 0xE6DB74, 0xA6E22E, 0x66D9EF, 0xAE81FF],
                defaultBubbleShape: .rounded,
                defaultBubbleFill: .solid,
                defaultFont: .monospaced,
                defaultIconStyle: .tinted,
                defaultWallpaperId: ModernWallpaperCatalog.noneId,
                defaultSecondaryAccent: nil
            )
        case .cyberpunk:
            FamilyDefinition(
                localizedName: String(localized: "Cyberpunk"),
                lightFlavour: .cyberpunkLight,
                darkFlavour: .cyberpunkDark,
                oledFlavour: .cyberpunkOLED,
                accentOptions: [
                    AccentOption(rgb: 0xFF2A85, name: String(localized: "Pink")),
                    AccentOption(rgb: 0x00F0FF, name: String(localized: "Cyan")),
                    AccentOption(rgb: 0xFCEE0A, name: String(localized: "Yellow")),
                    AccentOption(rgb: 0xB967FF, name: String(localized: "Violet")),
                    AccentOption(rgb: 0x05FFA1, name: String(localized: "Mint")),
                    AccentOption(rgb: 0xFF6B2B, name: String(localized: "Orange")),
                ],
                groupAuthorPalette: [0xF0287F, 0xE0531A, 0xA88A00, 0x00976A, 0x0091B5, 0xA45CFF],
                defaultBubbleShape: .square,
                defaultBubbleFill: .outline,
                defaultFont: .monospaced,
                defaultIconStyle: .tinted,
                defaultWallpaperId: ModernWallpaperCatalog.themeGrainId,
                defaultSecondaryAccent: 0x00F0FF
            )
        case .terminal:
            FamilyDefinition(
                localizedName: String(localized: "Terminal"),
                lightFlavour: .terminalPaper,
                darkFlavour: .terminalPhosphor,
                oledFlavour: .terminalAmber,
                accentOptions: [
                    AccentOption(rgb: 0x33FF66, name: String(localized: "Phosphor")),
                    AccentOption(rgb: 0xFFB000, name: String(localized: "Amber")),
                    AccentOption(rgb: 0x22D3EE, name: String(localized: "Cyan")),
                    AccentOption(rgb: 0x93C5FD, name: String(localized: "Blue")),
                    AccentOption(rgb: 0xFB7185, name: String(localized: "Rose")),
                    AccentOption(rgb: 0x166534, name: String(localized: "Green")),
                ],
                groupAuthorPalette: [0x33FF66, 0xFFB000, 0x22D3EE, 0x93C5FD, 0xFB7185, 0xC084FC],
                defaultBubbleShape: .square,
                defaultBubbleFill: .outline,
                defaultFont: .monospaced,
                defaultIconStyle: .monochrome,
                defaultWallpaperId: ModernWallpaperCatalog.noneId,
                defaultSecondaryAccent: nil
            )
        }
    }

    var localizedName: String { definition.localizedName }
    var displayName: String { localizedName }
    var lightFlavour: ModernThemeFlavour { definition.lightFlavour }
    var darkFlavour: ModernThemeFlavour { definition.darkFlavour }
    var oledFlavour: ModernThemeFlavour { definition.oledFlavour }
    var flavours: [ModernThemeFlavour] { [lightFlavour, darkFlavour, oledFlavour] }
    var defaultLightFlavour: ModernThemeFlavour { lightFlavour }
    var defaultDarkFlavour: ModernThemeFlavour { darkFlavour }
    var defaultBubbleShape: ModernBubbleShape { definition.defaultBubbleShape }
    var defaultBubbleFill: ModernBubbleFill { definition.defaultBubbleFill }
    var defaultFont: ModernFontFamily { definition.defaultFont }
    var defaultIconStyle: ModernIconStyle { definition.defaultIconStyle }
    var defaultWallpaperId: String { definition.defaultWallpaperId }
    var defaultSecondaryAccent: UInt32? { definition.defaultSecondaryAccent }
    var accentOptions: [AccentOption] { definition.accentOptions }
    var accents: [UInt32] { accentOptions.map(\.rgb) }
    var groupAuthorPalette: [UInt32] { definition.groupAuthorPalette }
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
    let defaultSecondaryAccent: UInt32?
    let bordered: Bool

    init(
        canvas: UInt32,
        surface: UInt32,
        elevatedSurface: UInt32,
        primaryText: UInt32,
        secondaryText: UInt32,
        tertiaryText: UInt32,
        incomingBubble: UInt32,
        border: UInt32,
        defaultAccent: UInt32,
        defaultSecondaryAccent: UInt32? = nil,
        bordered: Bool = false
    ) {
        self.canvas = canvas
        self.surface = surface
        self.elevatedSurface = elevatedSurface
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.tertiaryText = tertiaryText
        self.incomingBubble = incomingBubble
        self.border = border
        self.defaultAccent = defaultAccent
        self.defaultSecondaryAccent = defaultSecondaryAccent
        self.bordered = bordered
    }
}

enum ModernThemeFlavour: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case diguesLight, diguesDark, diguesOLED
    case tokyoDay, tokyoNight, tokyoOLED
    case catppuccinLatte, catppuccinMocha, catppuccinOLED
    case gruvboxLight, gruvboxDark, gruvboxOLED
    case monokaiLight, monokaiDark, monokaiOLED
    case cyberpunkLight, cyberpunkDark, cyberpunkOLED
    case terminalPaper, terminalPhosphor, terminalAmber

    var id: String { rawValue }

    var family: ModernThemeFamily {
        switch self {
        case .diguesLight, .diguesDark, .diguesOLED: .digues
        case .tokyoDay, .tokyoNight, .tokyoOLED: .tokyoNight
        case .catppuccinLatte, .catppuccinMocha, .catppuccinOLED: .catppuccin
        case .gruvboxLight, .gruvboxDark, .gruvboxOLED: .gruvbox
        case .monokaiLight, .monokaiDark, .monokaiOLED: .monokai
        case .cyberpunkLight, .cyberpunkDark, .cyberpunkOLED: .cyberpunk
        case .terminalPaper, .terminalPhosphor, .terminalAmber: .terminal
        }
    }

    var name: String {
        switch self {
        case .diguesLight, .gruvboxLight, .monokaiLight, .cyberpunkLight:
            String(localized: "Light")
        case .diguesDark, .gruvboxDark, .monokaiDark, .cyberpunkDark:
            String(localized: "Dark")
        case .diguesOLED, .catppuccinOLED, .gruvboxOLED, .tokyoOLED,
            .monokaiOLED, .cyberpunkOLED:
            String(localized: "OLED")
        case .catppuccinLatte:
            "Latte"
        case .catppuccinMocha:
            "Mocha"
        case .tokyoDay:
            String(localized: "Day")
        case .tokyoNight:
            String(localized: "Night")
        case .terminalPaper:
            String(localized: "Paper")
        case .terminalPhosphor:
            String(localized: "Phosphor")
        case .terminalAmber:
            String(localized: "Amber")
        }
    }

    var isDark: Bool {
        switch self {
        case .diguesLight, .catppuccinLatte, .gruvboxLight, .tokyoDay,
            .monokaiLight, .cyberpunkLight, .terminalPaper:
            false
        default:
            true
        }
    }

    var isOLED: Bool {
        switch self {
        case .diguesOLED, .catppuccinOLED, .gruvboxOLED, .tokyoOLED,
            .monokaiOLED, .cyberpunkOLED, .terminalAmber:
            true
        default:
            false
        }
    }

    var isMonospacedBordered: Bool { palette.bordered }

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

        case .gruvboxLight:
            ModernFlavourPalette(
                canvas: 0xFBF1C7, surface: 0xEBDBB2, elevatedSurface: 0xD5C4A1,
                primaryText: 0x282828, secondaryText: 0x504945, tertiaryText: 0x665C54,
                incomingBubble: 0xEBDBB2, border: 0xD5C4A1, defaultAccent: 0xAF3A03)
        case .gruvboxDark:
            ModernFlavourPalette(
                canvas: 0x282828, surface: 0x3C3836, elevatedSurface: 0x504945,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x3C3836, border: 0x504945, defaultAccent: 0xFE8019)
        case .gruvboxOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x161616, elevatedSurface: 0x282828,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x161616, border: 0x3C3836, defaultAccent: 0xFE8019)

        case .tokyoDay:
            ModernFlavourPalette(
                canvas: 0xE1E2E7, surface: 0xD5D6DB, elevatedSurface: 0xC8C9D0,
                primaryText: 0x343B58, secondaryText: 0x4A5270, tertiaryText: 0x616B8A,
                incomingBubble: 0xD5D6DB, border: 0xBFC1CC, defaultAccent: 0x2E7DE9,
                defaultSecondaryAccent: 0x9854F1)
        case .tokyoNight:
            ModernFlavourPalette(
                canvas: 0x1A1B26, surface: 0x24283B, elevatedSurface: 0x343B58,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x24283B, border: 0x343B58, defaultAccent: 0x7AA2F7,
                defaultSecondaryAccent: 0xBB9AF7)
        case .tokyoOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x13141C, elevatedSurface: 0x1F2335,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x13141C, border: 0x292E42, defaultAccent: 0x7AA2F7,
                defaultSecondaryAccent: 0xBB9AF7)

        case .monokaiLight:
            ModernFlavourPalette(
                canvas: 0xFAF4F2, surface: 0xEFE8E5, elevatedSurface: 0xE3DAD6,
                primaryText: 0x272822, secondaryText: 0x57554C, tertiaryText: 0x75715E,
                incomingBubble: 0xEFE8E5, border: 0xDDD4CF, defaultAccent: 0xF92672)
        case .monokaiDark:
            ModernFlavourPalette(
                canvas: 0x272822, surface: 0x33342C, elevatedSurface: 0x3E3D32,
                primaryText: 0xF8F8F2, secondaryText: 0xC2C0B4, tertiaryText: 0x8F8E80,
                incomingBubble: 0x33342C, border: 0x49483E, defaultAccent: 0xA6E22E)
        case .monokaiOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x141411, elevatedSurface: 0x24241E,
                primaryText: 0xF8F8F2, secondaryText: 0xC2C0B4, tertiaryText: 0x8F8E80,
                incomingBubble: 0x141411, border: 0x2E2E26, defaultAccent: 0xA6E22E)

        case .cyberpunkLight:
            ModernFlavourPalette(
                canvas: 0xF2F6FA, surface: 0xE6EEF6, elevatedSurface: 0xDAE5F0,
                primaryText: 0x0B1324, secondaryText: 0x3B4D6B, tertiaryText: 0x5B6E8C,
                incomingBubble: 0xE6EEF6, border: 0x9EC5D6, defaultAccent: 0xD1006B,
                defaultSecondaryAccent: 0x0077A8, bordered: true)
        case .cyberpunkDark:
            ModernFlavourPalette(
                canvas: 0x090418, surface: 0x140E2A, elevatedSurface: 0x1E163D,
                primaryText: 0xE6FBFF, secondaryText: 0x89C4D6, tertiaryText: 0x628FA3,
                incomingBubble: 0x140E2A, border: 0x1F5D73, defaultAccent: 0xFCEE0A,
                defaultSecondaryAccent: 0x00F0FF, bordered: true)
        case .cyberpunkOLED:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x0B0718, elevatedSurface: 0x160F2E,
                primaryText: 0xE6FBFF, secondaryText: 0x89C4D6, tertiaryText: 0x628FA3,
                incomingBubble: 0x0B0718, border: 0x1F6E88, defaultAccent: 0xFCEE0A,
                defaultSecondaryAccent: 0x00F0FF, bordered: true)

        case .terminalPaper:
            ModernFlavourPalette(
                canvas: 0xF7F6F2, surface: 0xECEAE3, elevatedSurface: 0xE0DDD4,
                primaryText: 0x141413, secondaryText: 0x4D4C48, tertiaryText: 0x6E6C66,
                incomingBubble: 0xECEAE3, border: 0xC9C6BC, defaultAccent: 0x166534, bordered: true)
        case .terminalPhosphor:
            ModernFlavourPalette(
                canvas: 0x0A0F0A, surface: 0x101810, elevatedSurface: 0x172317,
                primaryText: 0x33FF66, secondaryText: 0x26B84D, tertiaryText: 0x1B8A3A,
                incomingBubble: 0x101810, border: 0x1E3A24, defaultAccent: 0x33FF66, bordered: true)
        case .terminalAmber:
            ModernFlavourPalette(
                canvas: 0x000000, surface: 0x120E07, elevatedSurface: 0x1F180D,
                primaryText: 0xFFB000, secondaryText: 0xCC8E14, tertiaryText: 0x996B14,
                incomingBubble: 0x120E07, border: 0x3D2D16, defaultAccent: 0xFFB000, bordered: true)
        }
    }

    /// Resolves the flavour's palette for a given accent override. Dark and OLED Terminal flavours
    /// derive their monochrome CRT phosphor palette from the active accent so changing accents never
    /// leaves mismatched green or amber chrome behind.
    func resolvedPalette(accentRGB: UInt32? = nil) -> ModernFlavourPalette {
        let base = palette
        guard self == .terminalPhosphor || self == .terminalAmber,
            let raw = accentRGB,
            raw != base.defaultAccent
        else {
            return base
        }

        let isOLEDFlavour = (self == .terminalAmber)
        let canvas: UInt32 =
            isOLEDFlavour ? 0x000000 : ModernThemeCatalog.mixRGB(0x070707, with: raw, amount: 0.05)
        let surface: UInt32 =
            isOLEDFlavour
            ? ModernThemeCatalog.mixRGB(0x0B0B0B, with: raw, amount: 0.07)
            : ModernThemeCatalog.mixRGB(0x0F0F0F, with: raw, amount: 0.09)
        let elevatedSurface: UInt32 =
            isOLEDFlavour
            ? ModernThemeCatalog.mixRGB(0x141414, with: raw, amount: 0.11)
            : ModernThemeCatalog.mixRGB(0x171717, with: raw, amount: 0.14)
        let incomingBubble = surface
        let brightSeed = ModernThemeCatalog.mixRGB(raw, with: 0xFFFFFF, amount: 0.12)
        let primaryText = ModernThemeCatalog.ensureMinimumContrast(
            brightSeed, against: [canvas, surface, incomingBubble], minRatio: 7.0, isDark: true)
        let secondarySeed = ModernThemeCatalog.mixRGB(primaryText, with: canvas, amount: 0.25)
        let secondaryText = ModernThemeCatalog.ensureMinimumContrast(
            secondarySeed, against: [canvas, surface], minRatio: 4.5, isDark: true)
        let tertiarySeed = ModernThemeCatalog.mixRGB(primaryText, with: canvas, amount: 0.44)
        let tertiaryText = ModernThemeCatalog.ensureMinimumContrast(
            tertiarySeed, against: [canvas, surface], minRatio: 3.0, isDark: true)
        let border = ModernThemeCatalog.mixRGB(surface, with: primaryText, amount: 0.28)

        return ModernFlavourPalette(
            canvas: canvas,
            surface: surface,
            elevatedSurface: elevatedSurface,
            primaryText: primaryText,
            secondaryText: secondaryText,
            tertiaryText: tertiaryText,
            incomingBubble: incomingBubble,
            border: border,
            defaultAccent: base.defaultAccent,
            defaultSecondaryAccent: base.defaultSecondaryAccent,
            bordered: true
        )
    }

    func resolvedAccentHex(accentRGB: UInt32? = nil) -> UInt32 {
        let p = resolvedPalette(accentRGB: accentRGB)
        let base = accentRGB ?? p.defaultAccent
        return ModernThemeCatalog.ensureMinimumContrast(
            base, against: [p.canvas, p.surface], minRatio: 3.0, isDark: isDark)
    }

    func outgoingTextHex(accentRGB: UInt32? = nil) -> UInt32 {
        let rawAccent = accentRGB ?? palette.defaultAccent
        let darkInk: UInt32 = 0x17140A
        if ModernThemeCatalog.wcagContrastRatio(darkInk, rawAccent) >= 6.5 {
            return darkInk
        }
        return 0xFFFFFF
    }

    func outgoingBubbleHex(accentRGB: UInt32? = nil) -> UInt32 {
        let rawAccent = accentRGB ?? palette.defaultAccent
        if outgoingTextHex(accentRGB: accentRGB) != 0xFFFFFF {
            return rawAccent
        }
        let accent = resolvedAccentHex(accentRGB: accentRGB)
        if ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accent) >= 4.5 {
            return accent
        }
        return ModernThemeCatalog.ensureMinimumContrast(
            accent, against: [0xFFFFFF], minRatio: 4.5, isDark: false)
    }

    func theme(
        accentRGB: UInt32? = nil,
        secondaryAccentRGB: UInt32? = nil,
        bubbleFill: ModernBubbleFill = .solid
    ) -> DiguesTheme {
        let p = resolvedPalette(accentRGB: accentRGB)
        let accentHex = resolvedAccentHex(accentRGB: accentRGB)
        let outgoingHex = outgoingBubbleHex(accentRGB: accentRGB)
        let defaultOutgoingTextHex = outgoingTextHex(accentRGB: accentRGB)
        let outgoingBorderHex = ModernThemeCatalog.mixRGB(
            p.border, with: accentHex, amount: 0.45)
        let selectedRowHex = ModernThemeCatalog.mixRGB(
            p.surface, with: accentHex, amount: isDark ? 0.22 : 0.16)

        let outgoingFillColors: [Color]
        let outgoingStroke: Color?
        let outgoingHighlightedHex: UInt32
        let resolvedOutgoingTextHex: UInt32
        let outgoingSecondaryOpacity: Double
        let outgoingReactionActiveBackgroundHex: UInt32

        switch bubbleFill {
        case .solid:
            outgoingFillColors = [Color(hex: outgoingHex)]
            outgoingStroke = p.bordered ? Color(hex: outgoingBorderHex) : nil
            resolvedOutgoingTextHex = defaultOutgoingTextHex
            outgoingHighlightedHex = ModernThemeCatalog.mixRGB(
                outgoingHex, with: defaultOutgoingTextHex, amount: 0.14)
            outgoingSecondaryOpacity = 0.72
            outgoingReactionActiveBackgroundHex = outgoingHex
        case .gradient:
            let stopA = outgoingHex
            let textHex = defaultOutgoingTextHex
            let rawStopB =
                secondaryAccentRGB
                ?? p.defaultSecondaryAccent
                ?? ModernThemeCatalog.shiftHueRGB(stopA, degrees: 26)
            let clampedA = ModernThemeCatalog.ensureMinimumContrast(
                stopA, against: [textHex], minRatio: 4.5, isDark: textHex != 0xFFFFFF)
            let clampedB = ModernThemeCatalog.ensureMinimumContrast(
                rawStopB, against: [textHex], minRatio: 4.5, isDark: textHex != 0xFFFFFF)
            outgoingFillColors = [Color(hex: clampedA), Color(hex: clampedB)]
            outgoingStroke = p.bordered ? Color(hex: outgoingBorderHex) : nil
            resolvedOutgoingTextHex = textHex
            outgoingHighlightedHex = ModernThemeCatalog.mixRGB(
                clampedB, with: textHex, amount: 0.14)
            outgoingSecondaryOpacity = 0.72
            outgoingReactionActiveBackgroundHex = clampedB
        case .outline:
            let fillHex = ModernThemeCatalog.mixRGB(
                p.incomingBubble, with: accentHex, amount: isDark ? 0.14 : 0.10)
            let textHex = ModernThemeCatalog.ensureMinimumContrast(
                accentHex, against: [fillHex], minRatio: 4.5, isDark: isDark)
            let rawStroke = secondaryAccentRGB ?? p.defaultSecondaryAccent ?? accentHex
            let strokeHex = ModernThemeCatalog.ensureMinimumContrast(
                rawStroke, against: [p.canvas, p.surface, fillHex], minRatio: 3.0, isDark: isDark)
            outgoingFillColors = [Color(hex: fillHex)]
            outgoingStroke = Color(hex: strokeHex)
            resolvedOutgoingTextHex = textHex
            outgoingHighlightedHex = ModernThemeCatalog.mixRGB(
                fillHex, with: textHex, amount: 0.14)
            outgoingSecondaryOpacity = 0.76
            outgoingReactionActiveBackgroundHex = fillHex
        }

        let accentColor = Color(hex: accentHex)
        let outgoingTextColor = Color(hex: resolvedOutgoingTextHex)
        let outgoingSecondaryColor = outgoingTextColor.opacity(outgoingSecondaryOpacity)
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
                incomingStroke: (p.bordered || isOLED) ? Color(hex: p.border) : nil,
                incomingHighlightedFill: Color(hex: p.elevatedSurface),
                incomingText: Color(hex: p.primaryText),
                incomingSecondaryText: Color(hex: p.secondaryText),
                incomingAccentText: accentColor,
                outgoingFillColors: outgoingFillColors,
                outgoingStroke: outgoingStroke,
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
                    activeForeground: Color(hex: outgoingReactionActiveBackgroundHex)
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
            wallpaper: ModernWallpaperCatalog.palette(forId: nil, flavour: self, accentRGB: accentRGB)
        )
    }
}

enum ModernThemeCatalog {
    static func theme(for appearance: ModernAppearance, isDark: Bool) -> DiguesTheme {
        let flavour = appearance.resolvedFlavour(systemIsDark: isDark)
        return flavour.theme(
            accentRGB: appearance.accentOverrideRGB,
            secondaryAccentRGB: appearance.secondaryAccentHex,
            bubbleFill: appearance.resolvedBubbleFill
        )
    }

    nonisolated static func shiftHueRGB(_ rgb: UInt32, degrees: Double) -> UInt32 {
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0

        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC

        var h: Double = 0
        if delta > 0.0001 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                h = ((b - r) / delta) + 2
            } else {
                h = ((r - g) / delta) + 4
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        let s = maxC > 0 ? delta / maxC : 0
        let v = maxC

        var shiftedH = (h + degrees / 360.0).truncatingRemainder(dividingBy: 1.0)
        if shiftedH < 0 { shiftedH += 1 }

        let sector = shiftedH * 6
        let i = Int(floor(sector)) % 6
        let f = sector - floor(sector)
        let p = v * (1 - s)
        let q = v * (1 - f * s)
        let t = v * (1 - (1 - f) * s)

        let (nr, ng, nb): (Double, Double, Double) =
            switch i {
            case 0: (v, t, p)
            case 1: (q, v, p)
            case 2: (p, v, t)
            case 3: (p, q, v)
            case 4: (t, p, v)
            default: (v, p, q)
            }

        let ri = UInt32(min(max((nr * 255.0).rounded(), 0), 255))
        let gi = UInt32(min(max((ng * 255.0).rounded(), 0), 255))
        let bi = UInt32(min(max((nb * 255.0).rounded(), 0), 255))
        return (ri << 16) | (gi << 8) | bi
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
