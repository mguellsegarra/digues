import Foundation
import SwiftUI

struct NewDesignWallpaperPreset: Identifiable, Sendable {
    enum Style: String, Hashable, Sendable {
        case none
        case pureBlack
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
    static let pureBlackId = "pure-black"
    static let themeGrainId = "theme-grain"
    static let themeSmoothId = "theme-smooth"
    static let themeSolidId = "theme-solid"
    static let grainPatternId = "modern-grain"
    /// 0x1F1F23 at 88% alpha composited over a white photo area.
    nonisolated static let darkPhotoWorstCaseBubbleHex: UInt32 = 0x3A3A3D

    static let all: [NewDesignWallpaperPreset] = [
        .init(id: noneId, name: "Default", isAdaptive: true, style: .none),
        .init(id: themeGrainId, name: "Grain", isAdaptive: true, style: .grainGradient),
        .init(id: themeSmoothId, name: "Smooth", isAdaptive: true, style: .smoothGradient),
        .init(id: themeSolidId, name: "Solid", isAdaptive: true, style: .solidTint),
        .init(id: pureBlackId, name: "Pure Black", isAdaptive: true, style: .pureBlack),
        .init(
            id: "plum-dust", name: "Plum", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF0E8F9, 0xDFD0F0], darkColors: [0x281D36, 0x16101F],
            defaultAccentId: "gradient-plum"),
        .init(
            id: "cobalt-slate", name: "Slate", isAdaptive: false, style: .grainGradient,
            lightColors: [0xE8F0FC, 0xD3E1F8], darkColors: [0x1B2742, 0x0F1729],
            defaultAccentId: "gradient-slate"),
        .init(
            id: "ocean-mist", name: "Ocean", isAdaptive: false, style: .grainGradient,
            lightColors: [0xE4F3F5, 0xCCE6EA], darkColors: [0x152E35, 0x0C1C21],
            defaultAccentId: "gradient-ocean"),
        .init(
            id: "sage-dust", name: "Sage", isAdaptive: false, style: .grainGradient,
            lightColors: [0xE7F3EC, 0xD3E8DC], darkColors: [0x1D2F27, 0x111D18],
            defaultAccentId: "gradient-sage"),
        .init(
            id: "graphite-chrome", name: "Graphite", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF1F2F6, 0xD9DDE6], darkColors: [0x292C34, 0x141519],
            defaultAccentId: "gradient-graphite"),
        .init(
            id: "synthwave-dusk", name: "Synthwave", isAdaptive: false, style: .grainGradient,
            lightColors: [0xECE4FA, 0xD3EDEF], darkColors: [0x2C1B4A, 0x0C2430],
            defaultAccentId: "gradient-synthwave"),
        .init(
            id: "rose-dust", name: "Rose", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF9E9EE, 0xEED3DC], darkColors: [0x351E28, 0x1E1117],
            defaultAccentId: "gradient-rose"),
        .init(
            id: "terracotta-dust", name: "Terracotta", isAdaptive: false, style: .grainGradient,
            lightColors: [0xFAE8E2, 0xEED0C5], darkColors: [0x38201B, 0x201210],
            defaultAccentId: "gradient-terracotta"),
        .init(
            id: "warm-sand", name: "Sand", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF5ECDC, 0xE6D7BC], darkColors: [0x2B241B, 0x1A1610],
            defaultAccentId: "gradient-sand"),
        .init(
            id: "ochre-dust", name: "Ochre", isAdaptive: false, style: .grainGradient,
            lightColors: [0xFBF1D4, 0xEEDBA8], darkColors: [0x362B16, 0x1E180C],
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
        noneId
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
        case .pureBlack:
            let color = Color(hex: 0x000000)
            return .init(kind: .solid, baseBackground: color, meshColors: [color], patternIntensity: 0, patternId: "")
        case .grainGradient:
            let colors: [UInt32]
            let intensity: Double
            if preset.isAdaptive {
                let top = NewDesignThemeCatalog.mixRGB(
                    p.canvas, with: mutedPigment, amount: flavour.isDark ? 0.24 : 0.14)
                let bottom = NewDesignThemeCatalog.mixRGB(
                    p.canvas, with: flavour.isDark ? 0x000000 : p.surface, amount: flavour.isDark ? 0.20 : 0.45)
                colors = [top, bottom]
                intensity = flavour.isDark ? 0.075 : 0.055
            } else {
                colors = preset.colors(isDark: flavour.isDark)
                intensity = flavour.isDark ? 0.075 : 0.055
            }
            return .init(
                kind: .gradient,
                baseBackground: Color(hex: colors.last ?? p.canvas),
                meshColors: colors.map { Color(hex: $0) },
                patternIntensity: intensity,
                patternId: grainPatternId)
        case .smoothGradient:
            let deepAnchor = NewDesignThemeCatalog.mixRGB(
                p.canvas, with: flavour.isDark ? 0x000000 : p.surface, amount: flavour.isDark ? 0.16 : 0.40)
            let c0 = NewDesignThemeCatalog.mixRGB(
                p.canvas, with: mutedPigment, amount: flavour.isDark ? 0.30 : 0.18)
            let c1 = deepAnchor
            let c2 = NewDesignThemeCatalog.mixRGB(
                p.canvas,
                with: NewDesignThemeCatalog.mixRGB(p.elevatedSurface, with: mutedPigment, amount: 0.35),
                amount: flavour.isDark ? 0.34 : 0.24)
            let c3 = NewDesignThemeCatalog.mixRGB(
                deepAnchor, with: mutedPigment, amount: flavour.isDark ? 0.14 : 0.08)
            return .init(
                kind: .gradient, baseBackground: Color(hex: c3),
                meshColors: [c0, c1, c2, c3].map { Color(hex: $0) }, patternIntensity: 0, patternId: "")
        case .solidTint:
            let hex = NewDesignThemeCatalog.mixRGB(
                p.canvas, with: mutedPigment, amount: flavour.isDark ? 0.22 : 0.14)
            let color = Color(hex: hex)
            return .init(kind: .solid, baseBackground: color, meshColors: [color], patternIntensity: 0, patternId: "")
        }
    }

    static func harmonizedIncomingBubble(
        for wallpaper: DiguesTheme.WallpaperPalette,
        flavour: NewDesignThemeFlavour
    ) -> (fill: Color, highlightedFill: Color, stroke: Color?)? {
        let p = flavour.palette
        let plainHex = flavour.isDark ? 0x000000 : p.canvas
        let isPlainCanvas =
            wallpaper.kind == .solid
            && (wallpaper.baseBackground.rgbHex == p.canvas || wallpaper.baseBackground.rgbHex == plainHex)
        guard !isPlainCanvas else { return nil }
        if !flavour.isDark {
            return (fill: Color(hex: 0xFFFFFF), highlightedFill: Color(hex: 0xF2F2F7), stroke: Color.black.opacity(0.08))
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
