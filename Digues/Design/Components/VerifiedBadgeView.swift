import SwiftUI

public enum VerifiedBadgeKind: Sendable, Hashable {
    /// Delta Chat QR-verified contact or group: green seal.
    case verifiedPeer
    /// Device Messages / local system entity: blue seal.
    case deviceSystem
}

/// 16x16pt scalloped checkmark seal (UI spec §9.1, §9.3).
public struct VerifiedBadgeView: View {
    @Environment(\.diguesTheme) private var theme

    private let kind: VerifiedBadgeKind
    private let size: CGFloat

    public init(
        kind: VerifiedBadgeKind = .verifiedPeer,
        size: CGFloat = DiguesMetrics.List.verifiedBadgeSize
    ) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, badgeColor)
            .frame(width: size, height: size)
            .accessibilityLabel(accessibilityTitle)
    }

    private var badgeColor: Color {
        switch kind {
        case .verifiedPeer:
            theme.chatList.secretGreen
        case .deviceSystem:
            theme.chatList.verifiedSystemBlue
        }
    }

    private var accessibilityTitle: String {
        switch kind {
        case .verifiedPeer:
            String(localized: "Verified")
        case .deviceSystem:
            String(localized: "System")
        }
    }
}

// MARK: - Previews

private struct VerifiedBadgePreviewContent: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 4) {
                Text(verbatim: "Alice Example")
                    .font(DiguesTypography.chatListTitle)
                    .foregroundStyle(theme.chatList.titleText)
                VerifiedBadgeView(kind: .verifiedPeer)
            }

            HStack(spacing: 4) {
                Text(verbatim: "Device Messages")
                    .font(DiguesTypography.chatListTitle)
                    .foregroundStyle(theme.chatList.titleText)
                VerifiedBadgeView(kind: .deviceSystem)
            }

            HStack(spacing: 12) {
                VerifiedBadgeView(kind: .verifiedPeer, size: 22)
                VerifiedBadgeView(kind: .deviceSystem, size: 22)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.chatList.background)
    }
}

#Preview("Light") {
    VerifiedBadgePreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    VerifiedBadgePreviewContent()
        .preferredColorScheme(.dark)
}
