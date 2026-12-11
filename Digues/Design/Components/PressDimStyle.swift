import SwiftUI

/// Dims the label while pressed and fades it back on release. Inside a scroll view a quick tap runs the action
/// without ever reporting a press, so a button can bump `flash` from its action to dim anyway.
struct PressDimStyle: ButtonStyle {
    var flash = 0

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .keyframeAnimator(initialValue: 1.0, trigger: flash) { label, flashOpacity in
                label.opacity(min(flashOpacity, pressed ? 0.4 : 1))
            } keyframes: { _ in
                MoveKeyframe(0.4)
                LinearKeyframe(0.4, duration: 0.1)
                CubicKeyframe(1, duration: 0.2)
            }
            .animation(.easeOut(duration: pressed ? 0 : 0.2), value: pressed)
    }
}

extension ButtonStyle where Self == PressDimStyle {
    static var pressDim: PressDimStyle { PressDimStyle() }
}
