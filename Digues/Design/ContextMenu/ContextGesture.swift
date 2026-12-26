// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import AudioToolbox
import UIKit

enum ContextGestureTransition {
    case begin
    case update
    case ended(CGFloat)
}

/// Long-press gesture that delays briefly (`beginDelay`), ramps activation progress 0 -> 1 over 0.2 s via
/// `CADisplayLink`, activates at 1.0, and forwards subsequent finger movement for menu scrubbing.
final class ContextGesture: UIGestureRecognizer {
    private final class InternalDelegate: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            return true
        }
    }

    private final class DisplayLinkProxy: NSObject {
        weak var owner: ContextGesture?

        init(owner: ContextGesture) {
            self.owner = owner
        }

        @MainActor @objc func tick() {
            guard let owner else { return }
            owner.tickDisplayLink()
        }
    }

    private let internalDelegate = InternalDelegate()

    var beginDelay: TimeInterval = 0.12
    var activationDuration: TimeInterval = 0.2
    var cancelMovementThreshold: CGFloat = 10
    private var currentProgress: CGFloat = 0
    private var delayTimer: Timer?
    private var displayLink: CADisplayLink?
    private weak var trackedTouch: UITouch?
    private var rampStartTime: CFTimeInterval = 0
    private var initialLocation: CGPoint = .zero
    private var initialWindowLocation: CGPoint = .zero
    private var isValidated = false
    private var wasActivated = false
    private var scrubGate = ContextScrubGate()

    var shouldBegin: ((CGPoint) -> Bool)?
    var activationProgress: ((CGFloat, ContextGestureTransition) -> Void)?
    var activated: ((ContextGesture, CGPoint) -> Void)?
    var externalUpdated: ((UIView?, CGPoint) -> Void)? {
        didSet { scrubGate.reset() }
    }
    var externalEnded: (((UIView?, CGPoint)?) -> Void)?
    var cancelGesturesOnActivation: (() -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = internalDelegate
    }

    deinit {
        MainActor.assumeIsolated {
            delayTimer?.invalidate()
            displayLink?.invalidate()
        }
    }

    // Gestures inside the pressed view (a SwiftUI tap in a cell) wait for this one, so a lift never also taps the row.
    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let view, let otherView = otherGestureRecognizer.view, otherView !== view else { return false }
        return !(otherGestureRecognizer is UIPanGestureRecognizer) && otherView.isDescendant(of: view)
    }

    override func reset() {
        super.reset()
        endPressedAppearance()
        currentProgress = 0
        trackedTouch = nil
        stopTimers()
        isValidated = false
        externalUpdated = nil
        externalEnded = nil
        wasActivated = false
    }

    func cancel() {
        let wasActive = isValidated && !currentProgress.isZero
        let previousProgress = currentProgress
        currentProgress = 0
        trackedTouch = nil
        isValidated = false
        stopTimers()
        if wasActive {
            activationProgress?(0, .ended(previousProgress))
        }
        switch state {
        case .possible:
            state = .failed
        case .began, .changed:
            state = .cancelled
        default:
            break
        }
    }

    private func endPressedAppearance() {
        if !currentProgress.isZero, isValidated {
            let previousProgress = currentProgress
            currentProgress = 0
            activationProgress?(0, .ended(previousProgress))
        }
    }

    private func stopTimers() {
        delayTimer?.invalidate()
        delayTimer = nil
        displayLink?.invalidate()
        displayLink = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // Ignore additional fingers once a touch is already being tracked.
        guard trackedTouch == nil, delayTimer == nil, displayLink == nil, !isValidated else { return }
        guard let touch = touches.first else { return }
        let location = touch.location(in: view)
        if let shouldBegin, !shouldBegin(location) {
            state = .failed
            return
        }
        // Leave the screen's leading edge free for interactive back-swipe gestures.
        let windowLocation = touch.location(in: nil)
        if windowLocation.x < 8 {
            state = .failed
            return
        }
        trackedTouch = touch
        initialLocation = location
        initialWindowLocation = windowLocation
        let timer = Timer(timeInterval: beginDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.beginRamp()
            }
        }
        delayTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func beginRamp() {
        guard delayTimer != nil else { return }
        delayTimer = nil
        if let touch = trackedTouch {
            let windowLocation = touch.location(in: nil)
            if hypot(windowLocation.x - initialWindowLocation.x, windowLocation.y - initialWindowLocation.y)
                > cancelMovementThreshold
            {
                cancel()
                return
            }
        }
        displayLink?.invalidate()
        displayLink = nil
        isValidated = true
        // Both context menus fire .medium on activation; the ramp gives the Taptic Engine time to wake.
        DiguesHaptics.prepareImpact(.medium)
        activationProgress?(currentProgress, .begin)
        rampStartTime = CACurrentMediaTime()
        let link = CADisplayLink(target: DisplayLinkProxy(owner: self), selector: #selector(DisplayLinkProxy.tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func tickDisplayLink() {
        guard isValidated, view?.window != nil else {
            cancel()
            return
        }
        let elapsed = CACurrentMediaTime() - rampStartTime
        let progress = min(1, max(0, CGFloat(elapsed / max(activationDuration, 0.001))))
        currentProgress = progress
        activationProgress?(progress, .update)
        if progress >= 1 {
            displayLink?.invalidate()
            displayLink = nil
            if state == .possible {
                activated?(self, initialLocation)
                guard state == .possible else { return }
                wasActivated = true
                if let view {
                    if let window = view.window {
                        Self.cancelOtherGestures(except: self, in: window)
                    }
                    cancelGesturesOnActivation?()
                    Self.cancelParentGestures(from: view, ignoring: self)
                }
                state = .began
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        // Measure pre-activation drag in window space: `view` coordinates scroll with a UIScrollView's content.
        guard wasActivated else {
            let windowLocation = touch.location(in: nil)
            if hypot(windowLocation.x - initialWindowLocation.x, windowLocation.y - initialWindowLocation.y)
                > cancelMovementThreshold
            {
                cancel()
            }
            return
        }
        guard externalUpdated != nil else { return }
        if scrubGate.moved(toWindowY: touch.location(in: nil).y) {
            externalUpdated?(view, touch.location(in: view))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        trackedTouch = nil
        if !currentProgress.isZero, isValidated {
            let previousProgress = currentProgress
            currentProgress = 0
            activationProgress?(0, .ended(previousProgress))
        } else {
            currentProgress = 0
        }
        externalEnded?(wasActivated && scrubGate.isArmed ? (view, touch.location(in: view)) : nil)
        stopTimers()
        state = wasActivated ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        trackedTouch = nil
        if !currentProgress.isZero, isValidated {
            let previousProgress = currentProgress
            currentProgress = 0
            activationProgress?(0, .ended(previousProgress))
        }
        externalEnded?(nil)
        stopTimers()
        state = .cancelled
    }

    private static func cancelParentGestures(from view: UIView, ignoring gesture: ContextGesture) {
        if let recognizers = view.gestureRecognizers {
            for recognizer in recognizers where recognizer !== gesture {
                if recognizer.state == .possible {
                    recognizer.state = .failed
                }
            }
        }
        if let superview = view.superview {
            cancelParentGestures(from: superview, ignoring: gesture)
        }
    }

    private static func cancelOtherGestures(except gesture: ContextGesture, in view: UIView) {
        if let recognizers = view.gestureRecognizers {
            for recognizer in recognizers {
                if let other = recognizer as? ContextGesture, other !== gesture {
                    other.cancel()
                } else if let tap = recognizer as? UITapGestureRecognizer, tap.state == .possible {
                    tap.state = .failed
                }
            }
        }
        for subview in view.subviews {
            cancelOtherGestures(except: gesture, in: subview)
        }
    }
}

/// Arms drag-to-select only after a deliberate vertical drag measured from when the menu attached.
struct ContextScrubGate {
    nonisolated static let threshold: CGFloat = 12
    private var originY: CGFloat?
    private(set) var isArmed = false

    nonisolated mutating func moved(toWindowY y: CGFloat) -> Bool {
        let origin = originY ?? y
        originY = origin
        if abs(y - origin) > Self.threshold {
            isArmed = true
        }
        return isArmed
    }

    nonisolated mutating func reset() {
        originY = nil
        isArmed = false
    }
}

/// Pure press-squeeze scale calculation and `sublayerTransform` application for `ContextGesture`.
enum ContextPressTransform {
    nonisolated static let defaultScaleInset: CGFloat = 15

    nonisolated static func minScale(forWidth width: CGFloat, scaleInset: CGFloat = defaultScaleInset) -> CGFloat {
        guard width > 0 else { return 1 }
        return max(0.7, (width - scaleInset) / width)
    }

    nonisolated static func scale(forProgress progress: CGFloat, width: CGFloat, scaleInset: CGFloat = defaultScaleInset)
        -> CGFloat
    {
        let clamped = min(max(progress, 0), 1)
        let target = minScale(forWidth: width, scaleInset: scaleInset)
        return 1 * (1 - clamped) + target * clamped
    }

    nonisolated static func sublayerTransform(
        progress: CGFloat, bounds: CGRect, targetRect: CGRect, scaleInset: CGFloat = defaultScaleInset
    ) -> CATransform3D {
        let currentScale = scale(forProgress: progress, width: targetRect.width, scaleInset: scaleInset)
        let originalOffsetX = bounds.width / 2 - targetRect.midX
        let scaledOffsetX = originalOffsetX * currentScale
        let originalOffsetY = bounds.height / 2 - targetRect.midY
        let scaledOffsetY = originalOffsetY * currentScale
        let midX = scaledOffsetX - originalOffsetX
        let midY = scaledOffsetY - originalOffsetY
        return CATransform3DTranslate(CATransform3DScale(CATransform3DIdentity, currentScale, currentScale, 1), midX, midY, 0)
    }

    @MainActor
    static func apply(
        progress: CGFloat,
        transition: ContextGestureTransition,
        to layer: CALayer,
        targetRect: CGRect? = nil,
        scaleInset: CGFloat = defaultScaleInset
    ) {
        if UIAccessibility.isReduceMotionEnabled || !PowerSaving.shared.allows(.interfaceEffects) {
            layer.sublayerTransform = CATransform3DIdentity
            return
        }
        let target = targetRect ?? layer.bounds
        let next = sublayerTransform(progress: progress, bounds: layer.bounds, targetRect: target, scaleInset: scaleInset)
        switch transition {
        case .begin, .update:
            layer.removeAnimation(forKey: "contextPressScale")
            layer.sublayerTransform = next
        case .ended:
            let previous = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
            layer.sublayerTransform = next
            let anim = CABasicAnimation(keyPath: "sublayerTransform")
            anim.fromValue = NSValue(caTransform3D: previous)
            anim.toValue = NSValue(caTransform3D: next)
            anim.duration = 0.2
            anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(anim, forKey: "contextPressScale")
        }
    }

    @MainActor
    static func resetImmediately(_ layer: CALayer) {
        layer.removeAnimation(forKey: "contextPressScale")
        layer.sublayerTransform = CATransform3DIdentity
    }
}

extension DiguesHaptics {
    /// Face ID leaves the app inactive for seconds after it succeeds, and UIKit drops haptics until then.
    static func menuLift() {
        guard isEnabled else { return }
        if UIApplication.shared.applicationState == .active {
            impact(.medium)
        } else {
            // shortcut: undocumented system haptic ID, move to CHHapticEngine if it stops playing
            AudioServicesPlaySystemSound(1519)
        }
    }
}
