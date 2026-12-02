import Chatmail
import Foundation
import Intents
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
        #if os(macOS)
            let reply = UNTextInputNotificationAction(
                identifier: Self.replyActionId, title: String(localized: "Reply"), options: [],
                textInputButtonTitle: String(localized: "Send"), textInputPlaceholder: String(localized: "Message"))
            UNUserNotificationCenter.current().setNotificationCategories([
                UNNotificationCategory(identifier: Self.replyCategoryId, actions: [reply], intentIdentifiers: [])
            ])
        #endif
        // Asks once; later calls return the stored answer.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    nonisolated static let replyCategoryId = "chat-reply"
    nonisolated static let replyActionId = "reply"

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
        let post = UUID()
        notificationPosts[post] = Task {
            defer { notificationPosts[post] = nil }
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
                // With one profile the banner stays as it was; with more it names the one that got the message.
                if profiles.profiles.count > 1, let profile = profiles.name(of: accountId) { content.subtitle = profile }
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
                #if os(macOS)
                    content.categoryIdentifier = Self.replyCategoryId
                #endif
                let shown = await withAvatar(content, accountId: accountId, chat: chat, sender: info.summaryPrefix)
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "\(accountId)-\(msgId)", content: shown, trigger: nil))
            } catch {
                // Skip this one; the others still post.
            }
        }
    }

    /// Shows the chat's picture instead of the app icon, on the iPhone, its paired watch and the Mac.
    private func withAvatar(
        _ content: UNNotificationContent, accountId: Int, chat: ChatInfo, sender: String?
    ) async -> UNNotificationContent {
        let intent = await messageNotificationIntent(for: content, accountId: accountId, chat: chat, sender: sender)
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

    func messageNotificationIntent(
        for content: UNNotificationContent, accountId: Int, chat: ChatInfo, sender: String?
    ) async -> INSendMessageIntent {
        let thread = content.threadIdentifier
        let photo = await Self.imageData(atPath: chat.profileImage) ?? initialsAvatar(chat)
        let image = photo.map { INImage(imageData: $0) }
        let isGroup = chat.chatType != "Single"
        let person = INPerson(
            personHandle: INPersonHandle(value: thread, type: .unknown), nameComponents: nil,
            displayName: isGroup ? sender : chat.name, image: isGroup ? nil : image, contactIdentifier: nil,
            customIdentifier: thread)
        let me = INPerson(
            // Each profile is its own "me": the system must not merge their conversations.
            personHandle: INPersonHandle(value: "me-\(accountId)", type: .unknown), nameComponents: nil, displayName: nil,
            image: nil,
            contactIdentifier: nil, customIdentifier: nil, isMe: true)
        // The intent replaces the content's own subtitle with its conversation name, so the profile travels there:
        // alone under a contact's name, after the group's name in a group.
        let profile = content.subtitle.isEmpty ? nil : content.subtitle
        let conversation = isGroup ? [chat.name, profile].compactMap { $0 }.joined(separator: " · ") : profile
        let intent = INSendMessageIntent(
            recipients: conversation == nil ? nil : [me, person], outgoingMessageType: .outgoingMessageText,
            content: content.body, speakableGroupName: conversation.map { INSpeakableString(spokenPhrase: $0) },
            conversationIdentifier: thread, serviceName: nil, sender: person, attachments: nil)
        #if os(iOS)
            // macOS has no group picture on the intent; its group notifications keep the app icon.
            if isGroup { intent.setImage(image, forParameterNamed: \.speakableGroupName) }
        #endif
        return intent
    }

    @concurrent
    private static func imageData(atPath path: String?) async -> Data? {
        guard let path else { return nil }
        return try? Data(contentsOf: URL(filePath: path))
    }

    /// Clears the delivered notifications of one chat, or of a whole profile when `chatId` is nil.
    func clearDeliveredNotifications(accountId: Int, chatId: Int? = nil) {
        guard Self.supportsUserNotifications else { return }
        let thread = "\(accountId)-" + (chatId.map(String.init) ?? "")
        Task {
            let center = UNUserNotificationCenter.current()
            let notifications = await center.deliveredNotifications()
            let ids =
                notifications.filter {
                    let id = $0.request.content.threadIdentifier
                    return chatId == nil ? id.hasPrefix(thread) : id == thread
                }
                .map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    /// Sends the text typed into a notification's Reply field to that chat, in the profile the notification names.
    func sendNotificationReply(accountId: Int, chatId: Int, text: String) async {
        guard let client, await Self.chatExists(client, accountId: accountId, chatId: chatId) else { return }
        do {
            _ = try await client.sendMsg(
                accountId: accountId, chatId: chatId,
                data: MessageData(text: text, viewtype: nil, file: nil, filename: nil, quotedMessageId: nil))
            clearDeliveredNotifications(accountId: accountId, chatId: chatId)
        } catch {
            // The typed text would be lost, so a notification hands it back.
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Reply not sent")
            content.body = text
            content.threadIdentifier = "\(accountId)-\(chatId)"
            content.userInfo = ["accountId": accountId, "chatId": chatId]
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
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
        let reply = (response as? UNTextInputNotificationResponse).flatMap {
            $0.actionIdentifier == AppModel.replyActionId ? $0.userText.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        }
        Task { @MainActor in
            if let reply {
                if let accountId, let chatId, !reply.isEmpty {
                    await model?.sendNotificationReply(accountId: accountId, chatId: chatId, text: reply)
                }
            } else if let accountId, let chatId {
                model?.handleNotificationTap(accountId: accountId, chatId: chatId)
            }
            completionHandler()
        }
    }
}
