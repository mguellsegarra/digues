import SwiftUI

// MARK: - Environment Integration

private enum DiguesThemeConfiguration: Sendable, Hashable {
    case adaptive(light: DiguesTheme, dark: DiguesTheme)
    case fixed(DiguesTheme)
}

extension EnvironmentValues {
    @Entry var diguesDesignMode: DesignMode = .classic
}

private extension EnvironmentValues {
    @Entry var diguesThemeConfiguration: DiguesThemeConfiguration = .adaptive(light: .classic, dark: .night)
}

public extension EnvironmentValues {
    /// Active theme. Automatically follows `colorScheme` (`.classic` in light, `.night` in dark)
    /// unless explicitly overridden via `.environment(\.diguesTheme, ...)` or `.diguesTheme(...)`.
    var diguesTheme: DiguesTheme {
        get {
            switch diguesThemeConfiguration {
            case .adaptive(let light, let dark):
                colorScheme == .dark ? dark : light
            case .fixed(let theme):
                theme
            }
        }
        set {
            diguesThemeConfiguration = .fixed(newValue)
        }
    }
}

public extension View {
    /// Pins a specific `DiguesTheme` for this subtree.
    func diguesTheme(_ theme: DiguesTheme) -> some View {
        environment(\.diguesTheme, theme)
    }

    /// Configures a light/dark pair that automatically tracks the system `colorScheme`.
    func diguesTheme(light: DiguesTheme, dark: DiguesTheme) -> some View {
        environment(\.diguesThemeConfiguration, .adaptive(light: light, dark: dark))
    }
}
