import Foundation

/// The app's icons: the primary one and the alternates listed in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard = "Default"
    case aqua = "Aqua"
    case sunset = "Sunset"
    case mono = "Mono"
    case light = "Light"
    case black = "Black"
    case ocean = "Ocean"
    case forest = "Forest"
    case dusk = "Dusk"
    case aurora = "Aurora"
    case ink = "Ink"
    case rainbow = "Rainbow"
    case pixel = "Pixel"
    case neon = "Neon"
    case minai = "Minai"

    var id: Self { self }
    /// What iOS calls the icon; nil is the primary one.
    var alternateName: String? { self == .standard ? nil : "AppIcon\(rawValue)" }
    /// An ordinary image set: icon sets can't be loaded as images.
    var previewName: String { "AppIconPreview\(rawValue)" }

    var title: LocalizedStringResource {
        switch self {
        case .standard: LocalizedStringResource("Default", comment: "App icon name")
        case .aqua: LocalizedStringResource("Aqua", comment: "App icon name")
        case .sunset: LocalizedStringResource("Sunset", comment: "App icon name")
        case .dusk: LocalizedStringResource("Dusk", comment: "App icon name")
        case .aurora: LocalizedStringResource("Aurora", comment: "App icon name")
        case .ink: LocalizedStringResource("Ink", comment: "App icon name")
        case .forest: LocalizedStringResource("Forest", comment: "App icon name")
        case .ocean: LocalizedStringResource("Ocean", comment: "App icon name")
        case .light: LocalizedStringResource("Light", comment: "App icon name")
        case .black: LocalizedStringResource("Black", comment: "App icon name")
        case .mono: LocalizedStringResource("Mono", comment: "App icon name")
        case .rainbow: LocalizedStringResource("Rainbow", comment: "App icon name")
        case .pixel: LocalizedStringResource("Pixel", comment: "App icon name")
        case .neon: LocalizedStringResource("Neon", comment: "App icon name")
        case .minai: LocalizedStringResource("Minai", comment: "App icon name: the mascot, a sprite from Catalan folklore")
        }
    }
}
