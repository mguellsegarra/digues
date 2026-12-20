import Foundation

/// The app's icons: the primary one and the alternates listed in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case standard = "Default"
    case purple = "Purple"
    case aqua = "Aqua"
    case sunset = "Sunset"
    case ocean = "Ocean"
    case black = "Black"
    case aquaDark = "AquaDark"
    case sunsetDark = "SunsetDark"
    case oceanDark = "OceanDark"
    case light = "Light"
    case mono = "Mono"
    case neonPink = "NeonPink"
    case neonMint = "NeonMint"
    case terminal = "Terminal"
    case aero = "Aero"
    case gold = "Gold"
    case goldDark = "GoldDark"

    var id: Self { self }
    /// What iOS calls the icon; nil is the primary one.
    var alternateName: String? { self == .standard ? nil : "AppIcon\(rawValue)" }
    /// An ordinary image set: icon sets can't be loaded as images.
    var previewName: String { "AppIconPreview\(rawValue)" }

    var title: LocalizedStringResource {
        switch self {
        case .standard: LocalizedStringResource("Default", comment: "App icon name")
        case .purple: LocalizedStringResource("Purple", comment: "App icon name")
        case .aqua: LocalizedStringResource("Aqua", comment: "App icon name")
        case .sunset: LocalizedStringResource("Sunset", comment: "App icon name")
        case .ocean: LocalizedStringResource("Ocean", comment: "App icon name")
        case .black: LocalizedStringResource("Black", comment: "App icon name")
        case .aquaDark: LocalizedStringResource("Aqua Dark", comment: "App icon name")
        case .sunsetDark: LocalizedStringResource("Sunset Dark", comment: "App icon name")
        case .oceanDark: LocalizedStringResource("Ocean Dark", comment: "App icon name")
        case .light: LocalizedStringResource("Light", comment: "App icon name")
        case .mono: LocalizedStringResource("Mono", comment: "App icon name")
        case .neonPink: LocalizedStringResource("Neon Pink", comment: "App icon name")
        case .neonMint: LocalizedStringResource("Neon Mint", comment: "App icon name")
        case .terminal: LocalizedStringResource("Terminal", comment: "App icon name")
        case .aero: LocalizedStringResource("Aero", comment: "App icon name")
        case .gold: LocalizedStringResource("Gold", comment: "App icon name")
        case .goldDark: LocalizedStringResource("Gold Dark", comment: "App icon name")
        }
    }
}
