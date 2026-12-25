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

/// Marks the bubble together with any outside reaction pills so context-menu extraction captures both unclipped.
struct HistoryExtractedMarker: UIViewRepresentable {
    final class Marker: UIView {}

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {}
}

/// Marks a group avatar so the history can keep it in place while its row rises.
struct HistoryAvatarMarker: UIViewRepresentable {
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

/// Marks a bubble's date and status, so a sent text's flight can fade them in on their own.
struct HistoryStatusMarker: UIViewRepresentable {
    final class Marker: UIView {}

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {}
}

/// Marks where a sent text leaves the composer: the field row and the reply panel above it.
struct SendSourceMarker: UIViewRepresentable {
    /// The composer's field and reply panel with its line, title and text; a bubble's quote background, author and snippet.
    enum Kind { case field, reply, replyLine, replyTitle, replyText, quoteBackground, quoteTitle, quoteText, quoteImage }
    final class Marker: UIView {
        var kind = Kind.field
    }

    let kind: Kind

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.kind = kind
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) { marker.kind = kind }
}
