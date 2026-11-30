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
        /// Subtitle centre to first card ≈ 57pt on the reference build; the section spacing adds the rest.
        static let headerBottomPadding: CGFloat = 22
        /// Pulls the header up under the transparent nav bar so the avatar sits between the glass buttons.
        static let listTopMargin: CGFloat = -39
    }
}

extension DiguesTypography {
    /// Profile header title: medium 28pt.
    static let settingsName: Font = .system(size: 28, weight: .medium)
    /// Profile header subtitle: regular 17pt.
    static let settingsSubtitle: Font = .system(size: 17, weight: .regular)
    static let navigationTitle: Font = .system(size: 17, weight: .semibold)
}

extension DiguesMotion {
    /// Edit-mode switch: a 0.3s easeInOut-like curve.
    static let settingsEdit: Animation = .easeInOut(duration: 0.3)
}
