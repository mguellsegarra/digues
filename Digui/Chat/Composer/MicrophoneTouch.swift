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

    final class Surface: UIView {
        var callbacks: MicrophoneTouch?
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
            guard let touch = touches.first else { return }
            origin = touch.location(in: window)
            last = origin
            velocity = .zero
            lastTime = touch.timestamp
            callbacks?.began()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            let point = touch.location(in: window)
            let interval = touch.timestamp - lastTime
            if interval > 0 {
                velocity = CGPoint(x: (point.x - last.x) / interval, y: (point.y - last.y) / interval)
            }
            last = point
            lastTime = touch.timestamp
            callbacks?.moved(CGSize(width: point.x - origin.x, height: point.y - origin.y))
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            let point = touch.location(in: window)
            callbacks?.ended(
                CGSize(width: point.x - origin.x, height: point.y - origin.y),
                touch.timestamp - lastTime < 0.1 ? velocity : .zero)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { callbacks?.cancelled() }
    }
}
