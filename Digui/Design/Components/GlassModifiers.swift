import SwiftUI

/// Liquid Glass material variants (UI spec §0.2).
public enum DiguiGlassVariant: Sendable, Hashable {
    /// Regular adaptive glass with subtle theme panel tint (tab bar, nav capsules, composer pills).
    case panel
    /// Pure untinted `.regular` Liquid Glass.
    case untinted
    /// Clear Liquid Glass for overlays and translucent controls over bright wallpapers/media.
    case clear
    /// Regular Liquid Glass with a custom tint color (e.g., primary accent CTA pills).
    case tinted(Color)
}

private struct DiguiGlassModifier<S: Shape>: ViewModifier {
    @Environment(\.diguiTheme) private var theme

    let variant: DiguiGlassVariant
    let shape: S
    let interactive: Bool

    func body(content: Content) -> some View {
        content.glassEffect(resolvedGlass, in: shape)
    }

    private var resolvedGlass: Glass {
        let base: Glass
        switch variant {
        case .panel:
            base = .regular.tint(theme.chrome.glassPanelTint)
        case .untinted:
            base = .regular
        case .clear:
            base = .clear.tint(theme.chrome.glassClearTint)
        case .tinted(let color):
            base = .regular.tint(color)
        }
        return interactive ? base.interactive() : base
    }
}

public extension View {
    /// Applies Digui's Liquid Glass material in a custom `Shape`.
    func diguiGlass<S: Shape>(
        _ variant: DiguiGlassVariant = .panel,
        in shape: S,
        interactive: Bool = false
    ) -> some View {
        modifier(DiguiGlassModifier(variant: variant, shape: shape, interactive: interactive))
    }

    /// Applies Digui's Liquid Glass material in a full `Capsule`.
    func diguiGlassPill(
        _ variant: DiguiGlassVariant = .panel,
        interactive: Bool = false
    ) -> some View {
        diguiGlass(variant, in: Capsule(), interactive: interactive)
    }

    /// Applies Digui's Liquid Glass material in a `Circle`.
    func diguiGlassCircle(
        _ variant: DiguiGlassVariant = .panel,
        interactive: Bool = false
    ) -> some View {
        diguiGlass(variant, in: Circle(), interactive: interactive)
    }

    /// Applies Digui's Liquid Glass material in a continuous rounded rectangle.
    func diguiGlassCard(
        _ variant: DiguiGlassVariant = .panel,
        cornerRadius: CGFloat = DiguiMetrics.List.insetGroupedCardRadius,
        interactive: Bool = false
    ) -> some View {
        diguiGlass(
            variant,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            interactive: interactive
        )
    }
}

// MARK: - Previews

private struct GlassModifiersPreviewContent: View {
    @Environment(\.diguiTheme) private var theme

    var body: some View {
        ZStack {
            ChatWallpaperView()

            VStack(spacing: 20) {
                GlassEffectContainer(spacing: DiguiMetrics.Composer.elementGap) {
                    HStack(spacing: DiguiMetrics.Composer.elementGap) {
                        Image(systemName: "paperclip")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                            .frame(
                                width: DiguiMetrics.Composer.buttonSize,
                                height: DiguiMetrics.Composer.buttonSize
                            )
                            .diguiGlassCircle(.panel, interactive: true)

                        Text(verbatim: "Message")
                            .font(DiguiTypography.composerInput())
                            .foregroundStyle(theme.composer.placeholderText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .frame(height: DiguiMetrics.Composer.rowHeight)
                            .diguiGlassPill(.panel)

                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(theme.composer.sendButtonIcon)
                            .frame(
                                width: DiguiMetrics.Composer.buttonSize,
                                height: DiguiMetrics.Composer.buttonSize
                            )
                            .diguiGlassCircle(.tinted(theme.composer.sendButtonBackground), interactive: true)
                    }
                }

                Text(verbatim: "Local messages from this device")
                    .font(DiguiTypography.navSubtitle)
                    .foregroundStyle(theme.chrome.navBarPrimaryText)
                    .padding(.horizontal, 18)
                    .frame(height: DiguiMetrics.Composer.readOnlyBarHeight)
                    .diguiGlassPill(.clear)

                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "Glass Card")
                        .font(DiguiTypography.chatListTitle)
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                    Text(verbatim: "Continuous 26pt radius over chat wallpaper.")
                        .font(DiguiTypography.chatListPreview)
                        .foregroundStyle(theme.chrome.navBarSecondaryText)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .diguiGlassCard(.panel)
            }
            .padding(16)
        }
    }
}

#Preview("Light") {
    GlassModifiersPreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    GlassModifiersPreviewContent()
        .preferredColorScheme(.dark)
}
