import SwiftUI

/// Base chat font scale (`regular` = 17pt default).
public enum DiguesFontScale: CGFloat, CaseIterable, Sendable, Hashable, Identifiable {
    case extraSmall = 14
    case small = 15
    case medium = 16
    case regular = 17
    case large = 19
    case extraLarge = 23
    case extraLargeX2 = 26

    public var id: CGFloat { rawValue }
    public var pointSize: CGFloat { rawValue }
}

/// Design-system typography tokens derived from the UI spec.
public enum DiguesTypography {
    public static let defaultBaseSize: CGFloat = DiguesFontScale.regular.pointSize

    // MARK: Chat Messages

    public static func messageBody(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: base, weight: .regular)
    }

    /// Extra leading between message lines and below the last one, where the date sits.
    static func messageLineSpacing(for font: UIFont) -> CGFloat {
        (font.ascender - font.descender) * 0.12
    }

    static let messageBodyLineSpacing = messageLineSpacing(for: .systemFont(ofSize: defaultBaseSize))

    public static func messageBold(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: base, weight: .bold)
    }

    public static func messageItalic(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: base, weight: .regular).italic()
    }

    public static func messageBoldItalic(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: base, weight: .semibold).italic()
    }

    public static func messageCode(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: base, weight: .regular, design: .monospaced)
    }

    public static func messageBlockQuote(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: max(12, base - 1), weight: .regular)
    }

    public static let standaloneEmoji: Font = .system(size: 53)
    public static let bubbleGroupAuthor: Font = .system(size: 14, weight: .semibold)

    public static func bubbleTimestamp(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: bubbleTimestampSize(base: base), weight: .regular)
    }

    static func bubbleTimestampSize(base: CGFloat) -> CGFloat { (base * 11 / 17).rounded() }

    public static let datePill: Font = .system(size: 13, weight: .medium)
    public static let servicePill: Font = .system(size: 13, weight: .regular)
    public static let unreadBanner: Font = .system(size: 13, weight: .regular)
    public static let replyAuthor: Font = .system(size: 14, weight: .semibold)
    public static let replySnippet: Font = .system(size: 14, weight: .regular)
    public static let forwardPrefix: Font = .system(size: 14, weight: .regular)
    public static let forwardSender: Font = .system(size: 14, weight: .medium)
    public static let reactionCount: Font = .system(size: 11, weight: .medium)

    // MARK: Navigation & Tabs

    public static let navTitle: Font = .system(size: 17, weight: .semibold)
    public static let navSubtitle: Font = .system(size: 13, weight: .regular)
    public static let navButton: Font = .system(size: 17, weight: .medium)
    public static let navButtonPrimary: Font = .system(size: 17, weight: .bold)
    public static let tabLabel: Font = .system(size: 10, weight: .medium)
    public static let tabLabelSelected: Font = .system(size: 10, weight: .semibold)
    public static let tabBadge: Font = .system(size: 12, weight: .medium)

    // MARK: Chat List

    public static let chatListTitle: Font = .system(size: 16, weight: .semibold)
    public static let chatListSenderPrefix: Font = .system(size: 15, weight: .regular)
    public static let chatListPreview: Font = .system(size: 15, weight: .regular)
    public static let chatListServicePreview: Font = .system(size: 15, weight: .regular).italic()
    public static let chatListTimestamp: Font = .system(size: 14, weight: .regular)
    public static let unreadBadge: Font = .system(size: 12, weight: .semibold).monospacedDigit()
    public static let scrollBadge: Font = .system(size: 13, weight: .regular).monospacedDigit()
    public static let swipeActionLabel: Font = .system(size: 11, weight: .regular)

    // MARK: Lists, Settings, Contacts & Onboarding

    public static let listRowTitle: Font = .system(size: 17, weight: .regular)
    public static let listRowDetail: Font = .system(size: 17, weight: .regular)
    public static let listSectionHeader: Font = .system(size: 13, weight: .regular)
    public static let listSectionHeaderBold: Font = .system(size: 13, weight: .semibold)
    public static let listSectionFooter: Font = .system(size: 14, weight: .regular)
    public static let contactName: Font = .system(size: 17, weight: .regular)
    public static let contactNameBold: Font = .system(size: 17, weight: .bold)
    public static let contactSubtitle: Font = .system(size: 13, weight: .regular)
    public static let peerInfoName: Font = .system(size: 26, weight: .semibold)
    public static let peerInfoSubtitle: Font = .system(size: 15, weight: .regular)
    public static let primaryButton: Font = .system(size: 17, weight: .semibold)
    public static let compactButton: Font = .system(size: 16, weight: .semibold)
    public static let onboardingTitle: Font = .system(size: 28, weight: .bold)
    public static let onboardingSubtitle: Font = .system(size: 16, weight: .regular)

    // MARK: Composer & Avatars

    public static func composerInput(base: CGFloat = defaultBaseSize) -> Font {
        .system(size: base, weight: .regular)
    }

    public static let composerTimer: Font = .system(size: 15, weight: .regular, design: .monospaced)

    public static func avatarInitials(diameter: CGFloat) -> Font {
        // Chat avatars beside group bubbles use a larger fixed size than the 0.4 ratio gives.
        let size = diameter == DiguesMetrics.Bubble.groupAvatarSize ? 16 : max(8, (diameter * 0.40).rounded())
        return .system(size: size, weight: .bold, design: .rounded)
    }
}
