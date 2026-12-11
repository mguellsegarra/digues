import AppKit

/// Mac text fonts. The Mac has no Dynamic Type; sizes follow desktop conventions.
@MainActor
enum MacTypography {
    static let chatListTitle = NSFont.systemFont(ofSize: 14, weight: .medium)
    static let chatListPreview = NSFont.systemFont(ofSize: 13)
    static let chatListDate = NSFont.systemFont(ofSize: 12)
    static let badge = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    static let header = NSFont.systemFont(ofSize: 14, weight: .semibold)
    static let chatHeaderTitle = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let chatHeaderStatus = NSFont.systemFont(ofSize: 11)
    static let datePill = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let servicePill = NSFont.systemFont(ofSize: 13)
    static let bubbleTime = NSFont.systemFont(ofSize: 11)
    static let callTitle = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let callSubtitle = NSFont.systemFont(ofSize: 11)
    static let archiveLink = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let avatarInitials = NSFont.systemFont(ofSize: 19, weight: .semibold)
    static let welcomeTitle = NSFont.systemFont(ofSize: 22, weight: .bold)
    static let body = NSFont.systemFont(ofSize: 13)
}

/// Fixed Mac geometry.
enum MacMetrics {
    static let chatListRowHeight: CGFloat = 70
    static let chatListAvatar: CGFloat = 50
    static let chatListInset: CGFloat = 10
    static let sidebarWidth: CGFloat = 300
}
