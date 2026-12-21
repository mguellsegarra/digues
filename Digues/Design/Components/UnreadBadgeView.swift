import SwiftUI

public struct UnreadBadgeView: View {
    public enum Style: Sendable, Hashable {
        /// Chat list unread badge: 20pt capsule, 12pt semibold monospaced digits.
        case chatList
        /// Scroll-to-bottom button unread badge: 20pt capsule, 13pt regular monospaced digits.
        case scrollToBottom
    }

    @Environment(\.diguesTheme) private var theme

    private let count: Int
    private let isMuted: Bool
    private let isMarkedUnread: Bool
    private let style: Style

    public init(
        count: Int,
        isMuted: Bool = false,
        isMarkedUnread: Bool = false,
        style: Style = .chatList
    ) {
        self.count = count
        self.isMuted = isMuted
        self.isMarkedUnread = isMarkedUnread
        self.style = style
    }

    public var body: some View {
        if count > 0 || isMarkedUnread {
            Group {
                if count > 0 {
                    Text(formattedCount)
                        .font(labelFont)
                        // Dark themes cut the muted badge's digits out in the list background.
                        .foregroundStyle(isMuted && theme.isDark ? theme.chatList.background : theme.chatList.unreadBadgeText)
                        .contentTransition(.numericText(value: Double(count)))
                        .padding(.horizontal, horizontalPadding)
                        .frame(
                            minWidth: DiguesMetrics.ChatList.unreadBadgeHeight,
                            minHeight: DiguesMetrics.ChatList.unreadBadgeHeight
                        )
                        .background(fillColor, in: Capsule())
                } else {
                    Circle()
                        .fill(fillColor)
                        .frame(
                            width: DiguesMetrics.ChatList.unreadBadgeHeight,
                            height: DiguesMetrics.ChatList.unreadBadgeHeight
                        )
                }
            }
            .fixedSize()
            .animation(.easeInOut(duration: DiguesMotion.badgeSettleDuration), value: count)
            .animation(.easeInOut(duration: DiguesMotion.badgeSettleDuration), value: isMuted)
            .accessibilityLabel(accessibilityText)
        }
    }

    private var labelFont: DiguesFont {
        switch style {
        case .chatList:
            DiguesTypography.unreadBadge
        case .scrollToBottom:
            DiguesTypography.scrollBadge
        }
    }

    private var horizontalPadding: CGFloat {
        switch style {
        case .chatList:
            count < 10 ? 0 : DiguesMetrics.ChatList.unreadBadgeHorizontalPadding
        case .scrollToBottom:
            count < 10 ? 0 : 5.5
        }
    }

    private var fillColor: Color {
        isMuted
            ? theme.chatList.unreadBadgeMutedBackground
            : theme.chatList.unreadBadgeActiveBackground
    }

    private var formattedCount: String {
        count > 9999 ? "9999+" : "\(count)"
    }

    private var accessibilityText: String {
        if count > 0 {
            return isMuted
                ? String(localized: "\(count) unread messages, muted") : String(localized: "\(count) unread messages")
        }
        return String(localized: "Marked unread")
    }
}

// MARK: - Previews

private struct UnreadBadgePreviewContent: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                UnreadBadgeView(count: 1)
                UnreadBadgeView(count: 9)
                UnreadBadgeView(count: 42)
                UnreadBadgeView(count: 1284)
                UnreadBadgeView(count: 0, isMarkedUnread: true)
            }

            HStack(spacing: 12) {
                UnreadBadgeView(count: 1, isMuted: true)
                UnreadBadgeView(count: 17, isMuted: true)
                UnreadBadgeView(count: 256, isMuted: true)
                UnreadBadgeView(count: 0, isMuted: true, isMarkedUnread: true)
            }

            HStack(spacing: 12) {
                UnreadBadgeView(count: 3, style: .scrollToBottom)
                UnreadBadgeView(count: 48, style: .scrollToBottom)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.chatList.background)
    }
}

#Preview("Light") {
    UnreadBadgePreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    UnreadBadgePreviewContent()
        .preferredColorScheme(.dark)
}
