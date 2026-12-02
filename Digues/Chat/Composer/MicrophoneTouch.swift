import SwiftUI

/// Keep tracking the original touch when the recording row replaces the text field.
struct MicrophoneTouch: UIViewRepresentable {
    let began: () -> Void
    let moved: (CGSize) -> Void
    let ended: (CGSize, CGPoint) -> Void
    let cancelled: () -> Void
    let accessibleStart: () -> Void

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) { view.callbacks = self }
    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.cancelTouch()
        view.callbacks = nil
    }

    final class Surface: UIView {
        var callbacks: MicrophoneTouch?
        private var trackedTouch: UITouch?
        private var origin = CGPoint.zero
        private var last = CGPoint.zero
        private var lastTime = 0.0
        private var velocity = CGPoint.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = String(localized: "Record voice message")
            accessibilityHint = String(localized: "Double tap to start a locked recording.")
        }
        required init?(coder: NSCoder) { fatalError() }

        override func accessibilityActivate() -> Bool {
            callbacks?.accessibleStart()
            return true
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard trackedTouch == nil, let touch = touches.first else { return }
            trackedTouch = touch
            origin = touch.location(in: window)
            last = origin
            velocity = .zero
            lastTime = touch.timestamp
            callbacks?.began()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = trackedTouch, touches.contains(touch) else { return }
            let point = touch.location(in: window)
            updateVelocity(at: point, time: touch.timestamp)
            callbacks?.moved(CGSize(width: point.x - origin.x, height: point.y - origin.y))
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
            trackedTouch = nil
            let point = touch.location(in: window)
            if point != last { updateVelocity(at: point, time: touch.timestamp) }
            callbacks?.ended(
                CGSize(width: point.x - origin.x, height: point.y - origin.y),
                touch.timestamp - lastTime < 0.1 ? velocity : .zero)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = trackedTouch, touches.contains(touch) else { return }
            cancelTouch()
        }

        fileprivate func cancelTouch() {
            guard trackedTouch != nil else { return }
            trackedTouch = nil
            callbacks?.cancelled()
        }
    }
}
