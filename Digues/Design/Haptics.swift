import UIKit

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
