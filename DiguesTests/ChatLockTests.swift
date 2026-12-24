import Chatmail
import Foundation
import Testing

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

    @Test func lockedChatNotificationBannerHidesPreviewAndDisablesReply() async throws {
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
        #expect(!banner.showsPreview)
        #expect(banner.content.title.isEmpty)
        #expect(banner.content.body == String(localized: "New message"))
        #expect(banner.content.categoryIdentifier.isEmpty)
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

private struct LockedBannerCore: CoreClient {
    let accountId: Int
    let chatId: Int
    let chatName: String
    let text: String

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as type: R.Type) async throws
        -> R
    {
        let json: String
        switch method {
        case "get_all_account_ids":
            json = "[\(accountId)]"
        case "get_basic_chat_info":
            json = """
                {"id":\(chatId),"name":"\(chatName)","chatType":"Single","isMuted":false,"isContactRequest":false,
                 "isDeviceChat":false,"isSelfTalk":false,"canSend":true,"isProtected":false,"isEncrypted":true,
                 "color":"#336699","archived":false,"pinned":false,"freshMessageCounter":1}
                """
        case "get_fresh_msg_cnt":
            json = "1"
        case "get_message_notification_info":
            json = """
                {"chatName":"\(chatName)","summaryPrefix":null,"summaryText":"\(text)"}
                """
        default:
            throw NSError(domain: "LockedBannerCore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unexpected \(method)"])
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}
