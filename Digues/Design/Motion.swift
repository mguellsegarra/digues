import SwiftUI
import UIKit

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

    /// Bounce spring (`mass: 5.0, stiffness: 900.0, damping: 100.0`).
    public static let bounceSpring: Animation = .interpolatingSpring(
        mass: 5.0,
        stiffness: 900.0,
        damping: 100.0
    )

    /// Non-interactive push/pop spring (`duration: 0.30, bounce: 0.0`).
    public static let navigationPushPop: Animation = .spring(duration: 0.30, bounce: 0.0)

    /// Interactive swipe finish/cancel spring (`duration: 0.30, bounce: 0.15`).
    public static let interactiveSwipeFinish: Animation = .spring(duration: 0.30, bounce: 0.15)

    /// Interactive finger-tracking spring (`response: 0.08, dampingFraction: 0.85`).
    public static let interactiveTracking: Animation = .interactiveSpring(
        response: 0.08,
        dampingFraction: 0.85
    )

    /// Chat list swipe-action reveal spring (`stiffness: 420.0, damping: 40.0`).
    public static let swipeActions: Animation = .interpolatingSpring(
        stiffness: 420.0,
        damping: 40.0
    )

    /// Tab bar Liquid Lens selection spring (`duration: 0.40, bounce: 0.15`).
    public static let tabLiquidLens: Animation = .spring(duration: 0.40, bounce: 0.15)

    /// Custom cubic-bezier curve `(0.380, 0.700, 0.125, 1.000)`.
    public static func customEase(duration: Double) -> Animation {
        .timingCurve(0.380, 0.700, 0.125, 1.000, duration: duration)
    }

    public static let pressDimAlpha: Double = 0.60
    public static let pressRestoreDuration: Double = 0.20
    public static let checkmarkCrossfadeDuration: Double = 0.20
    public static let badgePopInDuration: Double = 0.20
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

/// Lightweight haptic feedback helper aligned with the UI spec haptic matrix.
@MainActor
public enum DiguesHaptics {
    public enum ImpactStyle: Sendable, Hashable {
        case veryLight
        case light
        case medium
        case heavy
        case soft
        case rigid
    }

    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyGenerator = UIImpactFeedbackGenerator(style: .heavy)
    private static let softGenerator = UIImpactFeedbackGenerator(style: .soft)
    private static let rigidGenerator = UIImpactFeedbackGenerator(style: .rigid)

    /// Subtle tick for selection changes, scrubbing, or reaction hover.
    public static func tap() {
        selectionGenerator.selectionChanged()
    }

    /// Physical impact for gesture thresholds (swipe-to-reply, context menu, voice lock).
    public static func impact(_ style: ImpactStyle) {
        switch style {
        case .veryLight:
            lightGenerator.impactOccurred(intensity: 0.35)
        case .light:
            lightGenerator.impactOccurred()
        case .medium:
            mediumGenerator.impactOccurred()
        case .heavy:
            heavyGenerator.impactOccurred()
        case .soft:
            softGenerator.impactOccurred()
        case .rigid:
            rigidGenerator.impactOccurred()
        }
    }

    public static func success() {
        notificationGenerator.notificationOccurred(.success)
    }

    public static func warning() {
        notificationGenerator.notificationOccurred(.warning)
    }

    public static func error() {
        notificationGenerator.notificationOccurred(.error)
    }
}
