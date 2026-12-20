import Foundation

/// Visual presentation metadata for outgoing delivery indicators in Modern mode,
/// shared by chat list rows and chat history bubbles on iOS and macOS.
struct ModernDeliveryIndicator: Equatable, Hashable, Sendable {
    let symbol: String
    let label: String
    let isAccent: Bool
    let isError: Bool

    init(symbol: String, label: String, isAccent: Bool, isError: Bool) {
        self.symbol = symbol
        self.label = label
        self.isAccent = isAccent
        self.isError = isError
    }

    init(status: MessageDeliveryStatus) {
        self = status.modernIndicator
    }

    init?(coreState: Int) {
        guard let status = MessageDeliveryStatus(coreState: coreState) else { return nil }
        self = status.modernIndicator
    }
}

extension MessageDeliveryStatus {
    var modernIndicator: ModernDeliveryIndicator {
        switch self {
        case .sending:
            ModernDeliveryIndicator(
                symbol: "clock",
                label: String(localized: "Sending"),
                isAccent: false,
                isError: false
            )
        case .sent, .delivered:
            ModernDeliveryIndicator(
                symbol: "checkmark",
                label: String(localized: "Sent"),
                isAccent: false,
                isError: false
            )
        case .read:
            ModernDeliveryIndicator(
                symbol: "checkmark.circle.fill",
                label: String(localized: "delivery.read", defaultValue: "Read", comment: "Message status: it was read"),
                isAccent: true,
                isError: false
            )
        case .failed:
            ModernDeliveryIndicator(
                symbol: "exclamationmark.circle.fill",
                label: String(localized: "Not Sent"),
                isAccent: false,
                isError: true
            )
        }
    }
}
