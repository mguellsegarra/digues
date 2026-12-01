import Chatmail
import UserNotifications

/// Local notifications for messages that arrive while the app is not active.
extension AppModel {
    func requestNotificationPermission() {
        // Asks once; later calls return the stored answer.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// The open app already shows new messages, so only post while it is not active.
    func notifyIfInactive(_ event: CoreEvent) {
        guard event.kind == .incomingMsg, scenePhase != .active, let client,
            let chatId = event.chatId, let msgId = event.msgId
        else { return }
        let accountId = event.contextId
        Task {
            do {
                if try await client.getBasicChatInfo(accountId: accountId, chatId: chatId).isMuted { return }
                let info = try await client.request(
                    "get_message_notification_info", [accountId, msgId],
                    as: MessageNotificationInfo.self)
                let content = UNMutableNotificationContent()
                content.title = info.chatName
                content.body = [info.summaryPrefix, MessageMarkup.preview(info.summaryText)].compactMap { $0 }.joined(
                    separator: ": ")
                content.sound = .default
                content.threadIdentifier = "\(accountId)-\(chatId)"
                content.userInfo = ["accountId": accountId, "chatId": chatId]
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "\(accountId)-\(msgId)", content: content, trigger: nil))
            } catch {
                // Skip this one; the others still post.
            }
        }
    }
}

private struct MessageNotificationInfo: Decodable, Sendable {
    let chatName: String
    let summaryPrefix: String?
    let summaryText: String
}

/// Opens the chat of a tapped notification, through the same path as a chat link.
@MainActor
final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    weak var model: AppModel?

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard let accountId = info["accountId"] as? Int, let chatId = info["chatId"] as? Int else { return }
        await open(.chat(accountId: accountId, chatId: chatId))
    }

    private func open(_ link: DeepLink) { model?.handle(link) }
}
