import Foundation
import UserNotifications

/// Core's `get_message_notification_info`.
struct MessageNotificationInfo: Decodable, Sendable {
    let chatName: String
    let summaryPrefix: String?
    let summaryText: String
}

/// A message banner, built the same way by the app and by the notification service extension, so taps, clearing a
/// chat and withdrawing a deleted message treat both alike.
enum MessageNotification {
    static func identifier(accountId: Int, msgId: Int) -> String { "\(accountId)-\(msgId)" }

    static func thread(accountId: Int, chatId: Int) -> String { "\(accountId)-\(chatId)" }

    /// `profile` names the receiving profile when there are several. Without a preview the banner names no one.
    static func content(
        _ info: MessageNotificationInfo, accountId: Int, chatId: Int, msgId: Int, profile: String?, preview: Bool
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if preview {
            content.title = info.chatName
            if let profile { content.subtitle = profile }
            content.body = [info.summaryPrefix, MessageMarkup.preview(info.summaryText)].compactMap { $0 }
                .joined(separator: ": ")
        } else {
            content.body = String(localized: "New message")
        }
        content.threadIdentifier = thread(accountId: accountId, chatId: chatId)
        content.userInfo = ["accountId": accountId, "chatId": chatId, "msgId": msgId]
        return content
    }

    /// The message a delivered banner shows. The extension's banner keeps the push's identifier, so it carries the
    /// message in its userInfo.
    static func message(of request: UNNotificationRequest) -> (accountId: Int, msgId: Int)? {
        let info = request.content.userInfo
        if let accountId = info["accountId"] as? Int, let msgId = info["msgId"] as? Int { return (accountId, msgId) }
        let parts = request.identifier.split(separator: "-")
        guard parts.count == 2, let accountId = Int(parts[0]), let msgId = Int(parts[1]) else { return nil }
        return (accountId, msgId)
    }
}
