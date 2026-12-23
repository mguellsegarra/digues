import Foundation
import SwiftUI

enum DesignMode: String, Codable, Hashable, Sendable {
    case classic
    case modern

    init(from decoder: Decoder) throws {
        let raw = try? decoder.singleValueContainer().decode(String.self)
        self = raw.flatMap(DesignMode.init(rawValue:)) ?? .classic
    }
}

enum NewDesignMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try? decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "oled": self = .dark
        default: self = raw.flatMap(NewDesignMode.init(rawValue:)) ?? .system
        }
    }

    var localizedName: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct NewDesignAccentPair: Equatable, Hashable, Sendable {
    let deep: UInt32
    let bright: UInt32
}

struct NewDesignAccentOption: Identifiable, Sendable {
    let id: String
    let deep: UInt32
    let bright: UInt32
    let name: LocalizedStringResource
    let isDualTone: Bool

    init(
        id: String,
        deep: UInt32,
        bright: UInt32,
        name: LocalizedStringResource,
        isDualTone: Bool = false
    ) {
        self.id = id
        self.deep = deep
        self.bright = bright
        self.name = name
        self.isDualTone = isDualTone
    }

    var pair: NewDesignAccentPair {
        NewDesignAccentPair(deep: deep, bright: bright)
    }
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

    var defaultAccentOption: NewDesignAccentOption {
        accentOptions[0]
    }

    var defaultAccentPair: NewDesignAccentPair {
        defaultAccentOption.pair
    }

    func accentOption(id: String?) -> NewDesignAccentOption? {
        guard let id else { return nil }
        return accentOptions.first { $0.id == id }
    }

    func matchingAccentId(forLegacyHex hex: UInt32) -> String? {
        accentOptions.first { $0.deep == hex || $0.bright == hex }?.id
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
        .init(id: "magenta", deep: 0xA9309A, bright: 0xE070CE, name: "Magenta"),
        .init(id: "blue", deep: 0x2459D6, bright: 0x6FA3FF, name: "Blue"),
        .init(id: "teal", deep: 0x076C80, bright: 0x3CC4DA, name: "Teal"),
        .init(id: "green", deep: 0x187252, bright: 0x45CB99, name: "Green"),
        .init(id: "amber", deep: 0xA34A08, bright: 0xF7A83E, name: "Amber"),
        .init(id: "rose", deep: 0xC4183F, bright: 0xFF7D98, name: "Rose"),
        .init(id: "indigo", deep: 0x5A52C8, bright: 0xA29DFF, name: "Indigo"),
    ]

    nonisolated private static let tokyoAccents: [NewDesignAccentOption] = [
        .init(id: "blue", deep: 0x2F5FC0, bright: 0x7AA2F7, name: "Blue"),
        .init(id: "cyan", deep: 0x006C90, bright: 0x2AC3DE, name: "Cyan"),
        .init(id: "purple", deep: 0x7847BD, bright: 0xBB9AF7, name: "Purple"),
        .init(id: "green", deep: 0x4D6B30, bright: 0x9ECE6A, name: "Green"),
        .init(id: "orange", deep: 0x9C4F00, bright: 0xFF9E64, name: "Orange"),
        .init(id: "rose", deep: 0xB32E55, bright: 0xF7768E, name: "Rose"),
    ]

    nonisolated private static let catppuccinAccents: [NewDesignAccentOption] = [
        .init(id: "purple", deep: 0x7C4BC8, bright: 0xCBA6F7, name: "Purple"),
        .init(id: "blue", deep: 0x1C5DE0, bright: 0x89B4FA, name: "Blue"),
        .init(id: "lavender", deep: 0x5059C8, bright: 0xB4BEFE, name: "Lavender"),
        .init(id: "teal", deep: 0x11707A, bright: 0x94E2D5, name: "Teal"),
        .init(id: "orange", deep: 0xAF4506, bright: 0xFAB387, name: "Orange"),
        .init(id: "pink", deep: 0xAD3A8C, bright: 0xF5C2E7, name: "Pink"),
    ]

    nonisolated private static let gruvboxAccents: [NewDesignAccentOption] = [
        .init(id: "orange", deep: 0xAF3A03, bright: 0xFE8019, name: "Orange"),
        .init(id: "yellow", deep: 0x8F5A0C, bright: 0xFABD2F, name: "Yellow"),
        .init(id: "lime", deep: 0x6B670C, bright: 0xB8BB26, name: "Lime"),
        .init(id: "green", deep: 0x3A6E4E, bright: 0x8EC07C, name: "Green"),
        .init(id: "cyan", deep: 0x076678, bright: 0x83A598, name: "Cyan"),
        .init(id: "purple", deep: 0x8F3F71, bright: 0xD3869B, name: "Purple"),
    ]

    nonisolated private static let monokaiAccents: [NewDesignAccentOption] = [
        .init(id: "monokai", deep: 0xC0144F, bright: 0xA6E22E, name: "Monokai", isDualTone: true),
        .init(id: "lime", deep: 0x4A7010, bright: 0xA6E22E, name: "Lime"),
        .init(id: "magenta", deep: 0xC0144F, bright: 0xFF6A9E, name: "Magenta"),
        .init(id: "cyan", deep: 0x086E80, bright: 0x66D9EF, name: "Cyan"),
        .init(id: "orange", deep: 0x9F4F06, bright: 0xFD971F, name: "Orange"),
        .init(id: "purple", deep: 0x7140C9, bright: 0xB48CFF, name: "Purple"),
    ]

    nonisolated private static let cyberpunkAccents: [NewDesignAccentOption] = [
        .init(id: "cyberpunk", deep: 0xC20F68, bright: 0xFCEE0A, name: "Cyberpunk", isDualTone: true),
        .init(id: "pink", deep: 0xC20F68, bright: 0xFF6BAC, name: "Pink"),
        .init(id: "cyan", deep: 0x006D85, bright: 0x00F0FF, name: "Cyan"),
        .init(id: "violet", deep: 0x8A35D6, bright: 0xC98AFF, name: "Violet"),
        .init(id: "mint", deep: 0x00734D, bright: 0x05FFA1, name: "Mint"),
        .init(id: "orange", deep: 0xB03E08, bright: 0xFF8A57, name: "Orange"),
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
                incomingBubble: 0xF2F2F7, border: 0xDCDCE2)
        case .diguesDark:
            .init(
                canvas: 0x141414, surface: 0x1E1E1E, elevatedSurface: 0x282828,
                primaryText: 0xF5F5F5, secondaryText: 0xA3A3A8, tertiaryText: 0x7A7A80,
                incomingBubble: 0x1E1E1E, border: 0x2E2E30)
        case .diguesOLED:
            .init(
                canvas: 0x000000, surface: 0x121212, elevatedSurface: 0x1E1E1E,
                primaryText: 0xF5F5F5, secondaryText: 0xA1A1A6, tertiaryText: 0x76767B,
                incomingBubble: 0x1E1E1E, border: 0x262628)

        case .catppuccinLatte:
            .init(
                canvas: 0xEFF1F5, surface: 0xE6E9EF, elevatedSurface: 0xDCE0E8,
                primaryText: 0x4C4F69, secondaryText: 0x5C5F77, tertiaryText: 0x6C6F85,
                incomingBubble: 0xE6E9EF, border: 0xCCD0DA)
        case .catppuccinMocha:
            .init(
                canvas: 0x1E1E2E, surface: 0x313244, elevatedSurface: 0x45475A,
                primaryText: 0xCDD6F4, secondaryText: 0xBAC2DE, tertiaryText: 0xA6ADC8,
                incomingBubble: 0x313244, border: 0x45475A)
        case .catppuccinOLED:
            .init(
                canvas: 0x000000, surface: 0x11111B, elevatedSurface: 0x1E1E2E,
                primaryText: 0xCDD6F4, secondaryText: 0xBAC2DE, tertiaryText: 0xA6ADC8,
                incomingBubble: 0x1E1E2E, border: 0x313244)

        case .gruvboxLight:
            .init(
                canvas: 0xFBF1C7, surface: 0xEBDBB2, elevatedSurface: 0xD5C4A1,
                primaryText: 0x282828, secondaryText: 0x504945, tertiaryText: 0x665C54,
                incomingBubble: 0xEBDBB2, border: 0xD5C4A1)
        case .gruvboxDark:
            .init(
                canvas: 0x282828, surface: 0x3C3836, elevatedSurface: 0x504945,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x3C3836, border: 0x504945)
        case .gruvboxOLED:
            .init(
                canvas: 0x000000, surface: 0x161616, elevatedSurface: 0x282828,
                primaryText: 0xFBF1C7, secondaryText: 0xD5C4A1, tertiaryText: 0xA89984,
                incomingBubble: 0x282828, border: 0x3C3836)

        case .tokyoDay:
            .init(
                canvas: 0xE1E2E7, surface: 0xD5D6DB, elevatedSurface: 0xC8C9D0,
                primaryText: 0x343B58, secondaryText: 0x4A5270, tertiaryText: 0x616B8A,
                incomingBubble: 0xD5D6DB, border: 0xBFC1CC)
        case .tokyoNight:
            .init(
                canvas: 0x1A1B26, surface: 0x24283B, elevatedSurface: 0x343B58,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x24283B, border: 0x343B58)
        case .tokyoOLED:
            .init(
                canvas: 0x000000, surface: 0x13141C, elevatedSurface: 0x1F2335,
                primaryText: 0xC0CAF5, secondaryText: 0x9AA5CE, tertiaryText: 0x737AA2,
                incomingBubble: 0x1F2335, border: 0x292E42)

        case .monokaiLight:
            .init(
                canvas: 0xFAF4F2, surface: 0xEFE8E5, elevatedSurface: 0xE3DAD6,
                primaryText: 0x272822, secondaryText: 0x57554C, tertiaryText: 0x75715E,
                incomingBubble: 0xEFE8E5, border: 0xDDD4CF)
        case .monokaiDark:
            .init(
                canvas: 0x272822, surface: 0x33342C, elevatedSurface: 0x3E3D32,
                primaryText: 0xF8F8F2, secondaryText: 0xC2C0B4, tertiaryText: 0x8F8E80,
                incomingBubble: 0x33342C, border: 0x49483E)
        case .monokaiOLED:
            .init(
                canvas: 0x000000, surface: 0x141411, elevatedSurface: 0x24241E,
                primaryText: 0xF8F8F2, secondaryText: 0xC2C0B4, tertiaryText: 0x8F8E80,
                incomingBubble: 0x24241E, border: 0x2E2E26)

        case .cyberpunkLight:
            .init(
                canvas: 0xF2F6FA, surface: 0xE6EEF6, elevatedSurface: 0xDAE5F0,
                primaryText: 0x0B1324, secondaryText: 0x3B4D6B, tertiaryText: 0x5B6E8C,
                incomingBubble: 0xE6EEF6, border: 0x9EC5D6)
        case .cyberpunkDark:
            .init(
                canvas: 0x090418, surface: 0x140E2A, elevatedSurface: 0x1E163D,
                primaryText: 0xE6FBFF, secondaryText: 0x89C4D6, tertiaryText: 0x628FA3,
                incomingBubble: 0x140E2A, border: 0x1F5D73)
        case .cyberpunkOLED:
            .init(
                canvas: 0x000000, surface: 0x0B0718, elevatedSurface: 0x1C143A,
                primaryText: 0xE6FBFF, secondaryText: 0x89C4D6, tertiaryText: 0x628FA3,
                incomingBubble: 0x1C143A, border: 0x2A6E88)
        }
    }

    func resolvedAccentHex(for pair: NewDesignAccentPair) -> UInt32 {
        let p = palette
        let base = isDark ? pair.bright : pair.deep
        return NewDesignThemeCatalog.ensureMinimumContrast(
            base, against: [p.canvas, p.surface], minRatio: 4.5, isDark: isDark)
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
        accentPair: NewDesignAccentPair? = nil,
        wallpaper: DiguesTheme.WallpaperPalette? = nil
    ) -> DiguesTheme {
        let p = palette
        let pair = accentPair ?? family.defaultAccentPair
        let resolvedWallpaper =
            wallpaper
            ?? NewDesignWallpaperCatalog.palette(
                forId: NewDesignWallpaperCatalog.defaultWallpaperId(for: self),
                flavour: self,
                accentDeep: pair.deep)
        let harmonized = NewDesignWallpaperCatalog.harmonizedIncomingBubble(for: resolvedWallpaper, flavour: self)
        let incomingFill = harmonized?.fill ?? Color(hex: p.incomingBubble)
        let incomingHighlightedFill = harmonized?.highlightedFill ?? Color(hex: p.elevatedSurface)
        let incomingStroke = harmonized?.stroke ?? (isOLED ? Color(hex: p.border) : nil)
        let incomingBgHex = incomingFill.rgbHex
        let extraAuthorBg = harmonized.map { [$0.fill.rgbHex] } ?? []

        let accentBase = isDark ? pair.bright : pair.deep
        let accentHex = NewDesignThemeCatalog.ensureMinimumContrast(
            accentBase, against: [p.canvas, p.surface], minRatio: 4.5, isDark: isDark)
        let incomingAccentHex = NewDesignThemeCatalog.ensureMinimumContrast(
            accentBase, against: [incomingBgHex], minRatio: 4.5, isDark: isDark)
        let incomingSecondaryHex = NewDesignThemeCatalog.ensureMinimumContrast(
            p.secondaryText, against: [incomingBgHex], minRatio: 4.5, isDark: isDark)

        let deepHex = pair.deep
        let outgoingHighlightedHex = NewDesignThemeCatalog.mixRGB(deepHex, with: 0xFFFFFF, amount: 0.14)
        let selectedRowHex = NewDesignThemeCatalog.mixRGB(p.surface, with: accentHex, amount: isDark ? 0.22 : 0.16)

        let accentColor = Color(hex: accentHex)
        let accentFillColor = Color(hex: deepHex)
        let whiteColor = Color(hex: 0xFFFFFF)
        let outgoingSecondaryColor = Color(hex: 0xFFFFFF, alpha: 0.85)
        let destructiveColor = Color(hex: isDark ? 0xF36868 : 0xCC2E2E)

        return DiguesTheme(
            preset: isDark ? .nightBlue : .day,
            isDark: isDark,
            accent: accentColor,
            accentFill: accentFillColor,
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
                tabBadgeBackground: accentFillColor,
                tabBadgeText: whiteColor,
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
                switchOn: accentFillColor,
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
                unreadBadgeActiveBackground: accentFillColor,
                unreadBadgeMutedBackground: Color(hex: p.tertiaryText),
                unreadBadgeText: whiteColor,
                swipeUnread: accentFillColor,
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
                incomingSecondaryText: Color(hex: incomingSecondaryHex),
                incomingAccentText: Color(hex: incomingAccentHex),
                outgoingFillColors: [accentFillColor],
                outgoingStroke: nil,
                outgoingHighlightedFill: Color(hex: outgoingHighlightedHex),
                outgoingText: whiteColor,
                outgoingSecondaryText: outgoingSecondaryColor,
                outgoingAccentText: whiteColor,
                outgoingCheckmark: Color(hex: 0xFFFFFF, alpha: 0.90),
                outgoingAccentControl: whiteColor,
                failedIndicator: destructiveColor,
                unencryptedWarning: Color(hex: isDark ? 0xE5A037 : 0xB86E00),
                mediaOverlayPillBackground: Color(hex: 0x000000, alpha: 0.45),
                mediaOverlayPillText: whiteColor,
                datePillBackground: Color(hex: p.surface, alpha: 0.92),
                servicePillBackground: Color(hex: p.surface, alpha: 0.92),
                pillText: Color(hex: p.secondaryText),
                unreadBannerBackground: Color(hex: p.surface),
                unreadBannerStroke: Color(hex: p.border),
                unreadBannerText: Color(hex: p.secondaryText),
                groupAuthorPalette: groupAuthorColors(additionalBackgrounds: extraAuthorBg),
                incomingReaction: .init(
                    inactiveBackground: Color(hex: incomingAccentHex).opacity(0.12),
                    inactiveForeground: Color(hex: incomingAccentHex),
                    activeBackground: accentFillColor,
                    activeForeground: whiteColor
                ),
                outgoingReaction: .init(
                    inactiveBackground: Color(hex: 0xFFFFFF, alpha: 0.18),
                    inactiveForeground: whiteColor,
                    activeBackground: whiteColor,
                    activeForeground: accentFillColor
                ),
                incomingFileTitle: Color(hex: incomingAccentHex),
                incomingFileDescription: Color(hex: incomingSecondaryHex),
                outgoingFileTitle: whiteColor,
                outgoingFileDescription: outgoingSecondaryColor
            ),
            composer: DiguesTheme.ComposerColors(
                inputFill: Color(hex: p.surface),
                inputStroke: Color(hex: p.border),
                placeholderText: Color(hex: p.secondaryText),
                inputText: Color(hex: p.primaryText),
                buttonTint: Color(hex: p.secondaryText),
                sendButtonBackground: accentFillColor,
                sendButtonIcon: whiteColor,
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

    /// Neutral Digues chrome tinted solely with the user's accent pair so chat themes stay scoped to conversations.
    static func appChromeTheme(
        isDark: Bool,
        pureBlack: Bool,
        accentPair: NewDesignAccentPair
    ) -> DiguesTheme {
        let baseFlavour: NewDesignThemeFlavour =
            isDark ? (pureBlack ? .diguesOLED : .diguesDark) : .diguesLight
        let plainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: NewDesignWallpaperCatalog.noneId, flavour: baseFlavour, accentDeep: accentPair.deep)
        return baseFlavour.theme(accentPair: accentPair, wallpaper: plainWallpaper)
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

    /// Derives a guaranteed white-text-safe `deep` fill (`>= 5.6:1`) and dark-mode-safe `bright` accent
    /// from any arbitrary `0xRRGGBB` value using pure RGB/HSB maths.
    nonisolated static func derivedAccentPair(from rgb: UInt32) -> NewDesignAccentPair {
        let (rawH, rawS, rawB) = rgbToHSB(rgb)
        let isNeutral = rawS < 0.08

        // Deep: keep hue (shifting pure yellow slightly warm to avoid muddy olive), avoid brightening already-dark hues.
        var deepH = rawH
        if !isNeutral, (0.115...0.19).contains(deepH) {
            deepH = min(deepH, 0.11)
        }
        let deepS = isNeutral ? 0.0 : max(rawS, 0.62)
        let startB = max(rawB, 0.28)
        let deepStartRGB = hsbToRGB(h: deepH, s: deepS, b: startB)
        let deep: UInt32
        if wcagContrastRatio(0xFFFFFF, deepStartRGB) >= 5.6 {
            deep = deepStartRGB
        } else {
            var low = 0.0
            var high = startB
            var best = hsbToRGB(h: deepH, s: deepS, b: 0.28)
            for _ in 0..<24 {
                let mid = (low + high) * 0.5
                let candidate = hsbToRGB(h: deepH, s: deepS, b: mid)
                if wcagContrastRatio(0xFFFFFF, candidate) >= 5.6 {
                    best = candidate
                    low = mid
                } else {
                    high = mid
                }
            }
            deep = best
        }

        // Lift very dark chromatic hues (like deep violet/blue) so the bubble stays visible on Pure Black `#000000`.
        let finalDeep: UInt32
        if wcagContrastRatio(deep, 0x000000) >= 1.8 {
            finalDeep = deep
        } else {
            var low = startB
            var high = 1.0
            var lifted = deep
            for _ in 0..<24 {
                let mid = (low + high) * 0.5
                let candidate = hsbToRGB(h: deepH, s: deepS, b: mid)
                if wcagContrastRatio(candidate, 0x000000) >= 1.8 {
                    lifted = candidate
                    high = mid
                } else {
                    low = mid
                }
            }
            finalDeep =
                wcagContrastRatio(0xFFFFFF, lifted) >= 5.6
                ? lifted : ensureMinimumContrast(lifted, against: [0x000000], minRatio: 1.8, isDark: true)
        }

        // Bright: lift brightness on dark surfaces, mixing slightly toward white only if max brightness falls short.
        let brightS = isNeutral ? 0.0 : rawS
        var bright = hsbToRGB(h: rawH, s: brightS, b: rawB)
        func passesDark(_ hex: UInt32) -> Bool {
            wcagContrastRatio(hex, 0x141414) >= 5.0 && wcagContrastRatio(hex, 0x33342C) >= 4.5
        }
        if !passesDark(bright) {
            var low = rawB
            var high = 1.0
            var found: UInt32?
            for _ in 0..<20 {
                let mid = (low + high) * 0.5
                let candidate = hsbToRGB(h: rawH, s: brightS, b: mid)
                if passesDark(candidate) {
                    found = candidate
                    high = mid
                } else {
                    low = mid
                }
            }
            if let found {
                bright = found
            } else {
                let maxBright = hsbToRGB(h: rawH, s: brightS, b: 1.0)
                bright = ensureMinimumContrast(maxBright, against: [0x141414], minRatio: 5.0, isDark: true)
                bright = ensureMinimumContrast(bright, against: [0x33342C], minRatio: 4.5, isDark: true)
            }
        }

        return NewDesignAccentPair(deep: finalDeep, bright: bright)
    }

    nonisolated private static func rgbToHSB(_ rgb: UInt32) -> (h: Double, s: Double, b: Double) {
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let bl = Double(rgb & 0xFF) / 255.0
        let maxC = max(r, g, bl)
        let minC = min(r, g, bl)
        let delta = maxC - minC

        let b = maxC
        let s = maxC == 0 ? 0 : delta / maxC
        var h = 0.0
        if delta > 0 {
            if maxC == r {
                h = ((g - bl) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == g {
                h = (bl - r) / delta + 2.0
            } else {
                h = (r - g) / delta + 4.0
            }
            h /= 6.0
            if h < 0 { h += 1.0 }
        }
        return (h, s, b)
    }

    nonisolated private static func hsbToRGB(h: Double, s: Double, b: Double) -> UInt32 {
        let hue = h.truncatingRemainder(dividingBy: 1.0)
        let normalizedH = hue < 0 ? hue + 1.0 : hue
        let sat = min(max(s, 0.0), 1.0)
        let bri = min(max(b, 0.0), 1.0)

        let sector = normalizedH * 6.0
        let i = Int(sector.rounded(.down)) % 6
        let f = sector - sector.rounded(.down)
        let p = bri * (1.0 - sat)
        let q = bri * (1.0 - sat * f)
        let t = bri * (1.0 - sat * (1.0 - f))

        let (r, g, bl): (Double, Double, Double) =
            switch i {
            case 0: (bri, t, p)
            case 1: (q, bri, p)
            case 2: (p, bri, t)
            case 3: (p, q, bri)
            case 4: (t, p, bri)
            default: (bri, p, q)
            }

        let ri = UInt32((r * 255.0).rounded())
        let gi = UInt32((g * 255.0).rounded())
        let bi = UInt32((bl * 255.0).rounded())
        return (ri << 16) | (gi << 8) | bi
    }
}
