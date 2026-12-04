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
        switch event.kind {
        case .msgsNoticed:
            if let chatId = event.chatId { clearDeliveredNotifications(accountId: event.contextId, chatId: chatId) }
        case .unknown("MsgDeleted"), .unknown("ChatDeleted"):
            guard Self.supportsUserNotifications else { return }
            if event.kind == .unknown("ChatDeleted"), let chatId = event.chatId {
                let group = Self.interactionGroup(accountId: event.contextId, chatId: chatId)
                Task { try? await INInteraction.delete(with: group) }
            }
            // After the posts before it, so a banner still being built when its message went is withdrawn too.
            enqueue(.withdrawDeleted(accountId: event.contextId))
        case .incomingMsg:
            guard Self.supportsUserNotifications, NotificationPreferences.isEnabled(), scenePhase != .active,
                let chatId = event.chatId, let msgId = event.msgId
            else { return }
            enqueue(.post(accountId: event.contextId, chatId: chatId, msgId: msgId))
        default:
            break
        }
    }

    /// One queue: a fetch can bring hundreds of messages, each needing several core calls.
    private func enqueue(_ job: NotificationJob) {
        // A burst of expiring messages needs one scan, not one per message.
        if case .withdrawDeleted = job, pendingNotifications.contains(job) { return }
        pendingNotifications.append(job)
        guard notificationQueue == nil else { return }
        notificationQueue = Task {
            while !pendingNotifications.isEmpty {
                switch pendingNotifications.removeFirst() {
                case .post(let accountId, let chatId, let msgId): await post(accountId: accountId, chatId: chatId, msgId: msgId)
                case .withdrawDeleted(let accountId): await withdrawDeletedNotifications(accountId: accountId)
                }
            }
            notificationQueue = nil
        }
    }

    private func post(accountId: Int, chatId: Int, msgId: Int) async {
        guard let client else { return }
        do {
            let chat = try await client.getBasicChatInfo(accountId: accountId, chatId: chatId)
            if chat.isMuted { return }
            let info = try await client.request(
                "get_message_notification_info", [accountId, msgId],
                as: MessageNotificationInfo.self)
            // Read on another device while this one fetched: the chat has nothing fresh left.
            let fresh = try await client.request("get_fresh_msg_cnt", [accountId, chatId], as: Int.self)
            guard fresh > 0, profiles.profiles.contains(where: { $0.id == accountId }) else { return }
            let content = UNMutableNotificationContent()
            let preview = NotificationPreferences.showsPreview()
            if preview {
                content.title = info.chatName
                // With one profile the banner stays as it was; with more it names the one that got the message.
                if profiles.profiles.count > 1, let profile = profiles.name(of: accountId) { content.subtitle = profile }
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
            let id = "\(accountId)-\(msgId)"
            // Without previews the banner names no one, so it shows no picture either.
            let shown =
                preview
                ? await withAvatar(content, accountId: accountId, id: id, chat: chat, sender: info.summaryPrefix) : content
            // Previews turned off while this was built: it would show what the user just hid.
            guard NotificationPreferences.showsPreview() == preview else { return }
            let center = UNUserNotificationCenter.current()
            try await center.add(UNNotificationRequest(identifier: id, content: shown, trigger: nil))
            // The profile was removed while this posted.
            if !profiles.profiles.contains(where: { $0.id == accountId }) {
                center.removeDeliveredNotifications(withIdentifiers: [id])
            }
        } catch {
            // Skip this one; the others still post.
        }
    }

    /// Withdraws the banners of messages that were deleted or disappeared, and of deleted chats.
    private func withdrawDeletedNotifications(accountId: Int) async {
        guard let client else { return }
        let center = UNUserNotificationCenter.current()
        let prefix = "\(accountId)-"
        let shown = await center.deliveredNotifications().compactMap { note -> (id: String, msgId: Int)? in
            let id = note.request.identifier
            guard id.hasPrefix(prefix), let msgId = Int(id.dropFirst(prefix.count)) else { return nil }
            return (id, msgId)
        }
        guard !shown.isEmpty,
            let existing = try? await client.request(
                "get_existing_msg_ids", [accountId, shown.map(\.msgId)], as: [Int].self)
        else { return }
        let gone = shown.filter { !existing.contains($0.msgId) }.map(\.id)
        guard !gone.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: gone)
        try? await INInteraction.delete(with: gone)
    }

    /// Shows the chat's picture instead of the app icon, on the iPhone, its paired watch and the Mac.
    private func withAvatar(
        _ content: UNNotificationContent, accountId: Int, id: String, chat: ChatInfo, sender: String?
    ) async -> UNNotificationContent {
        let intent = await messageNotificationIntent(for: content, accountId: accountId, chat: chat, sender: sender)
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        // Lets a deleted message, chat or profile take its donation with it.
        interaction.identifier = id
        interaction.groupIdentifier = Self.interactionGroup(accountId: accountId, chatId: chat.id)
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
            // The system keeps donations; the message text stays in the banner only.
            content: nil, speakableGroupName: conversation.map { INSpeakableString(spokenPhrase: $0) },
            conversationIdentifier: thread, serviceName: nil, sender: person, attachments: nil)
        #if os(iOS)
            // macOS has no group picture on the intent; its group notifications keep the app icon.
            if isGroup { intent.setImage(image, forParameterNamed: \.speakableGroupName) }
        #endif
        return intent
    }

    nonisolated static func interactionGroup(accountId: Int, chatId: Int) -> String {
        ShareSuggestions.group(accountId: accountId, chatId: chatId)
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

    /// What the system keeps about a removed profile's messages: banners, queued posts and donated conversations.
    func forgetNotifications(accountId: Int) async {
        clearDeliveredNotifications(accountId: accountId)
        pendingNotifications.removeAll {
            switch $0 {
            case .post(let account, _, _), .withdrawDeleted(let account): account == accountId
            }
        }
        // shortcut: the removed profile's chats are gone, so every profile's conversations go; they come back with new messages.
        try? await INInteraction.deleteAll()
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
            // Without previews the text waits in the chat's draft instead, unless that already holds one.
            if !NotificationPreferences.showsPreview() {
                do {
                    if try await client.getDraft(accountId: accountId, chatId: chatId) == nil {
                        try await client.setDraft(accountId: accountId, chatId: chatId, text: text, quotedMessageId: nil)
                        content.body = String(localized: "Your reply was saved as a draft.")
                    }
                } catch {
                    // The banner keeps the text so it is not lost.
                }
            }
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

enum NotificationJob: Equatable, Sendable {
    case post(accountId: Int, chatId: Int, msgId: Int)
    case withdrawDeleted(accountId: Int)
}
