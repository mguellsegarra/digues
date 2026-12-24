import SwiftUI

/// Full-width accent button used for onboarding's main action; dims while disabled.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DiguesTypography.primaryButton)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
            .background(
                theme.accentFill,
                in: RoundedRectangle(
                    cornerRadius: DiguesMetrics.Onboarding.primaryButtonRadius,
                    style: .continuous)
            )
            .opacity(isEnabled ? 1 : 0.5)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}
