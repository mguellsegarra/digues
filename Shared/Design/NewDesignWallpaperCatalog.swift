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

    init(
        id: String,
        name: LocalizedStringResource,
        isAdaptive: Bool,
        style: Style,
        lightColors: [UInt32] = [],
        darkColors: [UInt32] = []
    ) {
        self.id = id
        self.name = name
        self.isAdaptive = isAdaptive
        self.style = style
        self.lightColors = lightColors
        self.darkColors = darkColors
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

    static let all: [NewDesignWallpaperPreset] = [
        .init(id: noneId, name: "None", isAdaptive: true, style: .none),
        .init(id: themeGrainId, name: "Grain", isAdaptive: true, style: .grainGradient),
        .init(id: themeSmoothId, name: "Smooth", isAdaptive: true, style: .smoothGradient),
        .init(id: themeSolidId, name: "Solid", isAdaptive: true, style: .solidTint),
        .init(
            id: "warm-sand", name: "Sand", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF5ECDC, 0xE6D7BC], darkColors: [0x2B241B, 0x1A1610]),
        .init(
            id: "ochre-dust", name: "Ochre", isAdaptive: false, style: .grainGradient,
            lightColors: [0xFBF1D4, 0xEEDBA8], darkColors: [0x362B16, 0x1E180C]),
        .init(
            id: "terracotta-dust", name: "Terracotta", isAdaptive: false, style: .grainGradient,
            lightColors: [0xFAE8E2, 0xEED0C5], darkColors: [0x38201B, 0x201210]),
        .init(
            id: "rose-dust", name: "Rose", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF9E9EE, 0xEED3DC], darkColors: [0x351E28, 0x1E1117]),
        .init(
            id: "plum-dust", name: "Plum", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF0E8F9, 0xDFD0F0], darkColors: [0x281D36, 0x16101F]),
        .init(
            id: "cobalt-slate", name: "Slate", isAdaptive: false, style: .grainGradient,
            lightColors: [0xE8F0FC, 0xD3E1F8], darkColors: [0x1B2742, 0x0F1729]),
        .init(
            id: "ocean-mist", name: "Ocean", isAdaptive: false, style: .grainGradient,
            lightColors: [0xE4F3F5, 0xCCE6EA], darkColors: [0x152E35, 0x0C1C21]),
        .init(
            id: "sage-dust", name: "Sage", isAdaptive: false, style: .grainGradient,
            lightColors: [0xE7F3EC, 0xD3E8DC], darkColors: [0x1D2F27, 0x111D18]),
        .init(
            id: "midnight-neon", name: "Midnight", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF6E6F1, 0xDDD6F2], darkColors: [0x341A40, 0x110C24]),
        .init(
            id: "neon-cyan", name: "Neon", isAdaptive: false, style: .grainGradient,
            lightColors: [0xDFF5F7, 0xD2E2F4], darkColors: [0x0D2F3B, 0x0A1426]),
        .init(
            id: "graphite-chrome", name: "Graphite", isAdaptive: false, style: .grainGradient,
            lightColors: [0xF1F2F6, 0xD9DDE6], darkColors: [0x292C34, 0x141519]),
        .init(
            id: "synthwave-dusk", name: "Synthwave", isAdaptive: false, style: .grainGradient,
            lightColors: [0xECE4FA, 0xD3EDEF], darkColors: [0x2C1B4A, 0x0C2430]),
    ]

    private static let byId: [String: NewDesignWallpaperPreset] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func preset(id: String) -> NewDesignWallpaperPreset? {
        byId[id]
    }

    static func isFixedPreset(_ id: String?) -> Bool {
        guard let id, let chosen = preset(id: id) else { return false }
        return !chosen.isAdaptive
    }

    static func defaultWallpaperId(for flavour: NewDesignThemeFlavour) -> String {
        flavour.isOLED ? noneId : flavour.family.defaultWallpaperId
    }

    static func palette(
        forId id: String?,
        flavour: NewDesignThemeFlavour,
        accentDeep: UInt32? = nil
    ) -> DiguesTheme.WallpaperPalette {
        let resolvedId = id ?? defaultWallpaperId(for: flavour)
        let chosen = preset(id: resolvedId) ?? byId[themeGrainId]!
        return palette(for: chosen, flavour: flavour, accentDeep: accentDeep)
    }

    static func palette(
        for preset: NewDesignWallpaperPreset,
        flavour: NewDesignThemeFlavour,
        accentDeep: UInt32? = nil
    ) -> DiguesTheme.WallpaperPalette {
        let p = flavour.palette
        let effectiveAccent = accentDeep ?? flavour.family.defaultAccentPair.deep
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
                let top = NewDesignThemeCatalog.mixRGB(
                    p.canvas, with: mutedPigment, amount: flavour.isOLED ? 0.16 : (flavour.isDark ? 0.24 : 0.14))
                let bottom =
                    flavour.isOLED
                    ? p.canvas
                    : NewDesignThemeCatalog.mixRGB(
                        p.canvas, with: flavour.isDark ? 0x000000 : p.surface, amount: flavour.isDark ? 0.20 : 0.45)
                colors = [top, bottom]
                intensity = flavour.isOLED ? 0.05 : (flavour.isDark ? 0.075 : 0.055)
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
            let deepAnchor =
                flavour.isOLED
                ? p.canvas
                : NewDesignThemeCatalog.mixRGB(
                    p.canvas, with: flavour.isDark ? 0x000000 : p.surface, amount: flavour.isDark ? 0.16 : 0.40)
            let c0 = NewDesignThemeCatalog.mixRGB(
                p.canvas, with: mutedPigment, amount: flavour.isOLED ? 0.20 : (flavour.isDark ? 0.30 : 0.18))
            let c1 = deepAnchor
            let c2 = NewDesignThemeCatalog.mixRGB(
                p.canvas,
                with: NewDesignThemeCatalog.mixRGB(p.elevatedSurface, with: mutedPigment, amount: 0.35),
                amount: flavour.isOLED ? 0.22 : (flavour.isDark ? 0.34 : 0.24))
            let c3 = NewDesignThemeCatalog.mixRGB(
                deepAnchor, with: mutedPigment, amount: flavour.isOLED ? 0.10 : (flavour.isDark ? 0.14 : 0.08))
            return .init(
                kind: .gradient, baseBackground: Color(hex: c3),
                meshColors: [c0, c1, c2, c3].map { Color(hex: $0) }, patternIntensity: 0, patternId: "")
        case .solidTint:
            let hex =
                preset.isAdaptive
                ? NewDesignThemeCatalog.mixRGB(
                    p.canvas, with: mutedPigment, amount: flavour.isOLED ? 0.16 : (flavour.isDark ? 0.22 : 0.14))
                : (preset.colors(isDark: flavour.isDark).first ?? p.canvas)
            let color = Color(hex: hex)
            return .init(kind: .solid, baseBackground: color, meshColors: [color], patternIntensity: 0, patternId: "")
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
