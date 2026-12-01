import SwiftUI

/// Full-width accent button used for onboarding's main action; dims while disabled.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.diguiTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DiguiTypography.primaryButton)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: DiguiMetrics.Onboarding.primaryButtonHeight)
            .background(
                theme.accent,
                in: RoundedRectangle(
                    cornerRadius: DiguiMetrics.Onboarding.primaryButtonRadius,
                    style: .continuous)
            )
            .opacity(isEnabled ? 1 : 0.5)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}
