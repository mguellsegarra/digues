import UIKit

/// Lightweight haptic feedback helper aligned with the UI spec haptic matrix.
@MainActor
enum DiguesHaptics {
    enum ImpactStyle: Sendable, Hashable {
        case veryLight
        case light
        case medium
        case heavy
        case soft
        case rigid
    }

    static let enabledKey = "hapticFeedbackEnabled"
    /// App-group suite so the share extension reads the same toggle.
    static var store: UserDefaults { NotificationPreferences.store }

    static var isEnabled: Bool { isEnabled(in: store) }

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyGenerator = UIImpactFeedbackGenerator(style: .heavy)
    private static let softGenerator = UIImpactFeedbackGenerator(style: .soft)
    private static let rigidGenerator = UIImpactFeedbackGenerator(style: .rigid)

    private static func generator(for style: ImpactStyle) -> UIImpactFeedbackGenerator {
        switch style {
        case .veryLight, .light: lightGenerator
        case .medium: mediumGenerator
        case .heavy: heavyGenerator
        case .soft: softGenerator
        case .rigid: rigidGenerator
        }
    }

    /// Warms up the selection generator ahead of an imminent hover or tap sequence.
    static func prepareTap() {
        guard isEnabled else { return }
        selectionGenerator.prepare()
    }

    /// Subtle tick for selection changes, scrubbing, or reaction hover.
    static func tap() {
        guard isEnabled else { return }
        selectionGenerator.selectionChanged()
    }

    /// Warms up the impact generator at gesture begin so threshold feedback has no latency.
    static func prepareImpact(_ style: ImpactStyle = .medium) {
        guard isEnabled else { return }
        generator(for: style).prepare()
    }

    /// Physical impact for gesture thresholds (swipe-to-reply, context menu, voice lock).
    static func impact(_ style: ImpactStyle = .medium) {
        guard isEnabled else { return }
        switch style {
        case .veryLight:
            lightGenerator.impactOccurred(intensity: 0.3)
        default:
            generator(for: style).impactOccurred()
        }
    }

    static func success() {
        guard isEnabled else { return }
        notificationGenerator.notificationOccurred(.success)
    }

    static func warning() {
        guard isEnabled else { return }
        notificationGenerator.notificationOccurred(.warning)
    }

    static func error() {
        guard isEnabled else { return }
        notificationGenerator.notificationOccurred(.error)
    }
}
