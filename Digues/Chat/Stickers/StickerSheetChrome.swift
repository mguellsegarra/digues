import SwiftUI

/// The sticker sheets' bottom action: a capsule that never turns see-through. A disabled primary gets an opaque muted
/// fill, and a busy one keeps the accent with a spinner beside its title.
struct StickerActionButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case secondary
    }

    var kind: Kind = .primary
    var isBusy = false
    @Environment(\.diguesTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        styled(
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView().controlSize(.small).tint(.white)
                }
                configuration.label
            }
            .font(DiguesTypography.primaryButton)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
            .contentShape(Capsule())
        )
        .scaleEffect(configuration.isPressed ? 0.98 : 1)
        .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }

    @ViewBuilder private func styled(_ content: some View) -> some View {
        switch kind {
        case .primary:
            let muted = !isEnabled && !isBusy
            content
                .foregroundStyle(.white.opacity(muted ? 0.75 : 1))
                .background(muted ? mutedAccent : theme.accentFill, in: Capsule())
        case .secondary:
            content
                .foregroundStyle(theme.list.primaryText)
                .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    /// The accent pushed toward the sheet's surface, opaque so nothing behind shows through.
    private var mutedAccent: Color {
        theme.accent.mix(with: colorScheme == .dark ? Color(white: 0.18) : Color(white: 0.90), by: 0.62)
    }
}

extension View {
    /// The sticker sheets' bottom bar; the grid scrolls under it and fades out at the system's soft edge.
    func stickerSheetFooter(@ViewBuilder _ content: () -> some View) -> some View {
        safeAreaBar(edge: .bottom, spacing: 0) {
            content().padding(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
        }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
    }
}
