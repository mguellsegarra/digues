// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import Chatmail
import Foundation
import ImageIO
import Intents
import UniformTypeIdentifiers
import UserNotifications

/// Core's `get_message_notification_info`.
struct MessageNotificationInfo: Decodable, Sendable {
    let chatName: String
    let summaryPrefix: String?
    let summaryText: String
}

/// Minimal slice of `get_webxdc_info` so the notification service extension doesn't need `WebxdcInfo.swift`.
private struct WebxdcAppName: Decodable, Sendable {
    let name: String
}

/// The person who sent a group message, used for the notification's sender name and avatar.
struct NotificationSender: Equatable, Sendable {
    let id: Int?
    let name: String
    let color: String?
    let profileImage: String?
}

/// A message banner, built the same way by the app and by the notification service extension, so taps, clearing a
/// chat and withdrawing a deleted message treat both alike.
enum MessageNotification {
    static let replyCategory = "chat-reply"
    static let replyAction = "reply"

    static func identifier(accountId: Int, msgId: Int) -> String { "\(accountId)-\(msgId)" }

    static func webxdcIdentifier(accountId: Int, msgId: Int) -> String { "\(accountId)-\(msgId)-webxdc" }

    static func thread(accountId: Int, chatId: Int) -> String { "\(accountId)-\(chatId)" }

    /// Plain chats that accept a message. `get_basic_chat_info` has no `canSend`, so a group the user left fails at send time.
    static func allowsReply(_ chat: ChatInfo) -> Bool {
        !chat.isContactRequest && !chat.isDeviceChat && chat.chatType != "InBroadcast" && chat.canSend != false
    }

    /// `profile` names the receiving profile when there are several. Without a preview the banner names no one;
    /// `hideBody` keeps the sender/chat identity while replacing the message or attachment text with a generic label.
    static func content(
        _ info: MessageNotificationInfo, accountId: Int, chatId: Int, msgId: Int, profile: String?, preview: Bool,
        hideBody: Bool = false, allowsReply: Bool = false
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if preview {
            let names = NotificationNames(title: info.chatName, senderName: info.chatName, recipientAccountName: profile)
            content.title = names.title ?? info.chatName
            if let prefix = info.summaryPrefix, !prefix.isEmpty { content.subtitle = prefix }
            if hideBody {
                content.body = String(localized: "New message", bundle: bundle)
            } else {
                content.body =
                    MessageMarkup.actionPreview(info.summaryText, by: info.summaryPrefix ?? info.chatName)
                    ?? MessageMarkup.preview(info.summaryText)
                if allowsReply { content.categoryIdentifier = replyCategory }
            }
        } else {
            content.body = String(localized: "New message", bundle: bundle)
        }
        content.threadIdentifier = thread(accountId: accountId, chatId: chatId)
        content.userInfo = ["accountId": accountId, "chatId": chatId, "msgId": msgId]
        return content
    }

    /// Replaces core's raw `.tgs` file summary or bare "Sticker" with a formatted sticker label when needed.
    static func resolvingSummary(
        _ info: MessageNotificationInfo, accountId: Int, msgId: Int, client: any CoreClient
    ) async -> MessageNotificationInfo {
        guard StickerSummary.isCandidate(info.summaryText, bundle: bundle),
            let message = try? await client.getMessage(accountId: accountId, messageId: msgId),
            let sticker = StickerSummary.summary(
                viewType: message.viewType, text: message.text, file: message.file, fileName: message.fileName,
                fileMime: message.fileMime, fileBytes: message.fileBytes, bundle: bundle)
        else { return info }
        return MessageNotificationInfo(chatName: info.chatName, summaryPrefix: info.summaryPrefix, summaryText: sticker)
    }

    /// A notification from a webxdc app update; carries the parent app id and optional `href` for tapping straight into it.
    static func webxdcNotify(
        appName: String?, chatName: String, text: String, accountId: Int, chatId: Int, msgId: Int, webxdcMsgId: Int,
        href: String?, profile: String?, preview: Bool, hideBody: Bool = false
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        if preview {
            let names = NotificationNames(title: chatName, senderName: chatName, recipientAccountName: profile)
            content.title = names.title ?? chatName
            content.body =
                hideBody
                ? String(localized: "New message", bundle: bundle)
                : (appName.flatMap { $0.isEmpty ? nil : "\($0): \(text)" } ?? text)
        } else {
            content.body = String(localized: "New message", bundle: bundle)
        }
        content.threadIdentifier = thread(accountId: accountId, chatId: chatId)
        var userInfo: [AnyHashable: Any] = [
            "accountId": accountId, "chatId": chatId, "msgId": msgId, "webxdcMsgId": webxdcMsgId, "isWebxdcNotify": true,
        ]
        if let trimmed = href?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            userInfo["href"] = trimmed
        }
        content.userInfo = userInfo
        return content
    }

    /// A ringing call, threaded and opened like a message of its chat.
    static func call(chatName: String, accountId: Int, chatId: Int, msgId: Int, profile: String?, preview: Bool)
        -> UNMutableNotificationContent
    {
        let content = UNMutableNotificationContent()
        if preview {
            let names = NotificationNames(title: chatName, senderName: chatName, recipientAccountName: profile)
            content.title = names.title ?? chatName
        }
        content.body = String(localized: "Incoming call", bundle: bundle)
        content.threadIdentifier = thread(accountId: accountId, chatId: chatId)
        content.userInfo = ["accountId": accountId, "chatId": chatId, "msgId": msgId]
        return content
    }

    /// The sender and conversation for a communication notification. In a group with an individual `sender`, iOS shows
    /// the sender's avatar and name above the group name; otherwise the chat itself is the sender. `donated` keeps the
    /// plain chat name for system suggestions while `displayed` adds the receiving profile when several profiles exist.
    static func intents(
        for content: UNNotificationContent, accountId: Int, chat: ChatInfo, sender: NotificationSender? = nil,
        profile: String?, photo: Data?
    ) -> (donated: INSendMessageIntent, displayed: INSendMessageIntent) {
        let thread = content.threadIdentifier
        let image = photo.map { INImage(imageData: $0) }
        let names = NotificationNames(title: chat.name, senderName: chat.name, recipientAccountName: profile)
        let donatedChatName = names.donatedSenderName ?? chat.name
        let displayedChatName = names.displayedSenderName ?? donatedChatName
        let isGroupMessage = chat.chatType != "Single" && sender != nil

        func makeIntent(chatName: String) -> INSendMessageIntent {
            let me = INPerson(
                // Each profile is its own "me": the system must not merge their conversations.
                personHandle: INPersonHandle(value: "me-\(accountId)", type: .unknown), nameComponents: nil, displayName: nil,
                image: nil, contactIdentifier: nil, customIdentifier: nil, isMe: true, suggestionType: .none)
            let personName = isGroupMessage ? (sender?.name ?? chatName) : chatName
            let personId =
                if isGroupMessage, let sender {
                    sender.id.map { "\(accountId)-contact-\($0)" } ?? "\(thread)-\(sender.name)"
                } else {
                    thread
                }
            var components = PersonNameComponents()
            components.nickname = personName
            let person = INPerson(
                personHandle: INPersonHandle(value: personId, type: .unknown), nameComponents: components,
                displayName: personName, image: image, contactIdentifier: nil, customIdentifier: personId,
                isMe: false, suggestionType: .none)
            let intent = INSendMessageIntent(
                recipients: isGroupMessage ? [me, person] : [me], outgoingMessageType: .outgoingMessageText,
                // The system keeps donations; the message text stays in the banner only.
                content: nil,
                speakableGroupName: isGroupMessage ? INSpeakableString(spokenPhrase: chatName) : nil,
                conversationIdentifier: thread, serviceName: nil, sender: person, attachments: nil)
            #if os(iOS)
                if let image { intent.setImage(image, forParameterNamed: \.sender) }
            #endif
            return intent
        }

        let donated = makeIntent(chatName: donatedChatName)
        let displayed = displayedChatName == donatedChatName ? donated : makeIntent(chatName: displayedChatName)
        return (donated, displayed)
    }

    /// `content` shown as a message from the intent's sender, or unchanged without the communication entitlement.
    /// iOS requires donating the incoming `INInteraction` before `updating(from:)` renders a communication banner.
    static func updating(
        _ content: UNNotificationContent, donated: INSendMessageIntent, displayed: INSendMessageIntent,
        id: String, accountId: Int, chatId: Int
    ) async -> UNNotificationContent {
        do {
            let interaction = INInteraction(intent: donated, response: nil)
            interaction.direction = .incoming
            // Lets a deleted message, chat or profile take its donation with it.
            interaction.identifier = id
            interaction.groupIdentifier = ShareSuggestions.group(accountId: accountId, chatId: chatId)
            try await interaction.donate()
            return try content.updating(from: displayed)
        } catch {
            // Without the communication entitlement the plain notification with the app icon still posts.
            return content
        }
    }

    /// The sender's photo or initials for a group message, or the chat's photo or initials otherwise.
    @concurrent static func avatarData(for chat: ChatInfo, sender: NotificationSender? = nil) async -> Data? {
        if chat.chatType != "Single", let sender {
            if let photo = await imageData(atPath: sender.profileImage) { return photo }
            return NotificationAvatarRenderer.initialsPNG(id: sender.id ?? chat.id, name: sender.name, coreColor: sender.color)
        }
        if let photo = await imageData(atPath: chat.profileImage) { return photo }
        return NotificationAvatarRenderer.initialsPNG(for: chat)
    }

    /// Resolves the group message sender's contact info so the notification can show their photo or initials.
    static func sender(
        for info: MessageNotificationInfo, chat: ChatInfo, accountId: Int, msgId: Int, client: any CoreClient
    ) async -> NotificationSender? {
        guard chat.chatType != "Single", let prefix = info.summaryPrefix, !prefix.isEmpty else { return nil }
        let message = try? await client.getMessage(accountId: accountId, messageId: msgId)
        let isOverridden = message?.overrideSenderName != nil
        return NotificationSender(
            id: isOverridden ? nil : message?.sender.id, name: prefix, color: isOverridden ? nil : message?.sender.color,
            profileImage: isOverridden ? nil : message?.sender.profileImage)
    }

    /// A small PNG of the picture at `path`: a full-size avatar would not fit the extension's memory.
    @concurrent static func imageData(atPath path: String?, maxPixelSize: Int = 240) async -> Data? {
        guard let path, let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int,
            size <= 20_000_000, let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                ] as CFDictionary)
        else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// iOS shows the push's own "New message" when the extension returns an empty content, so a push that brought
    /// nothing new leaves this silent entry instead, removed the next time the app opens or a push arrives.
    /// shortcut: still listed in Notification Center, drop once the filtering entitlement lets the extension show nothing
    static func quiet() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.body = String(localized: "Checked for new messages", bundle: bundle)
        content.threadIdentifier = quietThread
        content.interruptionLevel = .passive
        content.relevanceScore = 0
        return content
    }

    static func removeQuiet() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications().filter { $0.request.content.threadIdentifier == quietThread }
            .map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    static let quietThread = "checked"

    /// The extension starts in the system language and the app in the one picked in Settings, so the app records the
    /// language it runs in and the extension's texts follow it.
    static func recordAppLanguage(in defaults: UserDefaults = NotificationPreferences.store) {
        defaults.set(Bundle.main.preferredLocalizations.first, forKey: languageKey)
    }

    static func recordedAppLanguage(in defaults: UserDefaults = NotificationPreferences.store) -> String? {
        defaults.string(forKey: languageKey)
    }

    static func bundle(in defaults: UserDefaults = NotificationPreferences.store) -> Bundle {
        guard let code = recordedAppLanguage(in: defaults),
            let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path)
        else { return .main }
        return bundle
    }

    private static var bundle: Bundle { bundle() }

    private static let languageKey = "appLanguage"

    /// The message a delivered banner shows. The extension's banner keeps the push's identifier, so it carries the
    /// message in its userInfo.
    static func message(of request: UNNotificationRequest) -> (accountId: Int, msgId: Int)? {
        let info = request.content.userInfo
        if let accountId = info["accountId"] as? Int, let msgId = info["msgId"] as? Int { return (accountId, msgId) }
        let parts = request.identifier.split(separator: "-")
        guard parts.count == 2, let accountId = Int(parts[0]), let msgId = Int(parts[1]) else { return nil }
        return (accountId, msgId)
    }

    /// The `INInteraction.identifier` donated for a delivered banner, even when the push kept its APNs UUID identifier.
    static func interactionIdentifier(of request: UNNotificationRequest) -> String? {
        guard let message = message(of: request) else { return nil }
        if request.content.userInfo["isWebxdcNotify"] as? Bool == true {
            return webxdcIdentifier(accountId: message.accountId, msgId: message.msgId)
        }
        return identifier(accountId: message.accountId, msgId: message.msgId)
    }
}

/// A message, ringing call or webxdc notification that arrived during a notification fetch.
struct IncomingMessage: Equatable, Sendable {
    let accountId: Int
    let chatId: Int
    let msgId: Int
    var isCall = false
    var webxdcText: String? = nil
    var webxdcHref: String? = nil
}

/// A banner the notification service extension posts, with what its avatar needs.
struct PushBanner {
    let id: String
    let content: UNMutableNotificationContent
    let accountId: Int
    let chat: ChatInfo
    let sender: NotificationSender?
    let profile: String?
    let showsPreview: Bool
    let isLocked: Bool
    let level: LockedChatNotificationLevel
}

extension MessageNotification {
    /// A muted chat stays silent, except a group message quoting one of yours or mentioning you (`@name` / `@addr`),
    /// unless the profile set `ui.mute_mentions_if_muted`. The quote, not `parentId`: core points every message at
    /// the chat's latest one.
    static func notifies(_ chat: ChatInfo, accountId: Int, msgId: Int, client: any CoreClient) async throws -> Bool {
        guard chat.isMuted else { return true }
        guard chat.chatType == "Group",
            try await client.getConfig(accountId: accountId, key: "ui.mute_mentions_if_muted") != "1"
        else { return false }
        let message = try await client.getMessage(accountId: accountId, messageId: msgId)
        guard !message.isOutgoing, !message.isInfo else { return false }
        if let quoted = message.quote?.messageId,
            (try? await client.getMessage(accountId: accountId, messageId: quoted).isOutgoing) == true
        {
            return true
        }
        guard message.text.contains("@") else { return false }
        let ownName = (try? await client.getAccountInfo(accountId: accountId))?.displayName ?? ""
        let ownAddress = (try? await client.getContact(accountId: accountId, contactId: 1))?.address ?? ""
        let mayMentionMe =
            (!ownName.isEmpty && message.text.localizedCaseInsensitiveContains("@\(ownName)"))
            || (!ownAddress.isEmpty && message.text.localizedCaseInsensitiveContains("@\(ownAddress)"))
        guard mayMentionMe else { return false }
        // shortcut: mentions are plain text with no id, so a shared display name or a locally renamed contact can misclassify
        let contacts = try await client.chatMembers(accountId: accountId, chatId: chat.id)
        let roster = MentionRoster(members: contacts.map { MentionRoster.Member($0, name: $0.id == 1 ? ownName : nil) })
        return roster.spans(in: message.text).contains { $0.contactId == 1 }
    }

    /// A fetch after days offline can bring hundreds; the chat list has the rest.
    static let pushLimit = 5

    /// The same checks as the app's banners: not muted, still unread, at most the last few of a big fetch, and only the
    /// newest non-silent message rings. Oldest first.
    static func banners(
        for messages: [IncomingMessage], client: any CoreClient, preview: Bool, sound: Bool,
        defaults: UserDefaults = NotificationPreferences.store, limit: Int = pushLimit
    ) async -> [PushBanner] {
        let profiles = (try? await client.getAllAccountIds()) ?? []
        var banners: [PushBanner] = []
        var hasRung = false
        // Newest first, so muted chats don't crowd out the ones that notify.
        for message in messages.reversed() {
            guard banners.count < limit, !Task.isCancelled else { break }
            do {
                let chat = try await client.getBasicChatInfo(accountId: message.accountId, chatId: message.chatId)
                let isLocked = ChatLockPreferences.isLocked(accountId: message.accountId, chatId: message.chatId, in: defaults)
                let level = ChatLockPreferences.effectiveNotificationLevel(
                    accountId: message.accountId, chatId: message.chatId, globalPreview: preview, in: defaults)
                let showsSender = level != .hidden
                let showsBody = level == .message
                let profile = profiles.count > 1 ? await profileName(message.accountId, client: client) : nil
                let content: UNMutableNotificationContent
                var messageSender: NotificationSender?
                let bannerId: String
                if let webxdcText = message.webxdcText {
                    // Core already applies mute and self-mention filtering to IncomingWebxdcNotify, and updates don't bump fresh count.
                    let source = try? await client.getMessage(accountId: message.accountId, messageId: message.msgId)
                    let webxdcMsgId =
                        source?.systemMessageType == "WebxdcInfoMessage" ? (source?.parentId ?? message.msgId) : message.msgId
                    let appName =
                        showsBody
                        ? (try? await client.request(
                            "get_webxdc_info", [message.accountId, webxdcMsgId], as: WebxdcAppName.self))?.name
                        : nil
                    content = webxdcNotify(
                        appName: appName, chatName: chat.name, text: webxdcText, accountId: message.accountId,
                        chatId: message.chatId, msgId: message.msgId, webxdcMsgId: webxdcMsgId, href: message.webxdcHref,
                        profile: profile, preview: showsSender, hideBody: !showsBody)
                    bannerId = webxdcIdentifier(accountId: message.accountId, msgId: message.msgId)
                } else {
                    guard
                        try await notifies(chat, accountId: message.accountId, msgId: message.msgId, client: client)
                    else { continue }
                    if message.isCall {
                        content = call(
                            chatName: chat.name, accountId: message.accountId, chatId: message.chatId, msgId: message.msgId,
                            profile: profile, preview: showsSender)
                    } else {
                        // Read on another device while this one fetched.
                        let fresh = try await client.request(
                            "get_fresh_msg_cnt", [message.accountId, message.chatId], as: Int.self)
                        guard fresh > 0 else { continue }
                        let rawInfo = try await client.request(
                            "get_message_notification_info", [message.accountId, message.msgId],
                            as: MessageNotificationInfo.self)
                        let info =
                            showsBody
                            ? await resolvingSummary(
                                rawInfo, accountId: message.accountId, msgId: message.msgId, client: client)
                            : rawInfo
                        content = self.content(
                            info, accountId: message.accountId, chatId: message.chatId, msgId: message.msgId, profile: profile,
                            preview: showsSender, hideBody: !showsBody, allowsReply: !isLocked && allowsReply(chat))
                        if showsSender {
                            messageSender = await sender(
                                for: info, chat: chat, accountId: message.accountId, msgId: message.msgId, client: client)
                        }
                    }
                    bannerId = identifier(accountId: message.accountId, msgId: message.msgId)
                }
                // A call rings; of the messages only the newest non-silent one, which comes first here.
                let silent =
                    !message.isCall
                    && NotificationPreferences.isSilent(accountId: message.accountId, chatId: message.chatId, in: defaults)
                if sound, message.isCall || (!silent && !hasRung) {
                    content.sound = .default
                    if !message.isCall { hasRung = true }
                }
                banners.insert(
                    PushBanner(
                        id: bannerId, content: content, accountId: message.accountId, chat: chat, sender: messageSender,
                        profile: profile, showsPreview: showsSender, isLocked: isLocked, level: level), at: 0)
            } catch {
                // Skip this one; the others still show.
            }
        }
        return banners
    }

    /// The delivered banners of one chat, or of a whole profile when `chatId` is nil. A chat normally keeps its
    /// "Reply not sent" banner (no message in it) because with previews on it is the only copy of the typed text;
    /// pass `includeFailedReplies: true` when locking a chat so no typed text stays in Notification Center.
    static func clearable(
        _ requests: [UNNotificationRequest], accountId: Int, chatId: Int?, includeFailedReplies: Bool = false
    ) -> [String] {
        let thread = "\(accountId)-" + (chatId.map(String.init) ?? "")
        return requests.filter {
            let id = $0.content.threadIdentifier
            return chatId == nil
                ? id.hasPrefix(thread)
                : id == thread && (includeFailedReplies || message(of: $0) != nil)
        }
        .map(\.identifier)
    }

    /// The banners of chats with nothing unread left, read on another device after this one showed them.
    static func readElsewhere(_ requests: [UNNotificationRequest], client: any CoreClient) async -> [String] {
        var unread: [String: Bool] = [:]
        var ids: [String] = []
        for request in requests {
            let info = request.content.userInfo
            // Only message and call banners carry `msgId`; webxdc notifications don't increment fresh count so they clear on open.
            guard let accountId = info["accountId"] as? Int, let chatId = info["chatId"] as? Int, info["msgId"] != nil,
                info["isWebxdcNotify"] as? Bool != true
            else { continue }
            let thread = thread(accountId: accountId, chatId: chatId)
            if unread[thread] == nil {
                // A failed read keeps the banner.
                let fresh = try? await client.request("get_fresh_msg_cnt", [accountId, chatId], as: Int.self)
                unread[thread] = fresh.map { $0 > 0 } ?? true
            }
            if unread[thread] == false { ids.append(request.identifier) }
        }
        return ids
    }

    /// Fresh messages in every profile, as the app's tabs count them; nil when a read fails, so the badge keeps its number.
    static func badgeCount(_ client: any CoreClient) async -> Int? {
        do {
            var count = 0
            for id in try await client.getAllAccountIds() {
                count += try await client.request("get_fresh_msgs", [id], as: [Int].self).count
            }
            return count
        } catch {
            return nil
        }
    }

    /// The name the app's profile switcher shows.
    private static func profileName(_ accountId: Int, client: any CoreClient) async -> String? {
        let info = try? await client.getAccountInfo(accountId: accountId)
        let address = (try? await client.getContact(accountId: accountId, contactId: 1))?.address
        return [info?.displayName, address].compactMap { $0 }.first { !$0.isEmpty }
    }
}
