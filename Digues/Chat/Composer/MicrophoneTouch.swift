import SwiftUI

/// Keep tracking the original touch when the recording row replaces the text field, and tell a quick mode-switch tap
/// apart from a press-and-hold that starts voice recording or dictation.
struct MicrophoneTouch: UIViewRepresentable {
    nonisolated static let holdThreshold: TimeInterval = 0.19
    nonisolated static let touchDebounce: TimeInterval = 0.4
    nonisolated static let maxTapTravel: CGFloat = 12

    let mode: TranscriptionSettings.ComposerVoiceMode
    let canToggleMode: Bool
    let began: () -> Void
    let moved: (CGSize) -> Void
    let ended: (CGSize, CGPoint) -> Void
    let cancelled: () -> Void
    let tapped: () -> Void
    let startDictation: () -> Void
    let accessibleStart: () -> Void

    nonisolated static func shouldAcceptTouch(since previous: TimeInterval?, at now: TimeInterval) -> Bool {
        guard let previous else { return true }
        return abs(now - previous) >= touchDebounce
    }

    nonisolated static func isTap(holdFired: Bool, maxTravel: CGFloat, canToggleMode: Bool) -> Bool {
        !holdFired && canToggleMode && maxTravel < maxTapTravel
    }

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) {
        view.callbacks = self
        view.updateAccessibility(mode: mode, canToggleMode: canToggleMode)
    }
    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.cancelTouch()
        view.callbacks = nil
    }

    final class Surface: UIView {
        var callbacks: MicrophoneTouch?
        private var trackedTouch: UITouch?
        private var touchMode = TranscriptionSettings.ComposerVoiceMode.voice
        private var origin = CGPoint.zero
        private var last = CGPoint.zero
        private var lastTime = 0.0
        private var lastTouchDownTime: TimeInterval?
        private var velocity = CGPoint.zero
        private var maxTravel: CGFloat = 0
        private var holdFired = false
        private var handedOffToDictation = false
        private var holdTimer: Timer?
        private var accessibilityState: (mode: TranscriptionSettings.ComposerVoiceMode, canToggle: Bool)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityTraits = .button
            updateAccessibility(mode: .voice, canToggleMode: false)
        }
        required init?(coder: NSCoder) { fatalError() }

        func updateAccessibility(mode: TranscriptionSettings.ComposerVoiceMode, canToggleMode: Bool) {
            if let current = accessibilityState, current.mode == mode, current.canToggle == canToggleMode {
                return
            }
            accessibilityState = (mode, canToggleMode)
            switch mode {
            case .voice:
                accessibilityLabel = String(localized: "Record voice message")
                accessibilityHint =
                    canToggleMode
                    ? String(localized: "Double tap to start a locked recording. Use actions to switch to dictation.")
                    : String(localized: "Double tap to start a locked recording.")
            case .dictation:
                accessibilityLabel = String(localized: "Dictate message")
                accessibilityHint = String(localized: "Double tap to start dictation. Use actions to switch to voice messages.")
            }
            if canToggleMode {
                let actionName =
                    mode == .voice
                    ? String(localized: "Switch to dictation")
                    : String(localized: "Switch to voice messages")
                accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: actionName) { [weak self] _ in
                        self?.callbacks?.tapped()
                        return true
                    }
                ]
            } else {
                accessibilityCustomActions = nil
            }
        }

        override func accessibilityActivate() -> Bool {
            guard let callbacks else { return false }
            switch callbacks.mode {
            case .voice: callbacks.accessibleStart()
            case .dictation: callbacks.startDictation()
            }
            return true
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard trackedTouch == nil, let touch = touches.first else { return }
            let canToggle = callbacks?.canToggleMode ?? false
            if canToggle {
                guard MicrophoneTouch.shouldAcceptTouch(since: lastTouchDownTime, at: touch.timestamp) else { return }
                lastTouchDownTime = touch.timestamp
            }
            trackedTouch = touch
            touchMode = callbacks?.mode ?? .voice
            origin = touch.location(in: window)
            last = origin
            velocity = .zero
            lastTime = touch.timestamp
            maxTravel = 0
            holdFired = false
            handedOffToDictation = false
            clearHoldTimer()
            let timer = Timer(timeInterval: MicrophoneTouch.holdThreshold, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.fireHold() }
            }
            RunLoop.main.add(timer, forMode: .common)
            holdTimer = timer
        }

        private func fireHold() {
            holdTimer = nil
            guard trackedTouch != nil, !holdFired else { return }
            holdFired = true
            switch touchMode {
            case .voice:
                callbacks?.began()
                let delta = CGSize(width: last.x - origin.x, height: last.y - origin.y)
                if delta != .zero { callbacks?.moved(delta) }
            case .dictation:
                handedOffToDictation = true
                DiguesHaptics.impact(.medium)
                callbacks?.startDictation()
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = trackedTouch, touches.contains(touch) else { return }
            let point = touch.location(in: window)
            updateVelocity(at: point, time: touch.timestamp)
            let dx = point.x - origin.x, dy = point.y - origin.y
            maxTravel = max(maxTravel, hypot(dx, dy))
            guard holdFired, !handedOffToDictation, touchMode == .voice else { return }
            callbacks?.moved(CGSize(width: dx, height: dy))
        }

        private func updateVelocity(at point: CGPoint, time: TimeInterval) {
            let interval = time - lastTime
            if interval > 0 {
                velocity = CGPoint(x: (point.x - last.x) / interval, y: (point.y - last.y) / interval)
            }
            last = point
            lastTime = time
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = trackedTouch, touches.contains(touch) else { return }
            clearHoldTimer()
            trackedTouch = nil
            let point = touch.location(in: window)
            if point != last { updateVelocity(at: point, time: touch.timestamp) }
            let dx = point.x - origin.x, dy = point.y - origin.y
            maxTravel = max(maxTravel, hypot(dx, dy))
            if handedOffToDictation {
                handedOffToDictation = false
                return
            }
            if holdFired {
                if touchMode == .voice {
                    callbacks?.ended(CGSize(width: dx, height: dy), touch.timestamp - lastTime < 0.1 ? velocity : .zero)
                }
            } else if MicrophoneTouch.isTap(
                holdFired: holdFired, maxTravel: maxTravel, canToggleMode: callbacks?.canToggleMode ?? false)
            {
                callbacks?.tapped()
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = trackedTouch, touches.contains(touch) else { return }
            cancelTouch()
        }

        fileprivate func cancelTouch() {
            clearHoldTimer()
            guard trackedTouch != nil else { return }
            trackedTouch = nil
            let wasVoiceHold = holdFired && !handedOffToDictation && touchMode == .voice
            holdFired = false
            handedOffToDictation = false
            if wasVoiceHold { callbacks?.cancelled() }
        }

        private func clearHoldTimer() {
            holdTimer?.invalidate()
            holdTimer = nil
        }
    }
}
