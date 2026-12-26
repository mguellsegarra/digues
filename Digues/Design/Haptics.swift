import Chatmail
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

    enum ChatEventFeedback: Equatable, Sendable {
        case incoming
        case error
    }

    /// Limits bursty events (incoming fetches, queued send failures) to a single pulse per window.
    struct ThrottleGate: Sendable {
        var minimumInterval: Duration
        private(set) var lastFiredAt: ContinuousClock.Instant?

        mutating func shouldFire(now: ContinuousClock.Instant = .now) -> Bool {
            if let last = lastFiredAt, now - last < minimumInterval { return false }
            lastFiredAt = now
            return true
        }
    }

    /// Fires a single subtle detent when scrubbing hits either endpoint (0% or 100%).
    struct ScrubberEdgeDetent: Sendable {
        private enum Edge: Equatable { case start, end }
        private var currentEdge: Edge?

        private static func edge(for progress: Double) -> Edge? {
            if progress <= 0 { return .start }
            if progress >= 1 { return .end }
            return nil
        }

        mutating func reset(progress: Double) {
            currentEdge = Self.edge(for: progress)
        }

        mutating func shouldFire(progress: Double) -> Bool {
            let next = Self.edge(for: progress)
            defer { currentEdge = next }
            return next != nil && next != currentEdge
        }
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
    private static var incomingGate = ThrottleGate(minimumInterval: .milliseconds(1200))
    private static var errorGate = ThrottleGate(minimumInterval: .seconds(1))
    private static var scrubEdgeDetent = ScrubberEdgeDetent()

    nonisolated static func chatEventFeedback(
        kind: CoreEvent.Kind, isCurrentChat: Bool, isVisible: Bool, isChatLoaded: Bool, isMuted: Bool, isRecording: Bool
    ) -> ChatEventFeedback? {
        guard isCurrentChat, isVisible else { return nil }
        switch kind {
        case .incomingMsg:
            guard isChatLoaded, !isMuted, !isRecording else { return nil }
            return .incoming
        case .msgFailed:
            return .error
        default:
            return nil
        }
    }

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

    /// Warms up the notification generator ahead of a success/error transition.
    static func prepareNotification() {
        guard isEnabled else { return }
        notificationGenerator.prepare()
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
        guard isEnabled, errorGate.shouldFire() else { return }
        notificationGenerator.notificationOccurred(.error)
    }

    /// Soft pulse for an incoming message arriving while its chat is open and active.
    static func incomingMessage() {
        guard isEnabled, incomingGate.shouldFire() else { return }
        impact(.soft)
    }

    static func resetScrubEdge(progress: Double) {
        scrubEdgeDetent.reset(progress: progress)
    }

    static func scrubEdge(progress: Double) {
        guard isEnabled, scrubEdgeDetent.shouldFire(progress: progress) else { return }
        impact(.veryLight)
    }
}
