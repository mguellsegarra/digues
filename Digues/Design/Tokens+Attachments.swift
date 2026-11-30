import SwiftUI

/// Edge effect fade, sampled from a 90-stop curve.
enum DiguesEdgeGradient {
    /// (location from the solid edge, alpha) pairs of that curve.
    private static let curve: [(CGFloat, CGFloat)] = [
        (0, 1), (0.160, 0.958), (0.233, 0.917), (0.275, 0.875), (0.314, 0.829), (0.376, 0.736), (0.432, 0.625),
        (0.488, 0.509), (0.547, 0.389), (0.617, 0.255), (0.697, 0.139), (0.791, 0.056), (1, 0),
    ]

    /// Fade that is solid at `edge` and clear at the opposite side.
    static func gradient(_ color: Color, solidAt edge: VerticalEdge) -> LinearGradient {
        LinearGradient(
            stops: curve.map { .init(color: color.opacity($0.1), location: $0.0) },
            startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
    }

    /// Dark top edge gradient: the picker's header fade once the grid scrolls under it.
    static let darkTop = LinearGradient(
        stops: [
            .init(color: .black, location: 0), .init(color: .black, location: 0.35),
            .init(color: .black.opacity(0.95), location: 0.5),
            .init(color: .black.opacity(0.86), location: 0.6), .init(color: .black.opacity(0.7), location: 0.7),
            .init(color: .black.opacity(0.5), location: 0.8), .init(color: .black.opacity(0.27), location: 0.9),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
}
