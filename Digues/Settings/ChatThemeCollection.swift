import SwiftUI

/// The first tile always brings back the user's original presets, including their wallpaper and accent.
struct ChatThemeChoice: Identifiable {
    let id: String
    let name: LocalizedStringResource
    let emoji: String
    var pattern: String?
    var accent: UInt32 = 0
    var gradient: [UInt32] = []

    static let home = Self(id: "home", name: "Home", emoji: "🏠")
    static let builtIns: [Self] = [
        home,
        .init(id: "spring", name: "Spring", emoji: "🐥", pattern: "botanical", accent: 0x4DCB58, gradient: [0x18842E, 0x779329]),
        .init(id: "snow", name: "Snow", emoji: "☃️", pattern: "ocean", accent: 0x49ADCC, gradient: [0x418CBD, 0x24878D]),
        .init(id: "gem", name: "Gem", emoji: "💎", pattern: "space", accent: 0x9E86E9, gradient: [0x4568AC, 0xC75AB3]),
        .init(id: "studio", name: "Studio", emoji: "🧑‍🏫", pattern: "geometric", accent: 0x5CB6AB, gradient: [0x287967, 0x4E95A3]),
        .init(
            id: "tulip", name: "Tulip", emoji: "🌷", pattern: "mediterranean", accent: 0xEE935D, gradient: [0xD16455, 0xDF9D36]),
        .init(id: "heart", name: "Heart", emoji: "💜", pattern: "cats", accent: 0xCE82C8, gradient: [0xA04D98, 0xAE557F]),
        .init(id: "forest", name: "Forest", emoji: "🎄", pattern: "travel", accent: 0xDCA054, gradient: [0xAD5427, 0xD89E2D]),
        .init(
            id: "arcade", name: "Arcade", emoji: "🎮", pattern: "music", accent: 0xA58AF7,
            gradient: [0x4498B4, 0x8B56B3, 0xED6F57]),
    ]

    func apply(to theme: inout DiguesTheme) {
        guard let pattern else { return }
        let tint = Color(hex: accent)
        let ink = theme.isDark ? tint : tint.mix(with: .black, by: 0.30)
        theme.applyAccent(ink)
        let shades = gradient.map { Color(hex: $0) }
        let mesh = [shades.first ?? tint, tint, shades.last ?? tint, tint]
        theme.wallpaper = .init(
            kind: .meshWithPattern, baseBackground: theme.isDark ? .black : .white,
            meshColors: theme.isDark ? mesh : mesh.map { $0.mix(with: .white, by: 0.74) },
            patternIntensity: theme.isDark ? -0.46 : 0.56, patternId: pattern)
        if theme.isDark {
            theme.bubbles.incomingFill = Color(hex: 0x181A17).mix(with: tint, by: 0.07).opacity(0.94)
        }
        let lightText = theme.bubbles.outgoingText == Color(hex: 0xFFFFFF)
        theme.bubbles.outgoingFillColors = lightText ? shades : shades.map { $0.mix(with: .white, by: 0.77) }
        theme.bubbles.outgoingHighlightedFill = theme.bubbles.outgoingFill.mix(with: ink, by: 0.3)
    }
}

struct SavedChatTheme: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    let base: String
}

extension AppearanceSettings {
    var currentStyleID: String { selectedStyle ?? ChatThemeChoice.home.id }

    func baseStyle(for id: String) -> ChatThemeChoice {
        let base = savedStyles?.first { $0.id == id }?.base ?? id
        return ChatThemeChoice.builtIns.first { $0.id == base } ?? .home
    }

    /// Keep pre-existing keys for Home. Each other style remembers its own light and dark edits.
    func themeKey(_ preset: DiguesThemePreset) -> String {
        currentStyleID == ChatThemeChoice.home.id ? preset.rawValue : "\(currentStyleID)/\(preset.rawValue)"
    }

    mutating func selectStyle(_ id: String) {
        selectedStyle = id == ChatThemeChoice.home.id ? nil : id
    }

    mutating func saveStyle(named name: String, basedOn original: AppearanceSettings? = nil) {
        let source = original ?? self
        let style = SavedChatTheme(id: UUID().uuidString, name: name, base: source.baseStyle(for: source.currentStyleID).id)
        for preset in DiguesThemePreset.allCases {
            let from = source.themeKey(preset)
            let to = "\(style.id)/\(preset.rawValue)"
            accents[to] = source.accents[from]
            backgrounds[to] = source.backgrounds[from]
            if let bubble = source.messageColors?[from] {
                if messageColors == nil { messageColors = [:] }
                messageColors?[to] = bubble
            }
        }
        savedStyles = (savedStyles ?? []) + [style]
        selectStyle(style.id)
    }

    mutating func removeStyle(_ style: SavedChatTheme) {
        for preset in DiguesThemePreset.allCases {
            let key = "\(style.id)/\(preset.rawValue)"
            accents[key] = nil
            backgrounds[key] = nil
            messageColors?[key] = nil
        }
        savedStyles?.removeAll { $0.id == style.id }
        if currentStyleID == style.id { selectedStyle = nil }
    }
}
