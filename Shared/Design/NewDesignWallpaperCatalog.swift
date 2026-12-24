// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
import Foundation
import SwiftUI

struct NewDesignWallpaperPreset: Identifiable, Hashable, Sendable {
    let id: String
    let lightColors: [UInt32]
    let darkColors: [UInt32]
    let angleRadians: Double
    let defaultChatColorId: String

    init(
        id: String,
        lightColor: UInt32,
        darkColor: UInt32,
        defaultChatColor: NewDesignPaletteColor
    ) {
        self.id = id
        self.lightColors = [lightColor]
        self.darkColors = [darkColor]
        self.angleRadians = 0
        self.defaultChatColorId = defaultChatColor.rawValue
    }

    init(
        id: String,
        lightColors: [UInt32],
        darkColors: [UInt32],
        angleDegrees: Double,
        defaultChatColor: NewDesignPaletteColor
    ) {
        self.id = id
        self.lightColors = lightColors
        self.darkColors = darkColors
        self.angleRadians = ColorOrGradientSetting.parseAngleDegreesFromSpec(angleDegrees)
        self.defaultChatColorId = defaultChatColor.rawValue
    }

    var isGradient: Bool { lightColors.count > 1 }

    func colorSetting(useDark: Bool) -> ColorOrGradientSetting {
        let colors = useDark ? darkColors : lightColors
        if colors.count >= 2 {
            return .gradient(color1: colors[0], color2: colors[1], angleRadians: angleRadians)
        }
        return .solidColor(colors[0])
    }
}

enum NewDesignWallpaperCatalog {
    /// 0x1F1F23 at 88% alpha composited over a white photo area.
    nonisolated static let darkPhotoWorstCaseBubbleHex: UInt32 = 0x3A3A3D

    static let all: [NewDesignWallpaperPreset] = [
        // 12 Solid wallpapers
        .init(id: "blush", lightColor: 0xE26983, darkColor: 0xA7203D, defaultChatColor: .crimson),
        .init(id: "copper", lightColor: 0xDF9171, darkColor: 0x8E3310, defaultChatColor: .vermilion),
        .init(id: "zorba", lightColor: 0x9E9887, darkColor: 0x534F41, defaultChatColor: .burlap),
        .init(id: "envy", lightColor: 0x89AE8F, darkColor: 0x36543B, defaultChatColor: .forest),
        .init(id: "sky", lightColor: 0x32C7E2, darkColor: 0x045867, defaultChatColor: .teal),
        .init(id: "wildBlueYonder", lightColor: 0x7C99B6, darkColor: 0x2C4D6D, defaultChatColor: .blue),
        .init(id: "lavender", lightColor: 0xC988E7, darkColor: 0x6D1D90, defaultChatColor: .violet),
        .init(id: "shocking", lightColor: 0xE297C3, darkColor: 0x772254, defaultChatColor: .plum),
        .init(id: "gray", lightColor: 0xA2A2AA, darkColor: 0x4F4F59, defaultChatColor: .steel),
        .init(id: "eden", lightColor: 0x146148, darkColor: 0x135841, defaultChatColor: .wintergreen),
        .init(id: "violet", lightColor: 0x403B91, darkColor: 0x3B3786, defaultChatColor: .indigo),
        .init(id: "eggplant", lightColor: 0x624249, darkColor: 0x583C41, defaultChatColor: .taupe),
        // 9 Gradient wallpapers
        .init(
            id: "starshipGradient", lightColors: [0xF3DC47, 0xE44040], darkColors: [0xE6CA0F, 0x971111],
            angleDegrees: 168, defaultChatColor: .ember),
        .init(
            id: "woodsmokeGradient", lightColors: [0x434356, 0xA5A5B6], darkColors: [0x121217, 0x535365],
            angleDegrees: 180, defaultChatColor: .midnight),
        .init(
            id: "coralGradient", lightColors: [0xF53844, 0x42378F], darkColors: [0xB6202A, 0x362D76],
            angleDegrees: 192, defaultChatColor: .infrared),
        .init(
            id: "ceruleanGradient", lightColors: [0x0093E9, 0x80D0C7], darkColors: [0x006199, 0x3FAB9F],
            angleDegrees: 180, defaultChatColor: .lagoon),
        .init(
            id: "roseGradient", lightColors: [0xED82E6, 0x3753E6], darkColors: [0xAF0EA4, 0x142790],
            angleDegrees: 192, defaultChatColor: .fluorescent),
        .init(
            id: "aquamarineGradient", lightColors: [0x65CDAC, 0x0A995A], darkColors: [0x236C54, 0x065632],
            angleDegrees: 180, defaultChatColor: .basil),
        .init(
            id: "tropicalGradient", lightColors: [0xD8E1FA, 0xD6A4B5], darkColors: [0x8AA1E0, 0xB65D7B],
            angleDegrees: 180, defaultChatColor: .sublime),
        .init(
            id: "blueGradient", lightColors: [0xD8EBFD, 0x9DCCFB], darkColors: [0xA0C4E9, 0x478ACD],
            angleDegrees: 180, defaultChatColor: .sea),
        .init(
            id: "bisqueGradient", lightColors: [0xFFE5C2, 0xFCAC92], darkColors: [0xEAC28A, 0xBB6144],
            angleDegrees: 192, defaultChatColor: .tangerine),
    ]

    private static let byId: [String: NewDesignWallpaperPreset] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    nonisolated static func canonicalId(_ id: String) -> String? {
        if byId[id] != nil { return id }
        return switch id {
        case "warm-sand": "zorba"
        case "ochre-dust": "copper"
        case "terracotta-dust": "bisqueGradient"
        case "rose-dust": "blush"
        case "plum-dust", "midnight-neon": "lavender"
        case "cobalt-slate": "blueGradient"
        case "ocean-mist", "neon-cyan": "ceruleanGradient"
        case "sage-dust": "aquamarineGradient"
        case "graphite-chrome": "woodsmokeGradient"
        case "synthwave-dusk": "roseGradient"
        default: nil
        }
    }

    static func preset(id: String) -> NewDesignWallpaperPreset? {
        guard let resolved = canonicalId(id) else { return nil }
        return byId[resolved]
    }

    static func defaultChatColor(for choice: NewDesignWallpaperChoice?) -> ColorOrGradientSetting? {
        guard case .preset(let id) = choice,
            let preset = preset(id: id),
            let color = NewDesignPaletteColor(rawValue: preset.defaultChatColorId)
        else { return nil }
        return color.colorSetting
    }

    static func plainPalette(for flavour: NewDesignThemeFlavour) -> DiguesTheme.WallpaperPalette {
        let color = Color(hex: flavour.palette.canvas)
        return .init(
            kind: .solid,
            baseBackground: color,
            meshColors: [color],
            patternIntensity: 0,
            patternId: "",
            gradientAngle: 0,
            hasCustomWallpaper: false)
    }

    static func palette(
        for preset: NewDesignWallpaperPreset,
        flavour: NewDesignThemeFlavour,
        dimInDarkMode: Bool
    ) -> DiguesTheme.WallpaperPalette {
        let useDark = flavour.isDark && dimInDarkMode
        let colors = useDark ? preset.darkColors : preset.lightColors
        if colors.count >= 2 {
            return .init(
                kind: .gradient,
                baseBackground: Color(hex: colors[1]),
                meshColors: colors.map { Color(hex: $0) },
                patternIntensity: 0,
                patternId: "",
                gradientAngle: preset.angleRadians,
                hasCustomWallpaper: true)
        }
        let solid = Color(hex: colors[0])
        return .init(
            kind: .solid,
            baseBackground: solid,
            meshColors: [solid],
            patternIntensity: 0,
            patternId: "",
            gradientAngle: 0,
            hasCustomWallpaper: true)
    }
}
