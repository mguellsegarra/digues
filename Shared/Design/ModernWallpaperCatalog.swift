import Foundation
import SwiftUI

struct ModernWallpaperPreset: Identifiable, Hashable, Sendable {
    enum Style: String, Hashable, Sendable {
        case none
        case grainGradient
        case smoothGradient
        case solidTint
    }

    let id: String
    let localizedName: String
    let isAdaptive: Bool
    let style: Style
    let lightColors: [UInt32]
    let darkColors: [UInt32]
    let suggestedAccent: UInt32?
    let suggestedSecondary: UInt32?

    init(
        id: String,
        localizedName: String,
        isAdaptive: Bool,
        style: Style,
        lightColors: [UInt32],
        darkColors: [UInt32],
        suggestedAccent: UInt32? = nil,
        suggestedSecondary: UInt32? = nil
    ) {
        self.id = id
        self.localizedName = localizedName
        self.isAdaptive = isAdaptive
        self.style = style
        self.lightColors = lightColors
        self.darkColors = darkColors
        self.suggestedAccent = suggestedAccent
        self.suggestedSecondary = suggestedSecondary
    }

    var name: String { localizedName }

    func colors(isDark: Bool) -> [UInt32] {
        isDark ? darkColors : lightColors
    }
}

enum ModernWallpaperCatalog {
    /// Sentinel id indicating the user explicitly chose a plain solid canvas (no wallpaper).
    static let noneId = "none"
    static let themeGrainId = "theme-grain"
    static let themeSmoothId = "theme-smooth"
    static let themeSolidId = "theme-solid"

    static var all: [ModernWallpaperPreset] {
        [
            .init(
                id: noneId,
                localizedName: String(localized: "None"),
                isAdaptive: true,
                style: .none,
                lightColors: [],
                darkColors: []),
            .init(
                id: themeGrainId,
                localizedName: String(localized: "Grain"),
                isAdaptive: true,
                style: .grainGradient,
                lightColors: [],
                darkColors: []),
            .init(
                id: themeSmoothId,
                localizedName: String(localized: "Smooth"),
                isAdaptive: true,
                style: .smoothGradient,
                lightColors: [],
                darkColors: []),
            .init(
                id: themeSolidId,
                localizedName: String(localized: "Solid"),
                isAdaptive: true,
                style: .solidTint,
                lightColors: [],
                darkColors: []),
            .init(
                id: "warm-sand",
                localizedName: String(localized: "Sand"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xF5ECDC, 0xE6D7BC],
                darkColors: [0x2B241B, 0x1A1610],
                suggestedAccent: 0x8F616A,
                suggestedSecondary: 0x6F6A58),
            .init(
                id: "ochre-dust",
                localizedName: String(localized: "Ochre"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xFBF1D4, 0xEEDBA8],
                darkColors: [0x362B16, 0x1E180C],
                suggestedAccent: 0xC73F0A,
                suggestedSecondary: 0x8F4B08),
            .init(
                id: "terracotta-dust",
                localizedName: String(localized: "Terracotta"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xFAE8E2, 0xEED0C5],
                darkColors: [0x38201B, 0x201210],
                suggestedAccent: 0xC73F0A,
                suggestedSecondary: 0xAA2244),
            .init(
                id: "rose-dust",
                localizedName: String(localized: "Rose"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xF9E9EE, 0xEED3DC],
                darkColors: [0x351E28, 0x1E1117],
                suggestedAccent: 0xCF163E,
                suggestedSecondary: 0xAA377A),
            .init(
                id: "plum-dust",
                localizedName: String(localized: "Plum"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xF0E8F9, 0xDFD0F0],
                darkColors: [0x281D36, 0x16101F],
                suggestedAccent: 0x9932C8,
                suggestedSecondary: 0x6058CA),
            .init(
                id: "cobalt-slate",
                localizedName: String(localized: "Slate"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xE8F0FC, 0xD3E1F8],
                darkColors: [0x1B2742, 0x0F1729],
                suggestedAccent: 0x2C6BED,
                suggestedSecondary: 0x0552F0),
            .init(
                id: "ocean-mist",
                localizedName: String(localized: "Ocean"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xE4F3F5, 0xCCE6EA],
                darkColors: [0x152E35, 0x0C1C21],
                suggestedAccent: 0x077D92,
                suggestedSecondary: 0x336BA3),
            .init(
                id: "sage-dust",
                localizedName: String(localized: "Sage"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xE7F3EC, 0xD3E8DC],
                darkColors: [0x1D2F27, 0x111D18],
                suggestedAccent: 0x1D8663,
                suggestedSecondary: 0x3B7845),
            .init(
                id: "midnight-neon",
                localizedName: String(localized: "Midnight"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xF6E6F1, 0xDDD6F2],
                darkColors: [0x341A40, 0x110C24],
                suggestedAccent: 0x6058CA,
                suggestedSecondary: 0x9932C8),
            .init(
                id: "neon-cyan",
                localizedName: String(localized: "Neon"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xDFF5F7, 0xD2E2F4],
                darkColors: [0x0D2F3B, 0x0A1426],
                suggestedAccent: 0x077D92,
                suggestedSecondary: 0x2C6BED),
            .init(
                id: "graphite-chrome",
                localizedName: String(localized: "Graphite"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xF1F2F6, 0xD9DDE6],
                darkColors: [0x292C34, 0x141519],
                suggestedAccent: 0x71717F,
                suggestedSecondary: 0x336BA3),
            .init(
                id: "synthwave-dusk",
                localizedName: String(localized: "Synthwave"),
                isAdaptive: false,
                style: .grainGradient,
                lightColors: [0xECE4FA, 0xD3EDEF],
                darkColors: [0x2C1B4A, 0x0C2430],
                suggestedAccent: 0xA62BC4,
                suggestedSecondary: 0x077D92),
        ]
    }

    static func preset(id: String) -> ModernWallpaperPreset? {
        all.first { $0.id == id }
    }

    static func palette(
        forId id: String?,
        flavour: ModernThemeFlavour,
        accentRGB: UInt32? = nil,
        grainScale: Double = 0.65
    ) -> DiguesTheme.WallpaperPalette {
        let resolvedId = id ?? themeGrainId
        let chosen = preset(id: resolvedId) ?? preset(id: themeGrainId)!
        return palette(for: chosen, flavour: flavour, accentRGB: accentRGB, grainScale: grainScale)
    }

    static func palette(
        for preset: ModernWallpaperPreset,
        flavour: ModernThemeFlavour,
        accentRGB: UInt32? = nil,
        grainScale: Double = 0.65
    ) -> DiguesTheme.WallpaperPalette {
        let p = flavour.resolvedPalette(accentRGB: accentRGB)
        let effectiveAccent = flavour.resolvedAccentHex(accentRGB: accentRGB)
        // Soften saturated accents toward the flavour's surface so wallpapers stay calm and never brighter than incoming bubbles.
        let mutedPigment = ModernThemeCatalog.mixRGB(
            effectiveAccent,
            with: flavour.isDark ? p.surface : p.canvas,
            amount: flavour.isDark ? 0.58 : 0.45
        )
        switch preset.style {
        case .none:
            let color = Color(hex: p.canvas)
            return DiguesTheme.WallpaperPalette(
                kind: .solid,
                baseBackground: color,
                meshColors: [color],
                patternIntensity: 0,
                patternId: "")
        case .grainGradient:
            let colors: [UInt32]
            let intensity: Double
            if preset.isAdaptive {
                let top = ModernThemeCatalog.mixRGB(
                    p.canvas,
                    with: mutedPigment,
                    amount: flavour.isOLED ? 0.16 : (flavour.isDark ? 0.24 : 0.14)
                )
                let bottom =
                    flavour.isOLED
                    ? p.canvas
                    : ModernThemeCatalog.mixRGB(
                        p.canvas,
                        with: flavour.isDark ? 0x000000 : p.surface,
                        amount: flavour.isDark ? 0.20 : 0.45
                    )
                colors = [top, bottom]
                intensity = flavour.isOLED ? 0.05 : (flavour.isDark ? 0.075 : 0.055)
            } else {
                colors = preset.colors(isDark: flavour.isDark)
                intensity = flavour.isDark ? 0.075 : 0.055
            }
            let scale = grainScale.isFinite ? min(max(grainScale, 0), 1) / 0.65 : 1.0
            return DiguesTheme.WallpaperPalette(
                kind: .gradient,
                baseBackground: Color(hex: colors.last ?? p.canvas),
                meshColors: colors.map { Color(hex: $0) },
                patternIntensity: intensity * scale,
                patternId: "modern-grain")
        case .smoothGradient:
            let deepAnchor =
                flavour.isOLED
                ? p.canvas
                : ModernThemeCatalog.mixRGB(
                    p.canvas,
                    with: flavour.isDark ? 0x000000 : p.surface,
                    amount: flavour.isDark ? 0.16 : 0.40
                )
            let c0 = ModernThemeCatalog.mixRGB(
                p.canvas,
                with: mutedPigment,
                amount: flavour.isOLED ? 0.20 : (flavour.isDark ? 0.30 : 0.18)
            )
            let c1 = deepAnchor
            let c2 = ModernThemeCatalog.mixRGB(
                p.canvas,
                with: ModernThemeCatalog.mixRGB(p.elevatedSurface, with: mutedPigment, amount: 0.35),
                amount: flavour.isOLED ? 0.22 : (flavour.isDark ? 0.34 : 0.24)
            )
            let c3 = ModernThemeCatalog.mixRGB(
                deepAnchor,
                with: mutedPigment,
                amount: flavour.isOLED ? 0.10 : (flavour.isDark ? 0.14 : 0.08)
            )
            return DiguesTheme.WallpaperPalette(
                kind: .gradient,
                baseBackground: Color(hex: c3),
                meshColors: [c0, c1, c2, c3].map { Color(hex: $0) },
                patternIntensity: 0,
                patternId: "")
        case .solidTint:
            let hex =
                preset.isAdaptive
                ? ModernThemeCatalog.mixRGB(
                    p.canvas,
                    with: mutedPigment,
                    amount: flavour.isOLED ? 0.16 : (flavour.isDark ? 0.22 : 0.14)
                )
                : (preset.colors(isDark: flavour.isDark).first ?? p.canvas)
            let color = Color(hex: hex)
            return DiguesTheme.WallpaperPalette(
                kind: .solid,
                baseBackground: color,
                meshColors: [color],
                patternIntensity: 0,
                patternId: "")
        }
    }

    /// Derives an incoming bubble fill/stroke that harmonizes with any active wallpaper so bubbles never look
    /// muddy, mismatched in hue, or sunken below the wallpaper in Dark/OLED/Light modes.
    static func harmonizedIncomingBubble(
        for wallpaper: DiguesTheme.WallpaperPalette,
        flavour: ModernThemeFlavour,
        accentRGB: UInt32? = nil
    ) -> (fill: Color, highlightedFill: Color, stroke: Color?)? {
        let p = flavour.resolvedPalette(accentRGB: accentRGB)
        let isPlainCanvas =
            wallpaper.kind == .solid && wallpaper.baseBackground.rgbHex == p.canvas
        guard !isPlainCanvas else { return nil }
        if !flavour.isDark {
            let stroke =
                p.bordered
                ? Color(hex: p.border)
                : Color.black.opacity(0.08)
            return (
                fill: Color(hex: 0xFFFFFF),
                highlightedFill: Color(hex: 0xF2F2F7),
                stroke: stroke
            )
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
            ModernThemeCatalog.relativeLuminance(topHex) >= ModernThemeCatalog.relativeLuminance(bottomHex)
            ? topHex : bottomHex
        let fillHex = ModernThemeCatalog.mixRGB(brightestHex, with: 0xFFFFFF, amount: 0.13)
        let highlightedHex = ModernThemeCatalog.mixRGB(fillHex, with: 0xFFFFFF, amount: 0.10)
        let stroke =
            p.bordered
            ? Color(hex: p.border)
            : Color.white.opacity(0.08)
        return (
            fill: Color(hex: fillHex),
            highlightedFill: Color(hex: highlightedHex),
            stroke: stroke
        )
    }
}
