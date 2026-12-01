import BackgroundTasks
import Chatmail
import UserNotifications

/// Without push, iOS wakes the app now and then to fetch; new messages become local notifications.
extension AppModel {
    static let refreshTaskId = "dev.ondori.Digues.refresh"

    func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: PowerSaving.shared.refreshInterval)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Runs from the app refresh task, maybe after a cold launch in the background.
    func backgroundRefresh() async {
        PowerSaving.shared.update()
        scheduleRefresh()
        guard PowerSaving.shared.allows(.backgroundUpdates) else { return }
        await start()
        guard let client, case .ready = phase else { return }
        // iOS gives a refresh task about 30 s; core stops by itself after the timeout.
        _ = try? await client.request("background_fetch", [20.0], as: CoreNull.self)
    }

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
            if let accountId, let chatId { open(.chat(accountId: accountId, chatId: chatId)) }
            completionHandler()
        }
    }

    private func open(_ link: DeepLink) { model?.handle(link) }
}
