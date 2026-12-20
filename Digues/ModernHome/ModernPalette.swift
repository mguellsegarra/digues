import CoreText
import SwiftUI
import UIKit

/// Dynamic theme palette and typography for the Modern Home display mode,
/// backed by `ModernThemeCatalog` and the active `AppearanceStore`.
@MainActor enum ModernPalette {
    private static weak var boundStore: AppearanceStore?

    static func bind(_ store: AppearanceStore) {
        boundStore = store
    }

    static var currentAppearance: ModernAppearance {
        boundStore?.settings.resolvedModern ?? ModernAppearance()
    }

    static var currentLayout: ModernLayout {
        boundStore?.settings.resolvedLayout ?? ModernLayout()
    }

    static var isMonospacedBordered: Bool {
        currentAppearance.family == .terminal
    }

    static let background = dynamic { $0.canvas }
    static let surface = dynamic { $0.surface }
    static let elevatedBackground = dynamic { $0.elevatedSurface }
    static let elevatedSurface = elevatedBackground
    static let primaryText = dynamic { $0.primaryText }
    static let secondaryText = dynamic { $0.secondaryText }
    static let tertiaryText = dynamic { $0.tertiaryText }
    static let hairline = dynamic { $0.border }

    static let pillInactiveBackground = dynamic { $0.surface }
    static let pillActiveBackground = dynamic { $0.primaryText }
    static let pillActiveText = dynamic { $0.canvas }
    static let pillInactiveText = dynamic { $0.secondaryText }
    static let mutedBadgeBackground = dynamic { $0.elevatedSurface }

    static let accentColor = UIColor { traits in
        let appearance = MainActor.assumeIsolated { currentAppearance }
        let flavour = appearance.resolvedFlavour(systemIsDark: traits.userInterfaceStyle == .dark)
        let hex = flavour.resolvedAccentHex(accentRGB: appearance.accentIndex == nil ? nil : appearance.resolvedAccentRGB)
        return uiColor(hex)
    }

    static let accentOnColor = UIColor { traits in
        let appearance = MainActor.assumeIsolated { currentAppearance }
        let flavour = appearance.resolvedFlavour(systemIsDark: traits.userInterfaceStyle == .dark)
        let hex = flavour.resolvedAccentHex(accentRGB: appearance.accentIndex == nil ? nil : appearance.resolvedAccentRGB)
        let whiteContrast = ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, hex)
        let blackContrast = ModernThemeCatalog.wcagContrastRatio(0x000000, hex)
        return whiteContrast >= blackContrast ? .white : .black
    }

    static let selectionHighlight = UIColor { traits in
        let flavour = MainActor.assumeIsolated {
            currentAppearance.resolvedFlavour(systemIsDark: traits.userInterfaceStyle == .dark)
        }
        return uiColor(flavour.palette.elevatedSurface, alpha: 0.65)
    }

    static let glassTint = UIColor { traits in
        let flavour = MainActor.assumeIsolated {
            currentAppearance.resolvedFlavour(systemIsDark: traits.userInterfaceStyle == .dark)
        }
        return uiColor(flavour.palette.surface, alpha: flavour.isDark ? 0.55 : 0.65)
    }

    private static func dynamic(_ keyPath: @escaping @Sendable (ModernFlavourPalette) -> UInt32) -> UIColor {
        UIColor { traits in
            let flavour = MainActor.assumeIsolated {
                currentAppearance.resolvedFlavour(systemIsDark: traits.userInterfaceStyle == .dark)
            }
            return uiColor(keyPath(flavour.palette))
        }
    }

    private nonisolated static func uiColor(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// Registers the bundled Inter variable font once and returns Dynamic Type-scaled UIFonts
/// honoring `ModernAppearance.resolvedFont`.
enum ModernFont {
    private static let registerInterOnce: Void = {
        guard let url = Bundle.main.url(forResource: "Inter-Variable", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    enum Weight: Sendable {
        case regular, medium, semibold, bold

        var postScriptName: String {
            switch self {
            case .regular: "Inter-Regular"
            case .medium: "Inter-Regular_Medium"
            case .semibold: "Inter-Regular_SemiBold"
            case .bold: "Inter-Regular_Bold"
            }
        }

        var systemWeight: UIFont.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            }
        }

        init(_ weight: UIFont.Weight) {
            if weight.rawValue >= UIFont.Weight.bold.rawValue {
                self = .bold
            } else if weight.rawValue >= UIFont.Weight.semibold.rawValue {
                self = .semibold
            } else if weight.rawValue >= UIFont.Weight.medium.rawValue {
                self = .medium
            } else {
                self = .regular
            }
        }
    }

    nonisolated static func registerIfNeeded() {
        _ = registerInterOnce
    }

    nonisolated static func uiFont(
        size: CGFloat,
        weight: UIFont.Weight = .regular,
        family: ModernFontFamily,
        italic: Bool = false,
        monospacedDigit: Bool = false
    ) -> UIFont {
        var base: UIFont
        switch family {
        case .inter:
            registerIfNeeded()
            base =
                UIFont(name: Weight(weight).postScriptName, size: size)
                ?? UIFont.systemFont(ofSize: size, weight: weight)
        case .system:
            base = UIFont.systemFont(ofSize: size, weight: weight)
        case .rounded:
            let system = UIFont.systemFont(ofSize: size, weight: weight)
            if let descriptor = system.fontDescriptor.withDesign(.rounded) {
                base = UIFont(descriptor: descriptor, size: size)
            } else {
                base = system
            }
        case .monospaced:
            base = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        }
        if italic {
            let traits = base.fontDescriptor.symbolicTraits.union(.traitItalic)
            if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
                base = UIFont(descriptor: descriptor, size: size)
            } else {
                let oblique = CGAffineTransform(a: 1, b: 0, c: 0.18, d: 1, tx: 0, ty: 0)
                base = UIFont(descriptor: base.fontDescriptor.withMatrix(oblique), size: size)
            }
        }
        if monospacedDigit, family != .monospaced {
            base = withMonospacedDigits(base, size: size)
        }
        return base
    }

    nonisolated static func withMonospacedDigits(_ font: UIFont, size: CGFloat) -> UIFont {
        let descriptor = font.fontDescriptor.addingAttributes([
            .featureSettings: [
                [
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]
            ]
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    @MainActor static func font(
        size: CGFloat,
        weight: Weight = .regular,
        traits: UITraitCollection? = nil,
        tabularDigits: Bool = false
    ) -> UIFont {
        let scaled = traits.map { DiguesTypography.scaled(size, compatibleWith: $0) } ?? size
        let family = ModernPalette.currentAppearance.resolvedFont
        return uiFont(
            size: scaled, weight: weight.systemWeight, family: family, monospacedDigit: tabularDigits)
    }
}
