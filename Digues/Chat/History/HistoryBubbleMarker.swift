import SwiftUI

/// The named UIKit view gives the history gestures the actual bubble frame, including media.
struct HistoryBubbleMarker: UIViewRepresentable {
    final class Marker: UIView {}

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {}
}

/// Marks the message text so a long press can find the link under the finger.
struct HistoryTextMarker: UIViewRepresentable {
    /// The paragraph as drawn, with its links, for the long-press lookup.
    var measure: NSAttributedString
    var lineSpacing: CGFloat

    final class Marker: UIView {
        var measure: NSAttributedString?
        var lineSpacing: CGFloat = 0
    }

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.measure = measure
        marker.lineSpacing = lineSpacing
    }
}
