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
        /// Height of the Invite Someone pill in the profile header.
        static let invitePillHeight: CGFloat = 40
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
    /// Profile header invite pill: semibold 15pt.
    static let settingsInviteAction = DiguesFont(size: 15, weight: .semibold)
    static let navigationTitle: Font = .system(size: 17, weight: .semibold)
}

extension DiguesMotion {
    /// Edit-mode switch: a 0.3s easeInOut-like curve.
    static let settingsEdit: Animation = .easeInOut(duration: 0.3)
}

/// Appearance screen and chat background gallery.
extension DiguesMetrics {
    enum Appearance {
        /// Live chat preview card at the top of Appearance.
        static let previewHeight: CGFloat = 142
        /// Portrait chat-theme tiles in the horizontal picker.
        static let themeThumbnailSize = CGSize(width: 82, height: 111)
        static let thumbnailRadius: CGFloat = 14
        /// Selection ring: always reserved, so selecting never moves anything.
        static let ringGap: CGFloat = 3
        static let ringWidth: CGFloat = 2
        static let accentCircleSize: CGFloat = 30
        static let accentInnerSize: CGFloat = 20
        /// Background gallery tiles (width / height).
        static let galleryTileAspect: CGFloat = 0.71
        static let gallerySpacing: CGFloat = 8
        static let colorSlotSize: CGFloat = 30
        static let controlsRadius: CGFloat = 26
    }
}

extension DiguesTypography {
    static let themeThumbnailLabel: Font = .system(size: 13, weight: .regular)
}

extension DiguesMotion {
    /// Theme, accent and background changes crossfade.
    static let themeSwitchDuration: TimeInterval = 0.3
    static let themeSwitch: Animation = .easeInOut(duration: themeSwitchDuration)
}
