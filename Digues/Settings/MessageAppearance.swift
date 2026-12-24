import SwiftUI

/// How messages look: the text size picked under Appearance. The default follows the system text size.
struct MessageAppearance: Equatable, Sendable {
    /// The stops of the text size slider.
    static let textSizes = DynamicTypeSize.allCases.filter { !$0.isAccessibilitySize }

    /// nil follows the system text size.
    var textSize: DynamicTypeSize?

    /// The message point size at `size`, as shown to the user.
    static func points(_ size: DynamicTypeSize) -> String {
        Int(DiguesTypography.messageBody().pointSize(for: size).rounded()).formatted()
    }
}

/// Persists `MessageAppearance` in UserDefaults. One choice for all profiles, only on this device.
@MainActor @Observable
final class MessageAppearanceStore {
    static let shared = MessageAppearanceStore()
    static let textSizeKey = "messageTextSize"

    var appearance: MessageAppearance {
        didSet {
            if let index = appearance.textSize.flatMap(MessageAppearance.textSizes.firstIndex) {
                defaults.set(index, forKey: Self.textSizeKey)
            } else {
                defaults.removeObject(forKey: Self.textSizeKey)
            }
        }
    }

    /// The Text Size row's value: "System", or the message point size.
    var textSizeLabel: String {
        guard let size = appearance.textSize else { return String(localized: "Appearance.System", defaultValue: "System") }
        return MessageAppearance.points(size)
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let sizes = MessageAppearance.textSizes
        let size = (defaults.object(forKey: Self.textSizeKey) as? Int).flatMap { sizes.indices.contains($0) ? sizes[$0] : nil }
        appearance = MessageAppearance(textSize: size)
    }
}

extension EnvironmentValues {
    /// The main corner radius of message bubbles.
    @Entry var bubbleCornerRadius: CGFloat = 18
    /// The merged inner corner radius of grouped message bubbles.
    @Entry var bubbleAuxiliaryRadius: CGFloat = 4
    /// The horizontal gutter reserved for the curved bubble tail (`0` for tailless bubbles).
    @Entry var bubbleTailGutter: CGFloat = 0
}

extension View {
    /// Draws the messages below with the picked text size.
    func messageAppearance(_ appearance: MessageAppearance) -> some View {
        environment(\.bubbleCornerRadius, 18)
            .environment(\.bubbleAuxiliaryRadius, 4)
            .environment(\.bubbleTailGutter, 0)
            .transformEnvironment(\.dynamicTypeSize) { if let size = appearance.textSize { $0 = size } }
    }
}
