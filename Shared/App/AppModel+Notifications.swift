import Chatmail
import Foundation
import UserNotifications

/// Local notifications for messages that arrive while the app is not active.
extension AppModel {
    /// `UNUserNotificationCenter` traps on macOS if launched outside an `.app` bundle.
    nonisolated static var supportsUserNotifications: Bool {
        #if os(macOS)
            Bundle.main.bundleURL.pathExtension == "app"
        #else
            true
        #endif
    }

    func requestNotificationPermission() {
        guard Self.supportsUserNotifications else { return }
        // Asks once; later calls return the stored answer.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Last notification that played a sound; a fetch can bring dozens of messages at once.
    private static var lastSoundAt: ContinuousClock.Instant?

    /// The open app already shows new messages, so only post while it is not active.
    func notifyIfInactive(_ event: CoreEvent) {
        if event.kind == .msgsNoticed, let chatId = event.chatId {
            clearDeliveredNotifications(accountId: event.contextId, chatId: chatId)
            return
        }
        guard Self.supportsUserNotifications, NotificationPreferences.isEnabled(),
            event.kind == .incomingMsg, scenePhase != .active, let client,
            let chatId = event.chatId, let msgId = event.msgId
        else { return }
        let accountId = event.contextId
        Task {
            do {
                let chat = try await client.getBasicChatInfo(accountId: accountId, chatId: chatId)
                if chat.isMuted { return }
                let info = try await client.request(
                    "get_message_notification_info", [accountId, msgId],
                    as: MessageNotificationInfo.self)
                // Read on another device while this one fetched: the chat has nothing fresh left.
                let fresh = try await client.request("get_fresh_msg_cnt", [accountId, chatId], as: Int.self)
                guard fresh > 0 else { return }
                let content = UNMutableNotificationContent()
                content.title = info.chatName
                if NotificationPreferences.showsPreview() {
                    content.body = [info.summaryPrefix, MessageMarkup.preview(info.summaryText)]
                        .compactMap { $0 }.joined(separator: ": ")
                } else {
                    content.body = String(localized: "New message")
                }
                let now = ContinuousClock.now
                if NotificationPreferences.playsSound(), Self.lastSoundAt.map({ now - $0 > .seconds(10) }) ?? true {
                    content.sound = .default
                    Self.lastSoundAt = now
                }
                content.threadIdentifier = "\(accountId)-\(chatId)"
                content.userInfo = ["accountId": accountId, "chatId": chatId]
                let shown = await withAvatar(content, chat: chat, sender: info.summaryPrefix, thread: content.threadIdentifier)
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "\(accountId)-\(msgId)", content: shown, trigger: nil))
            } catch {
                // Skip this one; the others still post.
            }
        }
    }

    func clearDeliveredNotifications(accountId: Int, chatId: Int) {
        guard Self.supportsUserNotifications else { return }
        let thread = "\(accountId)-\(chatId)"
        Task {
            let center = UNUserNotificationCenter.current()
            let notifications = await center.deliveredNotifications()
            let ids = notifications.filter { $0.request.content.threadIdentifier == thread }.map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    func handleNotificationTap(accountId: Int, chatId: Int) {
        onActivateForNotification?()
        handle(.chat(accountId: accountId, chatId: chatId))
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
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let active = await MainActor.run { model?.scenePhase == .active }
        return active ? [] : [.banner, .sound]
    }

    // Not the async variant: it returns off the main thread and UIKit aborts when its completion handler runs there.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let accountId = info["accountId"] as? Int
        let chatId = info["chatId"] as? Int
        Task { @MainActor in
            if let accountId, let chatId { model?.handleNotificationTap(accountId: accountId, chatId: chatId) }
            completionHandler()
        }
    }
}
