// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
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
        self = raw.flatMap(NewDesignMode.init(rawValue:)) ?? .system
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

enum ColorOrGradientSetting: Codable, Hashable, Sendable {
    case solidColor(UInt32)
    /// `angleRadians`: `0` places `color1` at North, `pi / 2` at East.
    case gradient(color1: UInt32, color2: UInt32, angleRadians: Double)

    nonisolated static func parseAngleDegreesFromSpec(_ degrees: Double) -> Double {
        ((degrees - 180.0) / 180.0) * .pi
    }

    nonisolated static func gradientPoints(angleRadians: Double, isCircle: Bool) -> (start: UnitPoint, end: UnitPoint) {
        let sx = sin(angleRadians)
        let sy = -cos(angleRadians)
        let scale: Double
        if isCircle {
            scale = 0.5
        } else {
            let maxAxis = max(abs(sx), abs(sy))
            scale = maxAxis > 0 ? 0.5 / maxAxis : 0.5
        }
        return (
            start: UnitPoint(x: 0.5 + sx * scale, y: 0.5 + sy * scale),
            end: UnitPoint(x: 0.5 - sx * scale, y: 0.5 - sy * scale)
        )
    }

    var fillColors: [Color] {
        switch self {
        case .solidColor(let hex):
            [Color(hex: hex)]
        case .gradient(let color1, let color2, _):
            [Color(hex: color1), Color(hex: color2)]
        }
    }

    var angleRadians: Double {
        switch self {
        case .solidColor:
            0
        case .gradient(_, _, let angleRadians):
            angleRadians
        }
    }

    var representativeHex: UInt32 {
        switch self {
        case .solidColor(let hex):
            hex
        case .gradient(let color1, let color2, _):
            NewDesignThemeCatalog.mixRGB(color1, with: color2, amount: 0.5)
        }
    }

    var isGradient: Bool {
        if case .gradient = self { return true }
        return false
    }
}

struct NewDesignCustomChatColor: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var setting: ColorOrGradientSetting
    var createdAt: TimeInterval

    init(id: String = UUID().uuidString, setting: ColorOrGradientSetting, createdAt: TimeInterval = Date().timeIntervalSince1970)
    {
        self.id = id
        self.setting = setting
        self.createdAt = createdAt
    }
}

enum NewDesignChatColorSetting: Codable, Hashable, Sendable {
    case auto
    case builtIn(String)
    case custom(String)

    private enum CodingKeys: String, CodingKey {
        case type, id
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try? container.decode(String.self, forKey: .type)
        let id = try? container.decodeIfPresent(String.self, forKey: .id)
        switch type {
        case "builtIn":
            if let id, NewDesignPaletteColor(rawValue: id) != nil {
                self = .builtIn(id)
            } else {
                self = .auto
            }
        case "custom":
            if let id, !id.isEmpty {
                self = .custom(id)
            } else {
                self = .auto
            }
        default:
            self = .auto
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .auto:
            try container.encode("auto", forKey: .type)
        case .builtIn(let id):
            try container.encode("builtIn", forKey: .type)
            try container.encode(id, forKey: .id)
        case .custom(let id):
            try container.encode("custom", forKey: .type)
            try container.encode(id, forKey: .id)
        }
    }
}

enum NewDesignPaletteColor: String, CaseIterable, Identifiable, Hashable, Sendable {
    case ultramarine = "Ultramarine"
    case crimson = "Crimson"
    case vermilion = "Vermilion"
    case burlap = "Burlap"
    case forest = "Forest"
    case wintergreen = "Wintergreen"
    case teal = "Teal"
    case blue = "Blue"
    case indigo = "Indigo"
    case violet = "Violet"
    case plum = "Plum"
    case taupe = "Taupe"
    case steel = "Steel"
    case ember = "Ember"
    case midnight = "Midnight"
    case infrared = "Infrared"
    case lagoon = "Lagoon"
    case fluorescent = "Fluorescent"
    case basil = "Basil"
    case sublime = "Sublime"
    case sea = "Sea"
    case tangerine = "Tangerine"

    var id: String { rawValue }

    nonisolated static let defaultColor: NewDesignPaletteColor = .ultramarine

    var colorSetting: ColorOrGradientSetting {
        switch self {
        case .ultramarine:
            .gradient(color1: 0x0552F0, color2: 0x2C6BED, angleRadians: 0)
        case .crimson:
            .solidColor(0xCF163E)
        case .vermilion:
            .solidColor(0xC73F0A)
        case .burlap:
            .solidColor(0x6F6A58)
        case .forest:
            .solidColor(0x3B7845)
        case .wintergreen:
            .solidColor(0x1D8663)
        case .teal:
            .solidColor(0x077D92)
        case .blue:
            .solidColor(0x336BA3)
        case .indigo:
            .solidColor(0x6058CA)
        case .violet:
            .solidColor(0x9932C8)
        case .plum:
            .solidColor(0xAA377A)
        case .taupe:
            .solidColor(0x8F616A)
        case .steel:
            .solidColor(0x71717F)
        case .ember:
            .gradient(
                color1: 0xE57C00, color2: 0x5E0000,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(168))
        case .midnight:
            .gradient(
                color1: 0x2C2C3A, color2: 0x787891,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(180))
        case .infrared:
            .gradient(
                color1: 0xF65560, color2: 0x442CED,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(192))
        case .lagoon:
            .gradient(
                color1: 0x004066, color2: 0x32867D,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(180))
        case .fluorescent:
            .gradient(
                color1: 0xEC13DD, color2: 0x1B36C6,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(192))
        case .basil:
            .gradient(
                color1: 0x2F9373, color2: 0x077343,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(180))
        case .sublime:
            .gradient(
                color1: 0x6281D5, color2: 0x974460,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(180))
        case .sea:
            .gradient(
                color1: 0x498FD4, color2: 0x2C66A0,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(180))
        case .tangerine:
            .gradient(
                color1: 0xDB7133, color2: 0x911231,
                angleRadians: ColorOrGradientSetting.parseAngleDegreesFromSpec(192))
        }
    }
}

enum NewDesignColorSpectrum {
    nonisolated static let lightnessStops: [(alpha: Double, lightness: Double)] = [
        (0.0 / 360.0, 0.45),
        (60.0 / 360.0, 0.40),
        (180.0 / 360.0, 0.40),
        (240.0 / 360.0, 0.50),
        (300.0 / 360.0, 0.40),
        (360.0 / 360.0, 0.45),
    ]

    nonisolated static func lightness(forHueAlpha rawAlpha: Double) -> Double {
        let alpha = min(max(rawAlpha, 0), 1)
        for index in 0..<(lightnessStops.count - 1) {
            let left = lightnessStops[index]
            let right = lightnessStops[index + 1]
            if alpha >= left.alpha && alpha <= right.alpha {
                let span = right.alpha - left.alpha
                let t = span > 0 ? (alpha - left.alpha) / span : 0
                return left.lightness + (right.lightness - left.lightness) * t
            }
        }
        return 0.45
    }

    nonisolated static func rgbHex(hueAlpha: Double, saturationAlpha: Double) -> UInt32 {
        let h = min(max(hueAlpha, 0), 1)
        let sHSL = min(max(saturationAlpha, 0), 1)
        let l = min(max(lightness(forHueAlpha: h), 0), 1)

        let b = min(max(l + sHSL * min(l, 1 - l), 0), 1)
        let sHSB = b == 0 ? 0 : min(max(2 * (1 - l / b), 0), 1)
        return hsbToRGB(h: h, s: sHSB, b: b)
    }

    nonisolated static func hueAndSaturation(from rgbHex: UInt32) -> (hueAlpha: Double, saturationAlpha: Double) {
        let (h, sHSB, b) = rgbToHSB(rgbHex)
        let lightness = (2 - sHSB) * b / 2
        let sHSL: Double
        if lightness == 0 {
            sHSL = sHSB
        } else if lightness == 1 {
            sHSL = 0
        } else if lightness < 0.5 {
            sHSL = (sHSB * b) / (lightness * 2)
        } else {
            sHSL = (sHSB * b) / (2 - lightness * 2)
        }
        return (min(max(h, 0), 1), min(max(sHSL, 0), 1))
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

enum NewDesignThemeFlavour: CaseIterable, Identifiable, Hashable, Sendable {
    case light
    case dark
    case pureBlack

    var id: Self { self }

    var isDark: Bool { self != .light }
    var isPureBlack: Bool { self == .pureBlack }

    var palette: NewDesignPalette {
        switch self {
        case .light:
            .init(
                canvas: 0xFFFFFF, surface: 0xF2F2F7, elevatedSurface: 0xE5E5EA,
                primaryText: 0x111111, secondaryText: 0x595960, tertiaryText: 0x76767D,
                incomingBubble: 0xE9E9E9, border: 0xDCDCE2)
        case .dark:
            .init(
                canvas: 0x141414, surface: 0x1E1E1E, elevatedSurface: 0x282828,
                primaryText: 0xF5F5F5, secondaryText: 0xA3A3A8, tertiaryText: 0x7A7A80,
                incomingBubble: 0x2C2C2E, border: 0x2E2E30)
        case .pureBlack:
            .init(
                canvas: 0x000000, surface: 0x121212, elevatedSurface: 0x1E1E1E,
                primaryText: 0xF5F5F5, secondaryText: 0xA1A1A6, tertiaryText: 0x76767B,
                incomingBubble: 0x1E1E1E, border: 0x262628)
        }
    }

    /// Clamps every group author color to WCAG AA against both base and frosted incoming bubbles.
    func groupAuthorColors(additionalBackgrounds: [UInt32] = []) -> [Color] {
        let p = palette
        let defaults: [UInt32] = isDark ? [p.incomingBubble, p.surface] : [p.incomingBubble, 0xFFFFFF]
        let backgrounds = defaults + additionalBackgrounds
        return NewDesignThemeCatalog.rawGroupAuthorPalette.map { hex in
            Color(
                hex: NewDesignThemeCatalog.ensureMinimumContrast(
                    hex, against: backgrounds, minRatio: 4.5, isDark: isDark))
        }
    }

    func theme(
        chatColor: ColorOrGradientSetting? = nil,
        wallpaper: DiguesTheme.WallpaperPalette? = nil,
        dimInDarkMode: Bool = true
    ) -> DiguesTheme {
        let p = palette
        let color = chatColor ?? NewDesignPaletteColor.defaultColor.colorSetting
        let resolvedWallpaper = wallpaper ?? NewDesignWallpaperCatalog.plainPalette(for: self)
        let hasWallpaper = resolvedWallpaper.hasWallpaper

        let incomingBlurStyle: DiguesTheme.BubbleColors.IncomingBlurStyle?
        let incomingFill: Color
        let incomingHighlightedFill: Color
        let incomingStroke: Color?
        let incomingTextBackgrounds: [UInt32]
        if hasWallpaper {
            incomingBlurStyle = (isDark && dimInDarkMode) ? .ultraThin : .thin
            incomingStroke = isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.18)
            incomingFill = isDark ? Color(hex: 0x1F1F23, alpha: 0.88) : Color(hex: 0xFFFFFF, alpha: 0.90)
            incomingHighlightedFill = isDark ? Color(hex: 0x2C2C32, alpha: 0.92) : Color(hex: 0xF2F2F7, alpha: 0.95)
            incomingTextBackgrounds = [
                isDark ? NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex : 0xE5E5EA
            ]
        } else {
            incomingBlurStyle = nil
            incomingFill = Color(hex: p.incomingBubble)
            incomingHighlightedFill = Color(hex: p.elevatedSurface)
            incomingStroke = isPureBlack ? Color(hex: p.border) : nil
            incomingTextBackgrounds = [p.incomingBubble]
        }

        let representative = color.representativeHex
        let accentFillHex = NewDesignThemeCatalog.ensureMinimumContrast(
            representative, against: [0xFFFFFF], minRatio: 4.5, isDark: false)
        let accentHex = NewDesignThemeCatalog.ensureMinimumContrast(
            representative, against: [p.canvas, p.surface], minRatio: 4.5, isDark: isDark)
        let incomingAccentHex = NewDesignThemeCatalog.ensureMinimumContrast(
            representative, against: incomingTextBackgrounds, minRatio: 4.5, isDark: isDark)
        let incomingSecondaryHex = NewDesignThemeCatalog.ensureMinimumContrast(
            p.secondaryText, against: incomingTextBackgrounds, minRatio: 4.5, isDark: isDark)

        let outgoingHighlightedHex = NewDesignThemeCatalog.mixRGB(representative, with: 0xFFFFFF, amount: 0.14)
        let selectedRowHex = NewDesignThemeCatalog.mixRGB(p.surface, with: accentHex, amount: isDark ? 0.22 : 0.16)

        let accentColor = Color(hex: accentHex)
        let accentFillColor = Color(hex: accentFillHex)
        let whiteColor = Color(hex: 0xFFFFFF)
        let outgoingInk = isDark ? Color(hex: 0xF2F2F7) : whiteColor
        let outgoingSecondaryColor = outgoingInk.opacity(0.85)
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
                outgoingFillColors: color.fillColors,
                outgoingGradientAngle: color.angleRadians,
                outgoingStroke: nil,
                incomingBlurStyle: incomingBlurStyle,
                outgoingHighlightedFill: Color(hex: outgoingHighlightedHex),
                outgoingText: outgoingInk,
                outgoingSecondaryText: outgoingSecondaryColor,
                outgoingAccentText: outgoingInk,
                outgoingCheckmark: outgoingInk.opacity(0.90),
                outgoingAccentControl: outgoingInk,
                failedIndicator: destructiveColor,
                unencryptedWarning: Color(hex: isDark ? 0xE5A037 : 0xB86E00),
                mediaOverlayPillBackground: Color(hex: 0x000000, alpha: 0.45),
                mediaOverlayPillText: whiteColor,
                datePillBackground: Color(hex: p.surface, alpha: hasWallpaper ? 0.80 : 0.92),
                servicePillBackground: Color(hex: p.surface, alpha: hasWallpaper ? 0.80 : 0.92),
                pillText: Color(hex: hasWallpaper ? p.primaryText : p.secondaryText),
                unreadBannerBackground: Color(hex: p.surface),
                unreadBannerStroke: Color(hex: p.border),
                unreadBannerText: Color(hex: p.secondaryText),
                groupAuthorPalette: groupAuthorColors(additionalBackgrounds: hasWallpaper ? incomingTextBackgrounds : []),
                incomingReaction: .init(
                    inactiveBackground: Color(hex: incomingAccentHex).opacity(0.12),
                    inactiveForeground: Color(hex: incomingAccentHex),
                    activeBackground: accentFillColor,
                    activeForeground: whiteColor
                ),
                outgoingReaction: .init(
                    inactiveBackground: Color(hex: 0xFFFFFF, alpha: 0.18),
                    inactiveForeground: outgoingInk,
                    activeBackground: whiteColor,
                    activeForeground: accentFillColor
                ),
                incomingFileTitle: Color(hex: incomingAccentHex),
                incomingFileDescription: Color(hex: incomingSecondaryHex),
                outgoingFileTitle: outgoingInk,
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

    /// Neutral chrome tinted solely with the resolved chat color so wallpapers stay scoped to conversations.
    static func appChromeTheme(
        isDark: Bool,
        pureBlack: Bool,
        chatColor: ColorOrGradientSetting
    ) -> DiguesTheme {
        let baseFlavour: NewDesignThemeFlavour = isDark ? (pureBlack ? .pureBlack : .dark) : .light
        return baseFlavour.theme(chatColor: chatColor, wallpaper: NewDesignWallpaperCatalog.plainPalette(for: baseFlavour))
    }
}

enum NewDesignThemeCatalog {
    nonisolated static let rawGroupAuthorPalette: [UInt32] = [0xE05A4F, 0xD97706, 0x16A34A, 0x0D9488, 0x2563EB, 0x9333EA]

    nonisolated static func paletteColor(id: String?) -> NewDesignPaletteColor? {
        guard let id else { return nil }
        return NewDesignPaletteColor(rawValue: id)
    }

    nonisolated static func migratedColorId(fromLegacyId id: String) -> String? {
        if NewDesignPaletteColor(rawValue: id) != nil {
            return id
        }
        return switch id {
        case "magenta", "pink", "gradient-rose": NewDesignPaletteColor.plum.rawValue
        case "blue": NewDesignPaletteColor.blue.rawValue
        case "teal", "cyan": NewDesignPaletteColor.teal.rawValue
        case "green", "lime", "mint": NewDesignPaletteColor.wintergreen.rawValue
        case "amber", "orange", "yellow": NewDesignPaletteColor.vermilion.rawValue
        case "rose", "monokai", "cyberpunk": NewDesignPaletteColor.crimson.rawValue
        case "purple", "gradient-plum": NewDesignPaletteColor.violet.rawValue
        case "indigo", "lavender": NewDesignPaletteColor.indigo.rawValue
        case "gradient-slate": NewDesignPaletteColor.ultramarine.rawValue
        case "gradient-terracotta": NewDesignPaletteColor.tangerine.rawValue
        case "gradient-ocean": NewDesignPaletteColor.lagoon.rawValue
        case "gradient-sage": NewDesignPaletteColor.basil.rawValue
        case "gradient-synthwave": NewDesignPaletteColor.fluorescent.rawValue
        case "gradient-sand": NewDesignPaletteColor.burlap.rawValue
        default: nil
        }
    }

    nonisolated static func defaultColorId(forLegacyFamily rawFamily: String, includeDefault: Bool) -> String? {
        switch rawFamily {
        case "tokyoNight": NewDesignPaletteColor.blue.rawValue
        case "catppuccin": NewDesignPaletteColor.violet.rawValue
        case "gruvbox": NewDesignPaletteColor.vermilion.rawValue
        case "monokai", "cyberpunk": NewDesignPaletteColor.crimson.rawValue
        case "digues": includeDefault ? NewDesignPaletteColor.plum.rawValue : nil
        default: nil
        }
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
