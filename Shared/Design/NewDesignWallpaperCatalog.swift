import Foundation
import SwiftUI

struct NewDesignWallpaperPreset: Identifiable, Sendable {
    enum Style: String, Hashable, Sendable {
        case none
        case grainGradient
        case smoothGradient
        case solidTint
    }

    let id: String
    let name: LocalizedStringResource
    let isAdaptive: Bool
    let style: Style
    let lightColors: [UInt32]
    let darkColors: [UInt32]
    let defaultAccentId: String?

    init(
        id: String,
        name: LocalizedStringResource,
        isAdaptive: Bool,
        style: Style,
        lightColors: [UInt32] = [],
        darkColors: [UInt32] = [],
        defaultAccentId: String? = nil
    ) {
        self.id = id
        self.name = name
        self.isAdaptive = isAdaptive
        self.style = style
        self.lightColors = lightColors
        self.darkColors = darkColors
        self.defaultAccentId = defaultAccentId
    }

    func colors(isDark: Bool) -> [UInt32] {
        isDark ? darkColors : lightColors
    }
}

enum NewDesignWallpaperCatalog {
    static let noneId = "none"
    static let themeGrainId = "theme-grain"
    static let themeSmoothId = "theme-smooth"
    static let themeSolidId = "theme-solid"
    static let grainPatternId = "modern-grain"
    /// 0x1F1F23 at 88% alpha composited over a white photo area.
    nonisolated static let darkPhotoWorstCaseBubbleHex: UInt32 = 0x3A3A3D

    static let all: [NewDesignWallpaperPreset] = [
        .init(id: themeGrainId, name: "Grain", isAdaptive: true, style: .grainGradient),
        .init(id: themeSmoothId, name: "Smooth", isAdaptive: true, style: .smoothGradient),
        .init(id: themeSolidId, name: "Solid", isAdaptive: true, style: .solidTint),
        .init(id: noneId, name: "None", isAdaptive: true, style: .none),
        .init(
            id: "plum-dust", name: "Plum", isAdaptive: false, style: .grainGradient,
            lightColors: [0xE5D4F5, 0xCEB4EB], darkColors: [0x281D36, 0x16101F],
            defaultAccentId: "purple"),
        .init(
            id: "cobalt-slate", name: "Slate", isAdaptive: false, style: .grainGradient,
            lightColors: [0xD2E2FA, 0xB4CEF4], darkColors: [0x1B2742, 0x0F1729],
            defaultAccentId: "blue"),
        .init(
            id: "ocean-mist", name: "Ocean", isAdaptive: false, style: .grainGradient,
            lightColors: [0xCBEBF0, 0xB2DDE5], darkColors: [0x152E35, 0x0C1C21],
            defaultAccentId: "teal"),
        .init(
            id: "sage-dust", name: "Sage", isAdaptive: false, style: .grainGradient,
            lightColors: [0xCCE5D7, 0xAED4BF], darkColors: [0x1D2F27, 0x111D18],
            defaultAccentId: "green"),
        .init(
            id: "graphite-chrome", name: "Graphite", isAdaptive: false, style: .grainGradient,
            lightColors: [0xDFE2EA, 0xC6CBD8], darkColors: [0x292C34, 0x141519],
            defaultAccentId: "indigo"),
        .init(
            id: "synthwave-dusk", name: "Synthwave", isAdaptive: false, style: .grainGradient,
            lightColors: [0xDECFF7, 0xB3DCE4], darkColors: [0x2C1B4A, 0x0C2430],
            defaultAccentId: "purple"),
        .init(
            id: "rose-dust", name: "Rose", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF4D2DC, 0xE6B5C4], darkColors: [0x351E28, 0x1E1117],
            defaultAccentId: "rose"),
        .init(
            id: "terracotta-dust", name: "Terracotta", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF5D3C7, 0xE8B6A5], darkColors: [0x38201B, 0x201210],
            defaultAccentId: "amber"),
        .init(
            id: "warm-sand", name: "Sand", isAdaptive: false, style: .grainGradient,
            lightColors: [0xEFE0C6, 0xDEC7A2], darkColors: [0x2B241B, 0x1A1610],
            defaultAccentId: "amber"),
        .init(
            id: "ochre-dust", name: "Ochre", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF5E3B3, 0xE7CC8A], darkColors: [0x362B16, 0x1E180C],
            defaultAccentId: "amber"),
    ]

    static let adaptive: [NewDesignWallpaperPreset] = all.filter(\.isAdaptive)
    static let themes: [NewDesignWallpaperPreset] = all.filter { !$0.isAdaptive }

    private static let byId: [String: NewDesignWallpaperPreset] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    nonisolated static func canonicalId(_ id: String) -> String {
        switch id {
        case "neon-cyan", "sky", "ceruleanGradient": "ocean-mist"
        case "midnight-neon", "lavender", "shocking", "violet", "eggplant", "tropicalGradient": "plum-dust"
        case "blush": "rose-dust"
        case "copper", "bisqueGradient": "terracotta-dust"
        case "zorba": "warm-sand"
        case "envy", "eden", "aquamarineGradient": "sage-dust"
        case "wildBlueYonder", "blueGradient": "cobalt-slate"
        case "gray", "woodsmokeGradient": "graphite-chrome"
        case "starshipGradient": "ochre-dust"
        case "coralGradient", "roseGradient": "synthwave-dusk"
        default: id
        }
    }

    nonisolated static func isKnownPresetId(_ id: String) -> Bool {
        byId[canonicalId(id)] != nil
    }

    nonisolated static func nearestFixedWallpaperId(to hex: UInt32) -> String {
        let fixed = all.filter { !$0.isAdaptive }
        var bestId = "warm-sand"
        var bestDistance = Int.max
        for preset in fixed {
            for palette in [preset.lightColors, preset.darkColors] where !palette.isEmpty {
                let distance = NewDesignThemeCatalog.colorDistanceSquared(hex, NewDesignThemeCatalog.averageRGB(palette))
                if distance < bestDistance {
                    bestDistance = distance
                    bestId = preset.id
                }
            }
        }
        return bestId
    }

    nonisolated static func nearestFixedWallpaperId(toAverageOf colors: [UInt32]) -> String {
        nearestFixedWallpaperId(to: NewDesignThemeCatalog.averageRGB(colors))
    }

    static func preset(id: String) -> NewDesignWallpaperPreset? {
        byId[canonicalId(id)]
    }

    static func defaultAccentId(for choice: NewDesignWallpaperChoice?) -> String? {
        guard case .preset(let id) = choice else { return nil }
        return preset(id: id)?.defaultAccentId
    }

    static func defaultWallpaperId(for flavour: NewDesignThemeFlavour) -> String {
        themeGrainId
    }

    static func palette(
        forId id: String?,
        flavour: NewDesignThemeFlavour,
        accentDeep: UInt32? = nil
    ) -> DiguesTheme.WallpaperPalette {
        let resolvedId = canonicalId(id ?? defaultWallpaperId(for: flavour))
        let chosen = preset(id: resolvedId) ?? byId[noneId]!
        return palette(for: chosen, flavour: flavour, accentDeep: accentDeep)
    }

    static func palette(
        for preset: NewDesignWallpaperPreset,
        flavour: NewDesignThemeFlavour,
        accentDeep: UInt32? = nil
    ) -> DiguesTheme.WallpaperPalette {
        let p = flavour.palette
        let effectiveAccent = accentDeep ?? NewDesignThemeCatalog.defaultAccentPair.deep
        // Soften saturated accents toward the flavour's surface so wallpapers stay calmer than incoming bubbles.
        let mutedPigment = NewDesignThemeCatalog.mixRGB(
            effectiveAccent,
            with: flavour.isDark ? p.surface : p.canvas,
            amount: flavour.isDark ? 0.58 : 0.45
        )
        switch preset.style {
        case .none:
            let color = Color(hex: p.canvas)
            return .init(kind: .solid, baseBackground: color, meshColors: [color], patternIntensity: 0, patternId: "")
        case .grainGradient:
            let colors: [UInt32]
            let intensity: Double
            if preset.isAdaptive {
                if flavour.isDark {
                    let top = NewDesignThemeCatalog.mixRGB(p.canvas, with: mutedPigment, amount: 0.56)
                    let bottom = NewDesignThemeCatalog.mixRGB(p.canvas, with: mutedPigment, amount: 0.28)
                    colors = [top, bottom]
                    intensity = 0.085
                } else {
                    colors = lightPetalMeshColors(forAccentDeep: effectiveAccent)
                    intensity = 0
                }
            } else {
                colors = preset.colors(isDark: flavour.isDark)
                intensity = flavour.isDark ? 0.085 : 0.032
            }
            return .init(
                kind: .gradient,
                baseBackground: Color(hex: colors.last ?? p.canvas),
                meshColors: colors.map { Color(hex: $0) },
                patternIntensity: intensity,
                patternId: grainPatternId)
        case .smoothGradient:
            if flavour.isDark {
                let c0 = NewDesignThemeCatalog.mixRGB(p.canvas, with: mutedPigment, amount: 0.62)
                let c1 = NewDesignThemeCatalog.mixRGB(p.canvas, with: mutedPigment, amount: 0.26)
                let c2 = NewDesignThemeCatalog.mixRGB(p.surface, with: mutedPigment, amount: 0.52)
                let c3 = NewDesignThemeCatalog.mixRGB(p.canvas, with: mutedPigment, amount: 0.34)
                return .init(
                    kind: .gradient, baseBackground: Color(hex: c3),
                    meshColors: [c0, c1, c2, c3].map { Color(hex: $0) }, patternIntensity: 0, patternId: "")
            } else {
                let c0 = NewDesignThemeCatalog.mixRGB(p.canvas, with: effectiveAccent, amount: 0.18)
                let c1 = NewDesignThemeCatalog.mixRGB(p.canvas, with: effectiveAccent, amount: 0.28)
                let c2 = NewDesignThemeCatalog.mixRGB(p.canvas, with: effectiveAccent, amount: 0.24)
                let c3 = NewDesignThemeCatalog.mixRGB(p.canvas, with: effectiveAccent, amount: 0.36)
                return .init(
                    kind: .gradient, baseBackground: Color(hex: c3),
                    meshColors: [c0, c1, c2, c3].map { Color(hex: $0) }, patternIntensity: 0, patternId: "")
            }
        case .solidTint:
            let hex =
                flavour.isDark
                ? NewDesignThemeCatalog.mixRGB(p.canvas, with: mutedPigment, amount: 0.46)
                : NewDesignThemeCatalog.mixRGB(p.canvas, with: effectiveAccent, amount: 0.26)
            let color = Color(hex: hex)
            return .init(kind: .solid, baseBackground: color, meshColors: [color], patternIntensity: 0, patternId: "")
        }
    }

    private static func lightPetalMeshColors(forAccentDeep accentDeep: UInt32) -> [UInt32] {
        // Constant-luminance (L* ~84.5-84.8) diagonal 4-color mesh so Light Mode has rich color with zero vertical fade.
        switch accentDeep {
        case 0xA9309A:  // Magenta (default Petal Mesh)
            return [0xE3CDDA, 0xD3D1E6, 0xEBCDC9, 0xDBCFDF]
        case 0x2459D6:  // Blue
            return [0xCCD9EC, 0xC6DFEB, 0xD5D3EB, 0xCFD8EA]
        case 0x076C80:  // Teal
            return [0xC4DFE2, 0xC8E1D6, 0xCADCE8, 0xC7DFE0]
        case 0x187252:  // Green
            return [0xC8E0D4, 0xD5DEC8, 0xC4DFDE, 0xCCDFD4]
        case 0xA34A08:  // Amber
            return [0xEAD4C2, 0xECE0C2, 0xEBCFC8, 0xEAD6C4]
        case 0xC4183F:  // Rose
            return [0xECCCD4, 0xEBD2C8, 0xE4CDE2, 0xE9CED6]
        case 0x7C3FC4:  // Purple
            return [0xDBD0EA, 0xCFD5EC, 0xE5CEE2, 0xD8D1E8]
        case 0x5A52C8:  // Indigo
            return [0xD2D3EC, 0xCADAEA, 0xDCD0E9, 0xD4D5EB]
        default:
            let base = NewDesignThemeCatalog.mixRGB(0xFFFFFF, with: accentDeep, amount: 0.24)
            let cool = NewDesignThemeCatalog.mixRGB(base, with: 0xD3D1E6, amount: 0.35)
            let warm = NewDesignThemeCatalog.mixRGB(base, with: 0xEBCDC9, amount: 0.35)
            let mid = NewDesignThemeCatalog.mixRGB(cool, with: warm, amount: 0.50)
            return [base, cool, warm, mid]
        }
    }

    static func harmonizedIncomingBubble(
        for wallpaper: DiguesTheme.WallpaperPalette,
        flavour: NewDesignThemeFlavour
    ) -> (fill: Color, highlightedFill: Color, stroke: Color?)? {
        let p = flavour.palette
        let isPlainCanvas = wallpaper.kind == .solid && wallpaper.baseBackground.rgbHex == p.canvas
        guard !isPlainCanvas else { return nil }
        if !flavour.isDark {
            return (fill: Color(hex: 0xFFFFFF), highlightedFill: Color(hex: 0xF2F2F7), stroke: Color.black.opacity(0.06))
        }
        if case .photo = wallpaper.kind {
            return (
                fill: Color(hex: 0x1F1F23, alpha: 0.88),
                highlightedFill: Color(hex: 0x2C2C32, alpha: 0.92),
                stroke: Color.white.opacity(0.10)
            )
        }
        let topHex = wallpaper.meshColors.first?.rgbHex ?? wallpaper.baseBackground.rgbHex
        let bottomHex = wallpaper.baseBackground.rgbHex
        let brightestHex =
            NewDesignThemeCatalog.relativeLuminance(topHex) >= NewDesignThemeCatalog.relativeLuminance(bottomHex)
            ? topHex : bottomHex
        let fillHex = NewDesignThemeCatalog.mixRGB(brightestHex, with: 0xFFFFFF, amount: 0.13)
        let highlightedHex = NewDesignThemeCatalog.mixRGB(fillHex, with: 0xFFFFFF, amount: 0.10)
        return (fill: Color(hex: fillHex), highlightedFill: Color(hex: highlightedHex), stroke: Color.white.opacity(0.08))
    }
}
