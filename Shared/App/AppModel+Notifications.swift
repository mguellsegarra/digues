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

    static func registerNotificationCategories() {
        guard Self.supportsUserNotifications else { return }
        let reply = UNTextInputNotificationAction(
            identifier: MessageNotification.replyAction, title: String(localized: "Reply"), options: [],
            textInputButtonTitle: String(localized: "Send"), textInputPlaceholder: String(localized: "Message"))
        var categories: Set<UNNotificationCategory> = [
            UNNotificationCategory(identifier: MessageNotification.replyCategory, actions: [reply], intentIdentifiers: [])
        ]
        #if os(macOS)
            categories.insert(CallManager.category)
        #endif
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    func requestNotificationPermission() {
        guard Self.supportsUserNotifications else { return }
        Self.registerNotificationCategories()
        #if os(macOS)
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        #else
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
                [weak self] granted, error in
                guard error == nil else { return }
                Task { @MainActor in self?.notificationPermissionChanged(granted) }
            }
        #endif
    }

    /// Last notification that played a sound; a fetch can bring dozens of messages at once.
    private static var lastSoundAt: ContinuousClock.Instant?

    private var canPostMessages: Bool {
        #if os(iOS)
            guard notificationsAuthorized else { return false }
        #endif
        return Self.supportsUserNotifications && NotificationPreferences.isEnabled() && scenePhase != .active
    }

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
                NotificationPreferences.setSilent(false, accountId: event.contextId, chatId: chatId)
                ChatLockPreferences.setLocked(false, accountId: event.contextId, chatId: chatId)
            }
            // After the posts before it, so a banner still being built when its message went is withdrawn too.
            enqueue(.withdrawDeleted(accountId: event.contextId))
        case .incomingMsg:
            guard canPostMessages,
                let chatId = event.chatId, let msgId = event.msgId
            else { return }
            enqueue(.post(accountId: event.contextId, chatId: chatId, msgId: msgId))
        case .incomingWebxdcNotify:
            guard canPostMessages,
                let chatId = event.chatId, let msgId = event.msgId, let text = event.text, !text.isEmpty
            else { return }
            enqueue(.postWebxdc(accountId: event.contextId, chatId: chatId, msgId: msgId, text: text, href: event.href))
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
                case .postWebxdc(let accountId, let chatId, let msgId, let text, let href):
                    await postWebxdc(accountId: accountId, chatId: chatId, msgId: msgId, text: text, href: href)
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
            guard try await MessageNotification.notifies(chat, accountId: accountId, msgId: msgId, client: client) else {
                return
            }
            let rawInfo = try await client.request(
                "get_message_notification_info", [accountId, msgId],
                as: MessageNotificationInfo.self)
            // Read on another device while this one fetched: the chat has nothing fresh left.
            let fresh = try await client.request("get_fresh_msg_cnt", [accountId, chatId], as: Int.self)
            guard fresh > 0, profiles.profiles.contains(where: { $0.id == accountId }) else { return }
            let isLocked = ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
            let level = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId)
            let showsSender = level != .hidden
            let showsBody = level == .message
            let info =
                showsBody
                ? await MessageNotification.resolvingSummary(rawInfo, accountId: accountId, msgId: msgId, client: client)
                : rawInfo
            let profile = profiles.profiles.count > 1 ? profiles.name(of: accountId) : nil
            // With one profile the banner stays as it was; with more it names the one that got the message.
            let content = MessageNotification.content(
                info, accountId: accountId, chatId: chatId, msgId: msgId, profile: profile, preview: showsSender,
                hideBody: !showsBody, allowsReply: !isLocked && MessageNotification.allowsReply(chat))
            let now = ContinuousClock.now
            if NotificationPreferences.playsSound(),
                !NotificationPreferences.isSilent(accountId: accountId, chatId: chatId),
                Self.lastSoundAt.map({ now - $0 > .seconds(10) }) ?? true
            {
                content.sound = .default
                Self.lastSoundAt = now
            }
            #if os(macOS)
                if !isLocked && MessageNotification.allowsReply(chat) {
                    content.categoryIdentifier = MessageNotification.replyCategory
                }
            #endif
            let id = MessageNotification.identifier(accountId: accountId, msgId: msgId)
            // Without sender details the banner names no one, so it shows no picture either.
            let sender =
                showsSender
                ? await MessageNotification.sender(
                    for: info, chat: chat, accountId: accountId, msgId: msgId, client: client)
                : nil
            let shown =
                showsSender
                ? await withAvatar(content, accountId: accountId, id: id, chat: chat, sender: sender, profile: profile)
                : content
            // Visibility tightened or chat locked while this was built: drop the banner and any donation just made.
            let currentLocked = ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
            let currentLevel = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId)
            guard currentLevel >= level, isLocked || !currentLocked else {
                if showsSender { try? await INInteraction.delete(with: [id]) }
                return
            }
            let center = UNUserNotificationCenter.current()
            try await center.add(UNNotificationRequest(identifier: id, content: shown, trigger: nil))
            // The profile was removed or visibility tightened while this posted.
            let postLocked = ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
            let postLevel = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId)
            if !profiles.profiles.contains(where: { $0.id == accountId }) || postLevel < level || (!isLocked && postLocked) {
                center.removeDeliveredNotifications(withIdentifiers: [id])
                if showsSender { try? await INInteraction.delete(with: [id]) }
            }
        } catch {
            // Skip this one; the others still post.
        }
    }

    private func postWebxdc(accountId: Int, chatId: Int, msgId: Int, text: String, href: String?) async {
        guard let client else { return }
        do {
            let chat = try await client.getBasicChatInfo(accountId: accountId, chatId: chatId)
            guard profiles.profiles.contains(where: { $0.id == accountId }) else { return }
            let source = try? await client.getMessage(accountId: accountId, messageId: msgId)
            let webxdcMsgId = source?.systemMessageType == "WebxdcInfoMessage" ? (source?.parentId ?? msgId) : msgId
            let isLocked = ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
            let level = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId)
            let showsSender = level != .hidden
            let showsBody = level == .message
            let appName =
                showsBody
                ? (try? await client.request("get_webxdc_info", [accountId, webxdcMsgId], as: WebxdcInfo.self))?.name
                : nil
            let profile = profiles.profiles.count > 1 ? profiles.name(of: accountId) : nil
            let content = MessageNotification.webxdcNotify(
                appName: appName, chatName: chat.name, text: text, accountId: accountId, chatId: chatId, msgId: msgId,
                webxdcMsgId: webxdcMsgId, href: href, profile: profile, preview: showsSender, hideBody: !showsBody)
            let now = ContinuousClock.now
            if NotificationPreferences.playsSound(),
                !NotificationPreferences.isSilent(accountId: accountId, chatId: chatId),
                Self.lastSoundAt.map({ now - $0 > .seconds(10) }) ?? true
            {
                content.sound = .default
                Self.lastSoundAt = now
            }
            let id = MessageNotification.webxdcIdentifier(accountId: accountId, msgId: msgId)
            let shown =
                showsSender
                ? await withAvatar(content, accountId: accountId, id: id, chat: chat, sender: nil, profile: profile)
                : content
            let currentLocked = ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
            let currentLevel = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId)
            guard currentLevel >= level, isLocked || !currentLocked else {
                if showsSender { try? await INInteraction.delete(with: [id]) }
                return
            }
            let center = UNUserNotificationCenter.current()
            try await center.add(UNNotificationRequest(identifier: id, content: shown, trigger: nil))
            let postLocked = ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
            let postLevel = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId)
            if !profiles.profiles.contains(where: { $0.id == accountId }) || postLevel < level || (!isLocked && postLocked) {
                center.removeDeliveredNotifications(withIdentifiers: [id])
                if showsSender { try? await INInteraction.delete(with: [id]) }
            }
        } catch {
            // Skip this one; the others still post.
        }
    }

    /// Withdraws the banners of messages that were deleted or disappeared, and of deleted chats.
    private func withdrawDeletedNotifications(accountId: Int) async {
        guard let client else { return }
        let center = UNUserNotificationCenter.current()
        let shown = await center.deliveredNotifications().compactMap {
            note -> (requestId: String, interactionId: String, msgId: Int)? in
            guard let message = MessageNotification.message(of: note.request), message.accountId == accountId else { return nil }
            let interactionId = MessageNotification.interactionIdentifier(of: note.request) ?? note.request.identifier
            return (note.request.identifier, interactionId, message.msgId)
        }
        guard !shown.isEmpty,
            let existing = try? await client.request(
                "get_existing_msg_ids", [accountId, shown.map(\.msgId)], as: [Int].self)
        else { return }
        let gone = shown.filter { !existing.contains($0.msgId) }
        guard !gone.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: gone.map(\.requestId))
        try? await INInteraction.delete(with: gone.map(\.interactionId))
    }

    /// Shows the sender's or chat's picture instead of the app icon, on the iPhone, its paired watch and the Mac.
    private func withAvatar(
        _ content: UNNotificationContent, accountId: Int, id: String, chat: ChatInfo, sender: NotificationSender?,
        profile: String?
    ) async -> UNNotificationContent {
        let intents = await messageNotificationIntents(
            for: content, accountId: accountId, chat: chat, sender: sender, profile: profile)
        return await MessageNotification.updating(
            content, donated: intents.donated, displayed: intents.displayed, id: id, accountId: accountId, chatId: chat.id)
    }

    func messageNotificationIntents(
        for content: UNNotificationContent, accountId: Int, chat: ChatInfo, sender: NotificationSender? = nil,
        profile: String?
    ) async -> (donated: INSendMessageIntent, displayed: INSendMessageIntent) {
        let photo = await MessageNotification.avatarData(for: chat, sender: sender)
        return MessageNotification.intents(
            for: content, accountId: accountId, chat: chat, sender: sender, profile: profile, photo: photo)
    }

    nonisolated static func interactionGroup(accountId: Int, chatId: Int) -> String {
        ShareSuggestions.group(accountId: accountId, chatId: chatId)
    }

    /// Clears the delivered notifications of one chat, or of a whole profile when `chatId` is nil.
    @discardableResult
    func clearDeliveredNotifications(accountId: Int, chatId: Int? = nil, includeFailedReplies: Bool = false) -> Task<Void, Never>?
    {
        guard Self.supportsUserNotifications else { return nil }
        return Task {
            let center = UNUserNotificationCenter.current()
            let notifications = await center.deliveredNotifications()
            let ids = MessageNotification.clearable(
                notifications.map(\.request), accountId: accountId, chatId: chatId,
                includeFailedReplies: includeFailedReplies)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    /// Confirms device ownership and updates the chat's lock state, clearing delivered banners and donations when locking.
    @discardableResult
    func setChatLocked(_ locked: Bool, accountId: Int, chatId: Int) async -> Bool {
        do {
            try await DeviceOwner.confirm(
                locked ? String(localized: "Lock this chat") : String(localized: "Unlock this chat"))
        } catch {
            // Cancelled or failed authentication leaves the lock unchanged.
            return false
        }
        ChatLockPreferences.setLocked(locked, accountId: accountId, chatId: chatId)
        if locked {
            clearDeliveredNotifications(accountId: accountId, chatId: chatId, includeFailedReplies: true)
            let group = Self.interactionGroup(accountId: accountId, chatId: chatId)
            Task { try? await INInteraction.delete(with: group) }
            #if os(iOS)
                screens.webxdcDock.reset()
            #endif
        }
        return true
    }

    /// Clears delivered notifications for multiple chats in a single Notification Center query.
    private func clearDeliveredNotifications(
        for chats: [(accountId: Int, chatId: Int)], includeFailedReplies: Bool = false
    ) async {
        guard Self.supportsUserNotifications, !chats.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let requests = await center.deliveredNotifications().map(\.request)
        var ids: [String] = []
        for chat in chats {
            ids.append(
                contentsOf: MessageNotification.clearable(
                    requests, accountId: chat.accountId, chatId: chat.chatId,
                    includeFailedReplies: includeFailedReplies))
        }
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    private static func deleteInteractionGroups(_ groups: [String]) async {
        for group in groups { try? await INInteraction.delete(with: group) }
    }

    /// Updates the global locked-chat notification level; raising it requires Face ID / passcode, and lowering it clears
    /// delivered banners (and donations at `.hidden`) for locked chats that follow the default.
    @discardableResult
    func setLockedChatsNotificationLevel(
        _ level: LockedChatNotificationLevel,
        in defaults: UserDefaults = NotificationPreferences.store,
        confirm: (String) async throws -> Void = DeviceOwner.confirm,
        clearBanners: ([(accountId: Int, chatId: Int)]) async -> Void = { _ in },
        useDefaultBannerCleanup: Bool = true,
        deleteInteractionGroups: ([String]) async -> Void = { await AppModel.deleteInteractionGroups($0) }
    ) async -> Bool {
        let current = ChatLockPreferences.defaultNotificationLevel(in: defaults)
        guard level != current else { return true }
        if level > current {
            do {
                try await confirm(String(localized: "Show more in notifications from locked chats"))
            } catch {
                // Cancelled or failed authentication keeps the existing level.
                return false
            }
        }
        ChatLockPreferences.setDefaultNotificationLevel(level, in: defaults)
        if level < current {
            let affected = ChatLockPreferences.lockedChatsUsingDefault(in: defaults)
            if useDefaultBannerCleanup {
                await clearDeliveredNotifications(for: affected, includeFailedReplies: true)
            } else {
                await clearBanners(affected)
            }
            if level == .hidden {
                let groups = affected.map { Self.interactionGroup(accountId: $0.accountId, chatId: $0.chatId) }
                await deleteInteractionGroups(groups)
            }
        }
        return true
    }

    /// Toggles global Show Preview; turning it back on requires Face ID / passcode if any locked chat would reveal details,
    /// and turning it off clears locked-chat banners and donations.
    @discardableResult
    func setNotificationPreviewsEnabled(
        _ enabled: Bool,
        in defaults: UserDefaults = NotificationPreferences.store,
        confirm: (String) async throws -> Void = DeviceOwner.confirm,
        clearBanners: ([(accountId: Int, chatId: Int)]) async -> Void = { _ in },
        useDefaultBannerCleanup: Bool = true,
        deleteInteractionGroups: ([String]) async -> Void = { await AppModel.deleteInteractionGroups($0) }
    ) async -> Bool {
        let current = NotificationPreferences.showsPreview(in: defaults)
        guard enabled != current else { return true }
        if enabled, ChatLockPreferences.hasLockedChatAboveHidden(in: defaults) {
            do {
                try await confirm(String(localized: "Show more in notifications from locked chats"))
            } catch {
                return false
            }
        }
        NotificationPreferences.setShowsPreview(enabled, in: defaults)
        if !enabled {
            let locked = ChatLockPreferences.allLockedChats(in: defaults)
            if useDefaultBannerCleanup {
                await clearDeliveredNotifications(for: locked, includeFailedReplies: true)
            } else {
                await clearBanners(locked)
            }
            let groups = locked.map { Self.interactionGroup(accountId: $0.accountId, chatId: $0.chatId) }
            await deleteInteractionGroups(groups)
        }
        return true
    }

    /// Updates one locked chat's notification override (or `nil` for Default), clearing its banners (and donations at
    /// `.hidden`) when visibility drops.
    func setLockedChatNotificationOverride(
        _ level: LockedChatNotificationLevel?, accountId: Int, chatId: Int,
        in defaults: UserDefaults = NotificationPreferences.store,
        clearBanners: ((Int, Int) -> Void)? = nil,
        deleteInteractionGroup: ((String) -> Void)? = nil
    ) {
        let previous = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId, in: defaults)
        ChatLockPreferences.setNotificationOverride(level, accountId: accountId, chatId: chatId, in: defaults)
        let updated = ChatLockPreferences.effectiveNotificationLevel(accountId: accountId, chatId: chatId, in: defaults)
        if updated < previous {
            if let clearBanners {
                clearBanners(accountId, chatId)
            } else {
                clearDeliveredNotifications(accountId: accountId, chatId: chatId, includeFailedReplies: true)
            }
            if updated == .hidden {
                let group = Self.interactionGroup(accountId: accountId, chatId: chatId)
                if let deleteInteractionGroup {
                    deleteInteractionGroup(group)
                } else {
                    Task { try? await INInteraction.delete(with: group) }
                }
            }
        }
    }

    /// What the system keeps about a removed profile's messages: banners, queued posts and donated conversations.
    func forgetNotifications(accountId: Int) async {
        clearDeliveredNotifications(accountId: accountId)
        NotificationPreferences.forgetSilentChats(accountId: accountId)
        ChatLockPreferences.forgetLockedChats(accountId: accountId)
        pendingNotifications.removeAll {
            switch $0 {
            case .post(let account, _, _), .postWebxdc(let account, _, _, _, _), .withdrawDeleted(let account):
                account == accountId
            }
        }
        // shortcut: the removed profile's chats are gone, so every profile's conversations go; they come back with new messages.
        try? await INInteraction.deleteAll()
    }

    /// Sends the text typed into a notification's Reply field to that chat, in the profile the notification names.
    func sendNotificationReply(accountId: Int, chatId: Int, text: String) async -> (any CoreClient)? {
        if client == nil { await start() }
        guard let client else {
            await postReplyNotSent(text: text, accountId: accountId, chatId: chatId, client: nil)
            return nil
        }
        guard let chat = await Self.existingChat(client, accountId: accountId, chatId: chatId),
            MessageNotification.allowsReply(chat)
        else {
            await postReplyNotSent(text: text, accountId: accountId, chatId: chatId, client: nil)
            return nil
        }
        do {
            _ = try await client.sendMsg(
                accountId: accountId, chatId: chatId,
                data: MessageData(text: text, viewtype: nil, file: nil, filename: nil, quotedMessageId: nil))
        } catch {
            await postReplyNotSent(text: text, accountId: accountId, chatId: chatId, client: client)
            return nil
        }
        try? await client.marknoticedChat(accountId: accountId, chatId: chatId)
        await clearDeliveredNotifications(accountId: accountId, chatId: chatId)?.value
        return client
    }

    private func postReplyNotSent(text: String, accountId: Int?, chatId: Int?, client: (any CoreClient)?) async {
        guard Self.supportsUserNotifications else { return }
        // The typed text would be lost, so a notification hands it back.
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Reply not sent")
        content.body = text
        // Without previews or on a locked chat, the text waits in the chat's draft instead, unless that already holds one.
        let isLocked =
            if let accountId, let chatId {
                ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
            } else {
                false
            }
        if isLocked || !NotificationPreferences.showsPreview(), let client, let accountId, let chatId {
            do {
                if try await client.getDraft(accountId: accountId, chatId: chatId) == nil {
                    try await client.setDraft(accountId: accountId, chatId: chatId, text: text, quotedMessageId: nil)
                    content.body = String(localized: "Your reply was saved as a draft.")
                } else if isLocked {
                    content.body = ""
                }
            } catch {
                // On a locked chat never expose the typed text in the banner; otherwise keep it so it is not lost.
                if isLocked { content.body = "" }
            }
        } else if isLocked {
            content.body = ""
        }
        if let accountId, let chatId {
            content.threadIdentifier = MessageNotification.thread(accountId: accountId, chatId: chatId)
            content.userInfo = ["accountId": accountId, "chatId": chatId]
        }
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    #if os(macOS)
        func handleNotificationReply(accountId: Int, chatId: Int, text: String) async {
            _ = await sendNotificationReply(accountId: accountId, chatId: chatId, text: text)
        }
    #endif

    func handleNotificationTap(accountId: Int, chatId: Int, webxdc: PendingWebxdc? = nil) {
        onActivateForNotification?()
        handle(.notification(PendingChat(accountId: accountId, chatId: chatId, webxdc: webxdc)))
    }
}

/// Opens the chat of a tapped notification, through the same path as a chat link.
@MainActor
final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    weak var model: AppModel?

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // The quiet entry only stands in for a push that brought nothing.
        if notification.request.content.threadIdentifier == MessageNotification.quietThread { return [] }
        let active = await MainActor.run { model?.scenePhase == .active }
        return active ? [] : [.banner, .sound]
    }

    // Not the async variant: it returns off the main thread and UIKit aborts when its completion handler runs there.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        #if os(macOS)
            if response.notification.request.content.categoryIdentifier == CallManager.categoryID {
                let id = response.notification.request.identifier
                let action = response.actionIdentifier
                Task { @MainActor in
                    model?.calls.respond(to: id, action: action)
                    completionHandler()
                }
                return
            }
        #endif
        let info = response.notification.request.content.userInfo
        let accountId = info["accountId"] as? Int
        let chatId = info["chatId"] as? Int
        let webxdc = Self.pendingWebxdc(from: info)
        let action = response.actionIdentifier
        let replyText = (response as? UNTextInputNotificationResponse)?.userText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            switch action {
            case MessageNotification.replyAction:
                if let accountId, let chatId, let replyText, !replyText.isEmpty {
                    await model?.handleNotificationReply(accountId: accountId, chatId: chatId, text: replyText)
                }
            case UNNotificationDefaultActionIdentifier:
                if let accountId, let chatId {
                    model?.handleNotificationTap(accountId: accountId, chatId: chatId, webxdc: webxdc)
                }
            default:
                break
            }
            completionHandler()
        }
    }

    nonisolated static func pendingWebxdc(from info: [AnyHashable: Any]) -> PendingWebxdc? {
        let isWebxdc = info["isWebxdcNotify"] as? Bool == true
        let webxdcMsgId = info["webxdcMsgId"] as? Int
        let rawHref = (info["href"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let href = rawHref.flatMap { $0.isEmpty ? nil : $0 }
        guard isWebxdc || webxdcMsgId != nil || href != nil else { return nil }
        guard let messageId = webxdcMsgId ?? (info["msgId"] as? Int) else { return nil }
        return PendingWebxdc(messageId: messageId, href: href)
    }
}

enum NotificationJob: Equatable, Sendable {
    case post(accountId: Int, chatId: Int, msgId: Int)
    case postWebxdc(accountId: Int, chatId: Int, msgId: Int, text: String, href: String?)
    case withdrawDeleted(accountId: Int)
}
