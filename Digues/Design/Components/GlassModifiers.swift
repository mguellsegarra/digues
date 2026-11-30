import SwiftUI

/// Liquid Glass material variants (UI spec §0.2).
public enum DiguesGlassVariant: Sendable, Hashable {
    /// Regular adaptive glass with subtle theme panel tint (tab bar, nav capsules, composer pills).
    case panel
    /// Pure untinted `.regular` Liquid Glass.
    case untinted
    /// Clear Liquid Glass for overlays and translucent controls over bright wallpapers/media.
    case clear
    /// Regular Liquid Glass with a custom tint color (e.g., primary accent CTA pills).
    case tinted(Color)
}

private struct DiguesGlassModifier<S: Shape>: ViewModifier {
    @Environment(\.diguesTheme) private var theme

    let variant: DiguesGlassVariant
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
    /// Applies Digues's Liquid Glass material in a custom `Shape`.
    func diguesGlass<S: Shape>(
        _ variant: DiguesGlassVariant = .panel,
        in shape: S,
        interactive: Bool = false
    ) -> some View {
        modifier(DiguesGlassModifier(variant: variant, shape: shape, interactive: interactive))
    }

    /// Applies Digues's Liquid Glass material in a full `Capsule`.
    func diguesGlassPill(
        _ variant: DiguesGlassVariant = .panel,
        interactive: Bool = false
    ) -> some View {
        diguesGlass(variant, in: Capsule(), interactive: interactive)
    }

    /// Applies Digues's Liquid Glass material in a `Circle`.
    func diguesGlassCircle(
        _ variant: DiguesGlassVariant = .panel,
        interactive: Bool = false
    ) -> some View {
        diguesGlass(variant, in: Circle(), interactive: interactive)
    }

    /// Applies Digues's Liquid Glass material in a continuous rounded rectangle.
    func diguesGlassCard(
        _ variant: DiguesGlassVariant = .panel,
        cornerRadius: CGFloat = DiguesMetrics.List.insetGroupedCardRadius,
        interactive: Bool = false
    ) -> some View {
        diguesGlass(
            variant,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            interactive: interactive
        )
    }
}

/// Convenience wrapper over `GlassEffectContainer` for grouping adjacent Liquid Glass controls.
public struct DiguesGlassContainer<Content: View>: View {
    private let spacing: CGFloat?
    private let content: Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        GlassEffectContainer(spacing: spacing) {
            content
        }
    }
}

// MARK: - Previews

private struct GlassModifiersPreviewContent: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ZStack {
            ChatWallpaperView()

            VStack(spacing: 20) {
                DiguesGlassContainer(spacing: DiguesMetrics.Composer.elementGap) {
                    HStack(spacing: DiguesMetrics.Composer.elementGap) {
                        Image(systemName: "paperclip")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                            .frame(
                                width: DiguesMetrics.Composer.buttonSize,
                                height: DiguesMetrics.Composer.buttonSize
                            )
                            .diguesGlassCircle(.panel, interactive: true)

                        Text("Message")
                            .font(DiguesTypography.composerInput())
                            .foregroundStyle(theme.composer.placeholderText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .frame(height: DiguesMetrics.Composer.rowHeight)
                            .diguesGlassPill(.panel)

                        Image(systemName: "arrow.up")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(theme.composer.sendButtonIcon)
                            .frame(
                                width: DiguesMetrics.Composer.buttonSize,
                                height: DiguesMetrics.Composer.buttonSize
                            )
                            .diguesGlassCircle(.tinted(theme.composer.sendButtonBackground), interactive: true)
                    }
                }

                Text("Local messages from this device")
                    .font(DiguesTypography.navSubtitle)
                    .foregroundStyle(theme.chrome.navBarPrimaryText)
                    .padding(.horizontal, 18)
                    .frame(height: DiguesMetrics.Composer.readOnlyBarHeight)
                    .diguesGlassPill(.clear)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Glass Card")
                        .font(DiguesTypography.chatListTitle)
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                    Text("Continuous 26pt radius over chat wallpaper.")
                        .font(DiguesTypography.chatListPreview)
                        .foregroundStyle(theme.chrome.navBarSecondaryText)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .diguesGlassCard(.panel)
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
