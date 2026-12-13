import SwiftUI

/// UI-spec springs, timing curves, and rubber-banding math.
public enum DiguesMotion {
    /// Standard iOS 26 UI spring (`mass: 1.0, stiffness: 555.027, damping: 47.118`).
    public static let standardSpring: Animation = .interpolatingSpring(
        mass: 1.0,
        stiffness: 555.027,
        damping: 47.118
    )

    /// Legacy slide spring (`mass: 3.0, stiffness: 1000.0, damping: 500.0`).
    public static let legacySlideSpring: Animation = .interpolatingSpring(
        mass: 3.0,
        stiffness: 1000.0,
        damping: 500.0
    )

    /// Chat list swipe-action reveal spring (`stiffness: 420.0, damping: 40.0`).
    public static let swipeActions: Animation = .interpolatingSpring(
        stiffness: 420.0,
        damping: 40.0
    )

    /// Tab bar Liquid Lens selection spring (`duration: 0.40, bounce: 0.15`).
    public static let tabLiquidLens: Animation = .spring(duration: 0.40, bounce: 0.15)

    /// Sticker panel expand and collapse: 0.4 s on the keyboard-like curve (0.38, 0.7, 0.125, 1).
    public static let panelExpansionDuration: Double = 0.4
    public static let panelExpansionCurve = (CGPoint(x: 0.38, y: 0.7), CGPoint(x: 0.125, y: 1))
    public static let panelExpansion: Animation = .timingCurve(
        panelExpansionCurve.0.x, panelExpansionCurve.0.y, panelExpansionCurve.1.x, panelExpansionCurve.1.y,
        duration: panelExpansionDuration)

    public static let checkmarkCrossfadeDuration: Double = 0.20
    public static let badgeSettleDuration: Double = 0.12

    /// Applies asymptotic rubber-banding resistance past `bandingStart`.
    /// Works symmetrically for both positive and negative drag offsets.
    public static func rubberBandingOffset(
        _ offset: CGFloat,
        bandingStart: CGFloat = 0,
        range: CGFloat = 100.0,
        coefficient: CGFloat = 0.4
    ) -> CGFloat {
        guard range > 0, coefficient > 0 else { return offset }
        let sign: CGFloat = offset < 0 ? -1 : 1
        let magnitude = abs(offset)
        let start = abs(bandingStart)
        guard magnitude > start else { return offset }

        let excess = magnitude - start
        let banded = start + (1.0 - 1.0 / ((excess * coefficient / range) + 1.0)) * range
        return sign * banded
    }
}
