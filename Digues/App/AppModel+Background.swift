import BackgroundTasks
import Chatmail
import Intents
import SwiftUI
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

    /// Last notification that played a sound; a fetch can bring dozens of messages at once.
    private static var lastSoundAt: ContinuousClock.Instant?

    /// The open app already shows new messages, so only post while it is not active.
    func notifyIfInactive(_ event: CoreEvent) {
        if event.kind == .msgsNoticed, let chatId = event.chatId {
            removeNotifications(accountId: event.contextId, chatId: chatId)
            return
        }
        guard event.kind == .incomingMsg, scenePhase != .active, let client,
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
                content.body = [info.summaryPrefix, MessageMarkup.preview(info.summaryText)].compactMap { $0 }.joined(
                    separator: ": ")
                let now = ContinuousClock.now
                if Self.lastSoundAt.map({ now - $0 > .seconds(10) }) ?? true {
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

    /// Shows the chat's picture instead of the app icon, on the iPhone and the paired watch.
    private func withAvatar(
        _ content: UNMutableNotificationContent, chat: ChatInfo, sender: String?, thread: String
    ) async -> UNNotificationContent {
        let photo = await Self.imageData(atPath: chat.profileImage) ?? initialsAvatar(chat)
        let image = photo.map { INImage(imageData: $0) }
        let isGroup = chat.chatType != "Single"
        let person = INPerson(
            personHandle: INPersonHandle(value: thread, type: .unknown), nameComponents: nil,
            displayName: isGroup ? sender : chat.name, image: isGroup ? nil : image, contactIdentifier: nil,
            customIdentifier: thread)
        let me = INPerson(
            personHandle: INPersonHandle(value: "me", type: .unknown), nameComponents: nil, displayName: nil, image: nil,
            contactIdentifier: nil, customIdentifier: nil, isMe: true)
        let intent = INSendMessageIntent(
            recipients: isGroup ? [me, person] : nil, outgoingMessageType: .outgoingMessageText, content: content.body,
            speakableGroupName: isGroup ? INSpeakableString(spokenPhrase: chat.name) : nil,
            conversationIdentifier: thread, serviceName: nil, sender: person, attachments: nil)
        if isGroup { intent.setImage(image, forParameterNamed: \.speakableGroupName) }
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        do {
            try await interaction.donate()
            return try content.updating(from: intent)
        } catch {
            // Without the communication entitlement the plain notification with the app icon still posts.
            return content
        }
    }

    /// Same initials and colours as the chat list, for chats without a photo.
    private func initialsAvatar(_ chat: ChatInfo) -> Data? {
        let renderer = ImageRenderer(content: AvatarView(id: chat.id, name: chat.name, coreColor: chat.color, size: 120))
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }

    @concurrent
    private static func imageData(atPath path: String?) async -> Data? {
        guard let path else { return nil }
        return try? Data(contentsOf: URL(filePath: path))
    }

    private func removeNotifications(accountId: Int, chatId: Int) {
        let thread = "\(accountId)-\(chatId)"
        Task {
            let center = UNUserNotificationCenter.current()
            let ids = await center.deliveredNotifications()
                .filter { $0.request.content.threadIdentifier == thread }.map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: ids)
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
