import SwiftUI

/// How messages look: the text size and bubble corners picked under Appearance. The default is the designed look.
struct MessageAppearance: Equatable, Sendable {
    /// The stops of the text size slider.
    static let textSizes = DynamicTypeSize.allCases.filter { !$0.isAccessibilitySize }
    // shortcut: no corner under 8pt, the tail path breaks near 5pt; extend BubbleShape.addCurvedTail to go lower.
    static let cornerRadii: ClosedRange<CGFloat> = 8...DiguesMetrics.Bubble.mainRadius
    static let cornerStep: CGFloat = 2

    /// nil follows the system text size.
    var textSize: DynamicTypeSize?
    var cornerRadius = DiguesMetrics.Bubble.mainRadius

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
    static let cornerRadiusKey = "messageCornerRadius"

    var appearance: MessageAppearance {
        didSet {
            if let index = appearance.textSize.flatMap(MessageAppearance.textSizes.firstIndex) {
                defaults.set(index, forKey: Self.textSizeKey)
            } else {
                defaults.removeObject(forKey: Self.textSizeKey)
            }
            defaults.set(Double(appearance.cornerRadius), forKey: Self.cornerRadiusKey)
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
        let sizes = MessageAppearance.textSizes, radii = MessageAppearance.cornerRadii
        let size = (defaults.object(forKey: Self.textSizeKey) as? Int).flatMap { sizes.indices.contains($0) ? sizes[$0] : nil }
        let radius = (defaults.object(forKey: Self.cornerRadiusKey) as? Double).map { CGFloat($0) }
        appearance = MessageAppearance(textSize: size)
        if let radius { appearance.cornerRadius = min(max(radius, radii.lowerBound), radii.upperBound) }
    }
}

extension EnvironmentValues {
    /// The main corner radius of message bubbles.
    @Entry var bubbleCornerRadius = DiguesMetrics.Bubble.mainRadius
}

extension View {
    /// Draws the messages below with the picked text size and corners.
    func messageAppearance(_ appearance: MessageAppearance) -> some View {
        environment(\.bubbleCornerRadius, appearance.cornerRadius)
            .transformEnvironment(\.dynamicTypeSize) { if let size = appearance.textSize { $0 = size } }
    }
}
