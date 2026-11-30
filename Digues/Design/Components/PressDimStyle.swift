import SwiftUI

/// Dims the label while pressed and fades it back on release.
struct PressDimStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.4 : 1)
            .animation(.easeOut(duration: configuration.isPressed ? 0 : 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressDimStyle {
    static var pressDim: PressDimStyle { PressDimStyle() }
}
