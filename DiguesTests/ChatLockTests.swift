import Chatmail
import Foundation
import Testing
import UserNotifications

@testable import Digues

struct ChatLockTests {
    private func freshDefaults() -> UserDefaults {
        let suite = "ChatLockTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func preferencesScopeLocksByAccountAndChat() {
        let defaults = freshDefaults()
        #expect(!ChatLockPreferences.isLocked(accountId: 1, chatId: 10, in: defaults))

        ChatLockPreferences.setLocked(true, accountId: 1, chatId: 10, in: defaults)
        ChatLockPreferences.setLocked(true, accountId: 2, chatId: 10, in: defaults)
        #expect(ChatLockPreferences.isLocked(accountId: 1, chatId: 10, in: defaults))
        #expect(ChatLockPreferences.isLocked(accountId: 2, chatId: 10, in: defaults))
        #expect(!ChatLockPreferences.isLocked(accountId: 1, chatId: 11, in: defaults))

        ChatLockPreferences.setLocked(false, accountId: 1, chatId: 10, in: defaults)
        #expect(!ChatLockPreferences.isLocked(accountId: 1, chatId: 10, in: defaults))
        #expect(ChatLockPreferences.isLocked(accountId: 2, chatId: 10, in: defaults))

        ChatLockPreferences.forgetLockedChats(accountId: 2, in: defaults)
        #expect(!ChatLockPreferences.isLocked(accountId: 2, chatId: 10, in: defaults))
        #expect(defaults.string(forKey: ChatLockPreferences.lockedChatsKey) == nil)
    }

    @MainActor
    @Test func lockedChatRowModelHidesLastMessageDraftMediaAndDeliveryStatus() throws {
        let accountId = 991_001
        let chatId = 42
        defer { ChatLockPreferences.setLocked(false, accountId: accountId, chatId: chatId) }

        let json = """
            {"id":\(chatId),"name":"Ada","color":"#336699","chatType":"Single","summaryText1":"Draft",
             "summaryText2":"Top secret message","summaryStatus":19,"freshMessageCounter":3,"lastUpdated":1700000000,
             "isGroup":false,"isDeviceTalk":false,"isSelfTalk":false,"isArchived":false,"isPinned":false,
             "isMuted":false,"isContactRequest":false}
            """
        let item = try JSONDecoder().decode(ChatListItem.self, from: Data(json.utf8))
        let media = ChatListMediaPreview(file: "/tmp/secret.jpg", isVideo: false, showsPlayIcon: false)

        let unlocked = ModernChatRowCell.makeModel(
            for: .chat(item), accountId: accountId, selfName: "Me", mediaPreview: media)
        #expect(!unlocked.isLocked)
        #expect(unlocked.isDraft)
        #expect(unlocked.preview == "Top secret message")
        #expect(unlocked.mediaPreview == media)

        ChatLockPreferences.setLocked(true, accountId: accountId, chatId: chatId)
        let locked = ModernChatRowCell.makeModel(
            for: .chat(item), accountId: accountId, selfName: "Me", mediaPreview: media)
        #expect(locked.isLocked)
        #expect(!locked.isDraft)
        #expect(locked.deliveryStatus == nil)
        #expect(locked.mediaPreview == nil)
        #expect(locked.preview == String(localized: "Locked chat"))
        #expect(!locked.preview.contains("Top secret"))

        let label = ModernChatRowCell.makeAccessibilityLabel(for: locked)
        #expect(label.contains("Ada"))
        #expect(!label.contains("Top secret"))
    }

    @Test func lockedChatNotificationBannerShowsSenderButHidesBodyAndDisablesReply() async throws {
        let defaults = freshDefaults()
        let accountId = 1
        let chatId = 77
        let msgId = 500
        ChatLockPreferences.setLocked(true, accountId: accountId, chatId: chatId, in: defaults)

        let core = LockedBannerCore(accountId: accountId, chatId: chatId, chatName: "Secret Person", text: "Secret body")
        let banners = await MessageNotification.banners(
            for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId)],
            client: core, preview: true, sound: true, defaults: defaults)
        #expect(banners.count == 1)
        let banner = try #require(banners.first)
        #expect(banner.showsPreview)
        #expect(banner.content.title == "Secret Person")
        #expect(banner.content.body == String(localized: "New message"))
        #expect(banner.content.categoryIdentifier.isEmpty)

        // Unlocked chat shows body as usual.
        ChatLockPreferences.setLocked(false, accountId: accountId, chatId: chatId, in: defaults)
        let unlocked = try #require(
            await MessageNotification.banners(
                for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId)],
                client: core, preview: true, sound: true, defaults: defaults
            ).first)
        #expect(unlocked.showsPreview)
        #expect(unlocked.content.body == "Secret body")
        ChatLockPreferences.setLocked(true, accountId: accountId, chatId: chatId, in: defaults)

        // When global previews are disabled, locked chats still hide sender and avatar.
        let hiddenBanners = await MessageNotification.banners(
            for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId)],
            client: core, preview: false, sound: true, defaults: defaults)
        let hidden = try #require(hiddenBanners.first)
        #expect(!hidden.showsPreview)
        #expect(hidden.content.title.isEmpty)
        #expect(hidden.content.body == String(localized: "New message"))
        #expect(hidden.content.categoryIdentifier.isEmpty)

        // Webxdc updates on a locked chat keep the chat title and avatar but hide app name and update text without fetching webxdc info.
        let webxdcBanners = await MessageNotification.banners(
            for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId, webxdcText: "Secret update")],
            client: core, preview: true, sound: true, defaults: defaults)
        let webxdc = try #require(webxdcBanners.first)
        #expect(webxdc.showsPreview)
        #expect(webxdc.content.title == "Secret Person")
        #expect(webxdc.content.body == String(localized: "New message"))
        #expect(!core.fetchedWebxdcInfo)

        // Calls on a locked chat show the caller name when previews are on, and hide it when previews are off.
        let callBanner = try #require(
            await MessageNotification.banners(
                for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId, isCall: true)],
                client: core, preview: true, sound: true, defaults: defaults
            ).first)
        #expect(callBanner.showsPreview)
        #expect(callBanner.content.title == "Secret Person")
        #expect(callBanner.content.body == String(localized: "Incoming call"))

        let hiddenCall = try #require(
            await MessageNotification.banners(
                for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId, isCall: true)],
                client: core, preview: false, sound: true, defaults: defaults
            ).first)
        #expect(!hiddenCall.showsPreview)
        #expect(hiddenCall.content.title.isEmpty)
        #expect(hiddenCall.content.body == String(localized: "Incoming call"))
    }

    @Test func lockedGroupAndMultiProfileNotificationBannerShowsGroupSenderAndProfileWithoutBody() async throws {
        let defaults = freshDefaults()
        let accountId = 1
        let chatId = 88
        let msgId = 501
        ChatLockPreferences.setLocked(true, accountId: accountId, chatId: chatId, in: defaults)

        let core = LockedBannerCore(
            accountId: accountId, chatId: chatId, chatName: "Secret Group", text: "Secret body",
            chatType: "Group", summaryPrefix: "Ada", accountIds: [1, 2], profileName: "Personal")
        let banner = try #require(
            await MessageNotification.banners(
                for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId)],
                client: core, preview: true, sound: true, defaults: defaults
            ).first)
        #expect(banner.showsPreview)
        #expect(banner.content.title == "Secret Group → Personal")
        #expect(banner.content.subtitle == "Ada")
        #expect(banner.sender?.name == "Ada")
        #expect(banner.content.body == String(localized: "New message"))
        #expect(banner.content.categoryIdentifier.isEmpty)
    }

    @Test func lockingAChatClearsFailedReplyBannersToo() {
        func request(_ id: String, msgId: Int?) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.threadIdentifier = "1-77"
            content.userInfo = ["accountId": 1, "chatId": 77]
            if let msgId { content.userInfo["msgId"] = msgId }
            return UNNotificationRequest(identifier: id, content: content, trigger: nil)
        }
        let requests = [request("1-500", msgId: 500), request("reply", msgId: nil)]
        #expect(MessageNotification.clearable(requests, accountId: 1, chatId: 77) == ["1-500"])
        #expect(
            MessageNotification.clearable(requests, accountId: 1, chatId: 77, includeFailedReplies: true)
                == ["1-500", "reply"])
    }

    @Test func lockedChatNotificationLevelResolverAndCleanup() {
        let defaults = freshDefaults()

        // Unlocked chat always uses `.message` when previews are on, `.hidden` when off.
        #expect(ChatLockPreferences.effectiveNotificationLevel(accountId: 1, chatId: 10, in: defaults) == .message)
        NotificationPreferences.setShowsPreview(false, in: defaults)
        #expect(ChatLockPreferences.effectiveNotificationLevel(accountId: 1, chatId: 10, in: defaults) == .hidden)
        NotificationPreferences.setShowsPreview(true, in: defaults)

        // Default locked level is `.name`.
        ChatLockPreferences.setLocked(true, accountId: 1, chatId: 10, in: defaults)
        ChatLockPreferences.setLocked(true, accountId: 1, chatId: 11, in: defaults)
        ChatLockPreferences.setLocked(true, accountId: 2, chatId: 10, in: defaults)
        #expect(ChatLockPreferences.defaultNotificationLevel(in: defaults) == .name)
        #expect(ChatLockPreferences.effectiveNotificationLevel(accountId: 1, chatId: 10, in: defaults) == .name)

        // Unknown raw values fail closed to `.hidden`.
        defaults.set("bogus", forKey: ChatLockPreferences.notificationLevelKey)
        #expect(ChatLockPreferences.defaultNotificationLevel(in: defaults) == .hidden)
        ChatLockPreferences.setDefaultNotificationLevel(.message, in: defaults)
        #expect(ChatLockPreferences.effectiveNotificationLevel(accountId: 1, chatId: 10, in: defaults) == .message)

        // Per-chat override takes precedence over default, and global Show Preview = false caps everything.
        ChatLockPreferences.setNotificationOverride(.hidden, accountId: 1, chatId: 10, in: defaults)
        #expect(ChatLockPreferences.effectiveNotificationLevel(accountId: 1, chatId: 10, in: defaults) == .hidden)
        #expect(ChatLockPreferences.effectiveNotificationLevel(accountId: 1, chatId: 11, in: defaults) == .message)
        NotificationPreferences.setShowsPreview(false, in: defaults)
        #expect(ChatLockPreferences.effectiveNotificationLevel(accountId: 1, chatId: 11, in: defaults) == .hidden)
        NotificationPreferences.setShowsPreview(true, in: defaults)

        // Only locked chats without an override are reported as using the default.
        let usingDefault = ChatLockPreferences.lockedChatsUsingDefault(in: defaults)
        #expect(usingDefault.count == 2)
        #expect(usingDefault.contains { $0.accountId == 1 && $0.chatId == 11 })
        #expect(usingDefault.contains { $0.accountId == 2 && $0.chatId == 10 })

        // Unlocking removes the override; forgetting a profile removes all its overrides.
        ChatLockPreferences.setLocked(false, accountId: 1, chatId: 10, in: defaults)
        #expect(ChatLockPreferences.notificationOverride(accountId: 1, chatId: 10, in: defaults) == nil)
        ChatLockPreferences.setNotificationOverride(.hidden, accountId: 2, chatId: 10, in: defaults)
        ChatLockPreferences.forgetLockedChats(accountId: 2, in: defaults)
        #expect(ChatLockPreferences.notificationOverride(accountId: 2, chatId: 10, in: defaults) == nil)
    }

    @Test func lockedChatNotificationLevelsMessageAndHiddenAndCallKit() async throws {
        let defaults = freshDefaults()
        let accountId = 1
        let chatId = 77
        let msgId = 500
        ChatLockPreferences.setLocked(true, accountId: accountId, chatId: chatId, in: defaults)

        let core = LockedBannerCore(accountId: accountId, chatId: chatId, chatName: "Secret Person", text: "Secret body")

        // Level = `.message`: shows sender, avatar and body (including webxdc app/text), but still no Reply.
        ChatLockPreferences.setNotificationOverride(.message, accountId: accountId, chatId: chatId, in: defaults)
        let msgBanner = try #require(
            await MessageNotification.banners(
                for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId)],
                client: core, preview: true, sound: true, defaults: defaults
            ).first)
        #expect(msgBanner.showsPreview)
        #expect(msgBanner.content.title == "Secret Person")
        #expect(msgBanner.content.body == "Secret body")
        #expect(msgBanner.content.categoryIdentifier.isEmpty)

        let webxdcFull = try #require(
            await MessageNotification.banners(
                for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId, webxdcText: "Updated")],
                client: core, preview: true, sound: true, defaults: defaults
            ).first)
        #expect(webxdcFull.content.title == "Secret Person")
        #expect(webxdcFull.content.body == "Secret App: Updated")
        #expect(core.fetchedWebxdcInfo)
        #expect(
            CallManager.callerLabel(name: "Secret Person", profile: nil, accountId: accountId, chatId: chatId, in: defaults)
                == "Secret Person")

        // Level = `.hidden`: hides name, avatar, body and CallKit caller name even when global previews are on.
        ChatLockPreferences.setNotificationOverride(.hidden, accountId: accountId, chatId: chatId, in: defaults)
        let hiddenBanner = try #require(
            await MessageNotification.banners(
                for: [IncomingMessage(accountId: accountId, chatId: chatId, msgId: msgId)],
                client: core, preview: true, sound: true, defaults: defaults
            ).first)
        #expect(!hiddenBanner.showsPreview)
        #expect(hiddenBanner.content.title.isEmpty)
        #expect(hiddenBanner.content.body == String(localized: "New message"))
        #expect(
            CallManager.callerLabel(name: "Secret Person", profile: nil, accountId: accountId, chatId: chatId, in: defaults)
                == String(localized: "Incoming Call"))
    }

    @MainActor
    @Test func raisingLockedNotificationLevelOrReenablingPreviewsRequiresAuthentication() async {
        let defaults = freshDefaults()
        let model = AppModel()
        var promptCount = 0

        struct AuthCancelled: Error {}

        // Raising from default (.name) to .message fails when authentication is cancelled.
        let cancelled = await model.setLockedChatsNotificationLevel(.message, in: defaults) { _ in
            promptCount += 1
            throw AuthCancelled()
        }
        #expect(!cancelled)
        #expect(promptCount == 1)
        #expect(ChatLockPreferences.defaultNotificationLevel(in: defaults) == .name)

        // Raising succeeds when authentication passes.
        let raised = await model.setLockedChatsNotificationLevel(.message, in: defaults) { _ in
            promptCount += 1
        }
        #expect(raised)
        #expect(promptCount == 2)
        #expect(ChatLockPreferences.defaultNotificationLevel(in: defaults) == .message)

        // Lowering needs no authentication prompt.
        let lowered = await model.setLockedChatsNotificationLevel(
            .hidden, in: defaults, confirm: { _ in promptCount += 1 }, clearBanners: { _ in },
            useDefaultBannerCleanup: false, deleteInteractionGroups: { _ in })
        #expect(lowered)
        #expect(promptCount == 2)
        #expect(ChatLockPreferences.defaultNotificationLevel(in: defaults) == .hidden)

        // Turning Show Preview off -> on with a locked chat set to .name requires authentication.
        ChatLockPreferences.setLocked(true, accountId: 1, chatId: 42, in: defaults)
        ChatLockPreferences.setNotificationOverride(.name, accountId: 1, chatId: 42, in: defaults)
        #expect(
            await model.setNotificationPreviewsEnabled(
                false, in: defaults, confirm: { _ in promptCount += 1 }, clearBanners: { _ in },
                useDefaultBannerCleanup: false, deleteInteractionGroups: { _ in }))
        #expect(promptCount == 2)

        let previewCancelled = await model.setNotificationPreviewsEnabled(true, in: defaults) { _ in
            promptCount += 1
            throw AuthCancelled()
        }
        #expect(!previewCancelled)
        #expect(promptCount == 3)
        #expect(!NotificationPreferences.showsPreview(in: defaults))

        let previewConfirmed = await model.setNotificationPreviewsEnabled(true, in: defaults) { _ in
            promptCount += 1
        }
        #expect(previewConfirmed)
        #expect(promptCount == 4)
        #expect(NotificationPreferences.showsPreview(in: defaults))

        // If all locked chats are .hidden, turning Show Preview back on needs no authentication.
        ChatLockPreferences.setNotificationOverride(.hidden, accountId: 1, chatId: 42, in: defaults)
        #expect(
            await model.setNotificationPreviewsEnabled(
                false, in: defaults, confirm: { _ in promptCount += 1 }, clearBanners: { _ in },
                useDefaultBannerCleanup: false, deleteInteractionGroups: { _ in }))
        #expect(await model.setNotificationPreviewsEnabled(true, in: defaults) { _ in promptCount += 1 })
        #expect(promptCount == 4)
    }

    @MainActor
    @Test func loweringLockedNotificationVisibilityCleansUpBannersAndDonations() async {
        let defaults = freshDefaults()
        let model = AppModel()
        ChatLockPreferences.setDefaultNotificationLevel(.message, in: defaults)
        ChatLockPreferences.setLocked(true, accountId: 1, chatId: 10, in: defaults)
        ChatLockPreferences.setLocked(true, accountId: 1, chatId: 11, in: defaults)
        ChatLockPreferences.setLocked(true, accountId: 2, chatId: 10, in: defaults)
        ChatLockPreferences.setNotificationOverride(.message, accountId: 1, chatId: 11, in: defaults)

        var cleared: [String] = []
        var deletedGroups: [String] = []

        // Lowering default from `.message` to `.name` clears banners for default-following chats, keeps donations.
        #expect(
            await model.setLockedChatsNotificationLevel(
                .name, in: defaults, confirm: { _ in },
                clearBanners: { cleared = $0.map { "\($0.accountId):\($0.chatId)" } },
                useDefaultBannerCleanup: false,
                deleteInteractionGroups: { deletedGroups = $0 }))
        #expect(cleared == ["1:10", "2:10"])
        #expect(deletedGroups.isEmpty)

        // Lowering default from `.name` to `.hidden` clears banners and deletes donations for default-following chats only.
        cleared = []
        #expect(
            await model.setLockedChatsNotificationLevel(
                .hidden, in: defaults, confirm: { _ in },
                clearBanners: { cleared = $0.map { "\($0.accountId):\($0.chatId)" } },
                useDefaultBannerCleanup: false,
                deleteInteractionGroups: { deletedGroups = $0 }))
        #expect(cleared == ["1:10", "2:10"])
        #expect(deletedGroups == ["account-1-chat-10", "account-2-chat-10"])

        // Turning global Show Preview off clears banners and deletes donations for ALL locked chats (including overrides).
        cleared = []
        deletedGroups = []
        #expect(
            await model.setNotificationPreviewsEnabled(
                false, in: defaults, confirm: { _ in },
                clearBanners: { cleared = $0.map { "\($0.accountId):\($0.chatId)" } },
                useDefaultBannerCleanup: false,
                deleteInteractionGroups: { deletedGroups = $0 }))
        #expect(cleared == ["1:10", "1:11", "2:10"])
        #expect(deletedGroups == ["account-1-chat-10", "account-1-chat-11", "account-2-chat-10"])

        // Per-chat override: `.message` -> `.name` clears banner without deleting group; -> `.hidden` or nil (with `.hidden` default) deletes group.
        NotificationPreferences.setShowsPreview(true, in: defaults)
        cleared = []
        deletedGroups = []
        model.setLockedChatNotificationOverride(
            .name, accountId: 1, chatId: 11, in: defaults,
            clearBanners: { cleared.append("\($0):\($1)") },
            deleteInteractionGroup: { deletedGroups.append($0) })
        #expect(cleared == ["1:11"])
        #expect(deletedGroups.isEmpty)

        model.setLockedChatNotificationOverride(
            nil, accountId: 1, chatId: 11, in: defaults,
            clearBanners: { cleared.append("\($0):\($1)") },
            deleteInteractionGroup: { deletedGroups.append($0) })
        #expect(cleared == ["1:11", "1:11"])
        #expect(deletedGroups == ["account-1-chat-11"])
    }

    @Test func interactionIdentifierMatchesDonatedIdForPushAndWebxdcBanners() {
        let msgContent = UNMutableNotificationContent()
        msgContent.userInfo = ["accountId": 2, "chatId": 10, "msgId": 99]
        let pushRequest = UNNotificationRequest(identifier: UUID().uuidString, content: msgContent, trigger: nil)
        #expect(MessageNotification.interactionIdentifier(of: pushRequest) == "2-99")

        let webxdcContent = UNMutableNotificationContent()
        webxdcContent.userInfo = ["accountId": 2, "chatId": 10, "msgId": 99, "isWebxdcNotify": true]
        let webxdcRequest = UNNotificationRequest(identifier: UUID().uuidString, content: webxdcContent, trigger: nil)
        #expect(MessageNotification.interactionIdentifier(of: webxdcRequest) == "2-99-webxdc")
    }

    @MainActor
    @Test func privacyCoverTracksOpenLockedChatAcrossPushedScreens() {
        PrivacyCover.clearOpenLockedChats()
        defer { PrivacyCover.clearOpenLockedChats() }

        #expect(!PrivacyCover.hasOpenLockedChat)
        PrivacyCover.markLockedChatOpen(accountId: 1, chatId: 42)
        #expect(PrivacyCover.hasOpenLockedChat)

        PrivacyCover.unmarkLockedChat(accountId: 1, chatId: 99)
        #expect(PrivacyCover.hasOpenLockedChat)

        PrivacyCover.unmarkLockedChat(accountId: 1, chatId: 42)
        #expect(!PrivacyCover.hasOpenLockedChat)

        PrivacyCover.markLockedChatOpen(accountId: 1, chatId: 42)
        PrivacyCover.clearOpenLockedChats()
        #expect(!PrivacyCover.hasOpenLockedChat)
    }
}

private final class LockedBannerCore: CoreClient, @unchecked Sendable {
    let accountId: Int
    let chatId: Int
    let chatName: String
    let text: String
    let chatType: String
    let summaryPrefix: String?
    let accountIds: [Int]
    let profileName: String
    private(set) var fetchedWebxdcInfo = false

    init(
        accountId: Int, chatId: Int, chatName: String, text: String, chatType: String = "Single",
        summaryPrefix: String? = nil, accountIds: [Int]? = nil, profileName: String = "Personal"
    ) {
        self.accountId = accountId
        self.chatId = chatId
        self.chatName = chatName
        self.text = text
        self.chatType = chatType
        self.summaryPrefix = summaryPrefix
        self.accountIds = accountIds ?? [accountId]
        self.profileName = profileName
    }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as type: R.Type) async throws
        -> R
    {
        let json: String
        switch method {
        case "get_all_account_ids":
            json = "[\(accountIds.map(String.init).joined(separator: ","))]"
        case "get_account_info":
            json = """
                {"kind":"Configured","id":\(accountId),"displayName":"\(profileName)","addr":"me@example.org",
                 "color":"#336699","profileImage":null,"muted":false,"privateTag":null}
                """
        case "get_basic_chat_info":
            json = """
                {"id":\(chatId),"name":"\(chatName)","chatType":"\(chatType)","isMuted":false,"isContactRequest":false,
                 "isDeviceChat":false,"isSelfTalk":false,"canSend":true,"isProtected":false,"isEncrypted":true,
                 "color":"#336699","archived":false,"pinned":false,"freshMessageCounter":1}
                """
        case "get_fresh_msg_cnt":
            json = "1"
        case "get_message_notification_info":
            let prefix = summaryPrefix.map { "\"\($0)\"" } ?? "null"
            json = """
                {"chatName":"\(chatName)","summaryPrefix":\(prefix),"summaryText":"\(text)"}
                """
        case "get_webxdc_info":
            fetchedWebxdcInfo = true
            json = #"{"name":"Secret App"}"#
        case "get_message":
            throw NSError(domain: "LockedBannerCore", code: 2, userInfo: [NSLocalizedDescriptionKey: "No message stub"])
        default:
            throw NSError(domain: "LockedBannerCore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unexpected \(method)"])
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}
