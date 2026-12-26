import SwiftUI

/// Settings screen tokens (profile header and disclosure rows).
extension DiguesMetrics {
    enum Settings {
        /// Profile header: 100pt avatar, top ≈ 77pt on a 402x874 iPhone (measured).
        static let avatarSize: CGFloat = 100
        /// Gap between inset grouped cards, measured on the reference build (≈24pt).
        static let sectionSpacing: CGFloat = 24
        /// Scroll distance after which the name has gone under the bar and shows as the nav title.
        static let titleRevealOffset: CGFloat = 150
        /// Last header line to first card ≈ 28pt, a touch more than the gap between cards.
        static let headerBottomPadding: CGFloat = 4
        /// Pulls the header up under the transparent nav bar so the avatar sits between the glass buttons.
        static let listTopMargin: CGFloat = -39
        /// Profiles list: 36pt avatar, the row takes the list's own padding around it.
        static let profileRowAvatarSize: CGFloat = 36
        /// Small Minai mascot above the version line at the bottom of Settings.
        static let footerMascotHeight: CGFloat = 60
        /// Clearance below the Settings footer so it breathes above the floating tab bar.
        static let footerBottomPadding: CGFloat = 24
    }
}

extension DiguesTypography {
    /// Profile header title: medium 28pt.
    static let settingsName = DiguesFont(size: 28, weight: .medium)
    /// Profile header subtitle: regular 17pt.
    static let settingsSubtitle = DiguesFont(size: 17)
}

extension DiguesMotion {
    /// Edit-mode switch: a 0.3s easeInOut-like curve.
    static let settingsEdit: Animation = .easeInOut(duration: 0.3)

    /// Runs `body` inside `withAnimation` unless system Reduce Motion or Power Saving disables interface effects.
    @MainActor
    static func animate(
        reduceMotion: Bool,
        _ animation: Animation = .snappy(duration: 0.24),
        _ body: () -> Void
    ) {
        if reduceMotion || !PowerSaving.shared.allows(.interfaceEffects) {
            body()
        } else {
            withAnimation(animation, body)
        }
    }
}

private struct SettingsPreviewCardChrome: ViewModifier {
    let appliesChatPreviewTheme: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    func body(content: Content) -> some View {
        Group {
            if appliesChatPreviewTheme {
                content.chatPreviewTheme()
            } else {
                content
            }
        }
        .overlay {
            ConcentricRectangle()
                .stroke(theme.list.separator, lineWidth: hairline * 2)
        }
        .clipShape(ConcentricRectangle())
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }
}

extension View {
    /// Shared concentric border, clipping, and full-bleed list row insets for Settings live preview cards.
    func settingsPreviewCardChrome(appliesChatPreviewTheme: Bool = true) -> some View {
        modifier(SettingsPreviewCardChrome(appliesChatPreviewTheme: appliesChatPreviewTheme))
    }
}

/// Appearance screen and chat background gallery.
extension DiguesMetrics {
    enum Appearance {
        /// Live chat preview card at the top of Appearance.
        static let previewHeight: CGFloat = 142
        /// Selection ring: always reserved, so selecting never moves anything.
        static let ringGap: CGFloat = 3
        static let ringWidth: CGFloat = 2
        /// Background gallery tiles (width / height).
        static let galleryTileAspect: CGFloat = 0.71
        static let controlsRadius: CGFloat = 26
    }
}

extension DiguesTypography {
    static let themeThumbnailLabel: Font = .system(size: 13, weight: .regular)
}
