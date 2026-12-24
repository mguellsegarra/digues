import Foundation
import SwiftUI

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

struct NewDesignAccentPair: Equatable, Hashable, Sendable {
    let deep: UInt32
    let bright: UInt32
}

struct NewDesignAccentOption: Identifiable, Sendable {
    let id: String
    let deep: UInt32
    let bright: UInt32
    let name: LocalizedStringResource

    var pair: NewDesignAccentPair {
        NewDesignAccentPair(deep: deep, bright: bright)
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

    var id: Self { self }

    var isDark: Bool { self == .dark }

    var palette: NewDesignPalette {
        switch self {
        case .light:
            .init(
                canvas: 0xFFFFFF, surface: 0xF2F2F7, elevatedSurface: 0xE5E5EA,
                primaryText: 0x111111, secondaryText: 0x595960, tertiaryText: 0x76767D,
                incomingBubble: 0xE9E9EE, border: 0xDCDCE2)
        case .dark:
            .init(
                canvas: 0x000000, surface: 0x161618, elevatedSurface: 0x222224,
                primaryText: 0xF5F5F5, secondaryText: 0xA3A3A8, tertiaryText: 0x7A7A80,
                incomingBubble: 0x262628, border: 0x242426)
        }
    }

    /// Clamps every group author color to WCAG AA against both the base incoming bubble and harmonized wallpaper bubbles.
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
        accentPair: NewDesignAccentPair? = nil,
        wallpaper: DiguesTheme.WallpaperPalette? = nil
    ) -> DiguesTheme {
        let p = palette
        let pair = accentPair ?? NewDesignThemeCatalog.defaultAccentPair
        let resolvedWallpaper =
            wallpaper
            ?? NewDesignWallpaperCatalog.palette(
                forId: NewDesignWallpaperCatalog.defaultWallpaperId(for: self),
                flavour: self,
                accentDeep: pair.deep)
        let harmonized = NewDesignWallpaperCatalog.harmonizedIncomingBubble(for: resolvedWallpaper, flavour: self)
        let incomingFill = harmonized?.fill ?? Color(hex: p.incomingBubble)
        let incomingHighlightedFill = harmonized?.highlightedFill ?? Color(hex: p.elevatedSurface)
        let incomingStroke = harmonized?.stroke
        let incomingBgHex = incomingFill.rgbHex
        // A dark-mode photo bubble uses 0x1F1F23 at 88% alpha, which composites to ~0x3A3A3D over white photo areas.
        var incomingTextBackgrounds = [incomingBgHex]
        if isDark, case .photo = resolvedWallpaper.kind {
            incomingTextBackgrounds.append(NewDesignWallpaperCatalog.darkPhotoWorstCaseBubbleHex)
        }
        let extraAuthorBg = harmonized == nil ? [] : incomingTextBackgrounds

        let accentBase = isDark ? pair.bright : pair.deep
        let accentHex = NewDesignThemeCatalog.ensureMinimumContrast(
            accentBase, against: [p.canvas, p.surface], minRatio: 4.5, isDark: isDark)
        let incomingAccentHex = NewDesignThemeCatalog.ensureMinimumContrast(
            accentBase, against: incomingTextBackgrounds, minRatio: 4.5, isDark: isDark)
        let incomingSecondaryHex = NewDesignThemeCatalog.ensureMinimumContrast(
            p.secondaryText, against: incomingTextBackgrounds, minRatio: 4.5, isDark: isDark)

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
                outgoingFill: accentFillColor,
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

    /// Neutral Digues chrome tinted solely with the user's accent pair so chat wallpapers stay scoped to conversations.
    static func appChromeTheme(
        flavour: NewDesignThemeFlavour,
        accentPair: NewDesignAccentPair
    ) -> DiguesTheme {
        let plainWallpaper = NewDesignWallpaperCatalog.palette(
            forId: NewDesignWallpaperCatalog.noneId, flavour: flavour, accentDeep: accentPair.deep)
        return flavour.theme(accentPair: accentPair, wallpaper: plainWallpaper)
    }

    static func appChromeTheme(
        isDark: Bool,
        accentPair: NewDesignAccentPair
    ) -> DiguesTheme {
        appChromeTheme(flavour: isDark ? .dark : .light, accentPair: accentPair)
    }
}

enum NewDesignThemeCatalog {
    nonisolated static let solidAccents: [NewDesignAccentOption] = [
        .init(id: "magenta", deep: 0xA9309A, bright: 0xE070CE, name: "Magenta"),
        .init(id: "blue", deep: 0x2459D6, bright: 0x6FA3FF, name: "Blue"),
        .init(id: "teal", deep: 0x076C80, bright: 0x3CC4DA, name: "Teal"),
        .init(id: "green", deep: 0x187252, bright: 0x45CB99, name: "Green"),
        .init(id: "amber", deep: 0xA34A08, bright: 0xF7A83E, name: "Amber"),
        .init(id: "rose", deep: 0xC4183F, bright: 0xFF7D98, name: "Rose"),
        .init(id: "purple", deep: 0x7C3FC4, bright: 0xC39BFF, name: "Purple"),
        .init(id: "indigo", deep: 0x5A52C8, bright: 0xA29DFF, name: "Indigo"),
    ]

    nonisolated static let accents: [NewDesignAccentOption] = solidAccents

    nonisolated static let defaultAccentOption: NewDesignAccentOption = solidAccents[0]
    nonisolated static let defaultAccentPair: NewDesignAccentPair = defaultAccentOption.pair
    nonisolated static let rawGroupAuthorPalette: [UInt32] = [0xE05A4F, 0xD97706, 0x16A34A, 0x0D9488, 0x2563EB, 0x9333EA]

    nonisolated static func accentOption(id: String?) -> NewDesignAccentOption? {
        guard let id else { return nil }
        return accents.first { $0.id == id }
    }

    nonisolated static func matchingAccentId(forLegacyHex hex: UInt32) -> String? {
        solidAccents.first(where: { $0.deep == hex || $0.bright == hex })?.id
    }

    nonisolated static func classicAccentId(forHex hex: UInt32) -> String? {
        switch hex {
        case 0x007AFF, 0x3E88F7: "blue"
        case 0x156370, 0x88CFC2: "teal"
        case 0x3B6048, 0x7FC08F: "green"
        case 0x914630, 0xECB982: "amber"
        case 0xC2456F, 0xF08DB4: "rose"
        case 0x694D87, 0xB3B7FE: "purple"
        case 0x4E5966, 0xD3D9E4: "indigo"
        default: nil
        }
    }

    nonisolated static func migratedAccentId(fromLegacyId id: String) -> String? {
        if accents.contains(where: { $0.id == id }) {
            return id
        }
        return switch id {
        // Retired bubble gradient preset IDs
        case "gradient-plum", "gradient-synthwave": "purple"
        case "gradient-slate": "blue"
        case "gradient-ocean": "teal"
        case "gradient-sage": "green"
        case "gradient-graphite": "indigo"
        case "gradient-rose": "rose"
        case "gradient-terracotta", "gradient-sand": "amber"
        // Earlier feat/new-design-v2 and Classic AccentChoice names
        case "cyan": "teal"
        case "lavender", "graphite": "indigo"
        case "violet": "purple"
        case "orange", "yellow", "terracotta": "amber"
        case "lime", "mint": "green"
        case "pink": "magenta"
        case "monokai", "cyberpunk": "rose"
        // Retired 22-color palette names
        case "Ultramarine", "Blue", "Sea", "Midnight": "blue"
        case "Crimson", "Infrared": "rose"
        case "Vermilion", "Ember", "Tangerine", "Burlap": "amber"
        case "Forest", "Wintergreen", "Basil": "green"
        case "Teal", "Lagoon": "teal"
        case "Indigo", "Steel": "indigo"
        case "Violet", "Sublime", "Fluorescent": "purple"
        case "Plum", "Taupe": "magenta"
        default: nil
        }
    }

    nonisolated static func averageRGB(_ hexes: [UInt32]) -> UInt32 {
        guard !hexes.isEmpty else { return defaultAccentPair.deep }
        var r = 0.0
        var g = 0.0
        var b = 0.0
        for hex in hexes {
            r += Double((hex >> 16) & 0xFF)
            g += Double((hex >> 8) & 0xFF)
            b += Double(hex & 0xFF)
        }
        let count = Double(hexes.count)
        let ri = UInt32(min(max((r / count).rounded(), 0), 255))
        let gi = UInt32(min(max((g / count).rounded(), 0), 255))
        let bi = UInt32(min(max((b / count).rounded(), 0), 255))
        return (ri << 16) | (gi << 8) | bi
    }

    nonisolated static func colorDistanceSquared(_ a: UInt32, _ b: UInt32) -> Int {
        let dr = Int((a >> 16) & 0xFF) - Int((b >> 16) & 0xFF)
        let dg = Int((a >> 8) & 0xFF) - Int((b >> 8) & 0xFF)
        let db = Int(a & 0xFF) - Int(b & 0xFF)
        return dr * dr + dg * dg + db * db
    }

    nonisolated static func defaultAccentId(forLegacyFamily rawFamily: String, includeDiguesDefault: Bool) -> String? {
        switch rawFamily {
        case "tokyoNight": "blue"
        case "catppuccin": "purple"
        case "gruvbox": "amber"
        case "monokai", "cyberpunk": "rose"
        case "digues": includeDiguesDefault ? defaultAccentOption.id : nil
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

        // Lift very dark chromatic hues (like deep violet/blue) so the bubble stays visible on the black dark canvas `#000000`.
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
            wcagContrastRatio(hex, 0x161618) >= 5.0 && wcagContrastRatio(hex, 0x262628) >= 4.5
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
                bright = ensureMinimumContrast(maxBright, against: [0x161618], minRatio: 5.0, isDark: true)
                bright = ensureMinimumContrast(bright, against: [0x262628], minRatio: 4.5, isDark: true)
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
