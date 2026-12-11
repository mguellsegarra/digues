import Foundation

public enum MessageDeliveryStatus: Sendable, Hashable, CaseIterable {
    /// Queued or transmitting (rotating clock, 6.0s/rev).
    case sending
    /// Sent from client (single checkmark).
    case sent
    /// Accepted by relay/server (single checkmark, Delta Chat `OutDelivered`).
    case delivered
    /// Read receipt received (double checkmark with 6pt overlap).
    case read
    /// Delivery failed (red exclamation badge).
    case failed
}

extension MessageDeliveryStatus {
    var label: String {
        switch self {
        case .sending: String(localized: "Sending")
        case .sent: String(localized: "Sent")
        case .delivered: String(localized: "Delivered")
        case .read: String(localized: "delivery.read", defaultValue: "Read", comment: "Message status: it was read")
        case .failed: String(localized: "Failed to send")
        }
    }
}

public enum CheckmarksContext: Sendable, Hashable {
    case bubble
    case chatList
    case mediaOverlay
}
