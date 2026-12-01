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

public enum CheckmarksContext: Sendable, Hashable {
    case bubble
    case chatList
    case mediaOverlay
}
