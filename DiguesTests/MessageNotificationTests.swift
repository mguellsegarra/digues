import Foundation
import Testing
import UserNotifications

@testable import Digues

struct MessageNotificationTests {
    private let info = MessageNotificationInfo(chatName: "Team", summaryPrefix: "Anna", summaryText: "**hi**")

    @Test func aPreviewNamesTheChatSenderAndProfile() {
        let content = MessageNotification.content(info, accountId: 2, chatId: 10, msgId: 99, profile: "Work", preview: true)
        #expect(content.title == "Team")
        #expect(content.subtitle == "Work")
        #expect(content.body == "Anna: hi")
        #expect(content.threadIdentifier == "2-10")
    }

    @Test func withoutAPreviewTheBannerNamesNoOne() {
        let content = MessageNotification.content(info, accountId: 2, chatId: 10, msgId: 99, profile: "Work", preview: false)
        #expect(content.title.isEmpty)
        #expect(content.subtitle.isEmpty)
        #expect(content.body == String(localized: "New message"))
        #expect(content.threadIdentifier == "2-10")
    }

    /// The extension's banner keeps the push's identifier; withdrawing a deleted message must still find it.
    @Test(arguments: [("2-99", true), ("new-message", true), ("2-99", false)])
    func theMessageOfABannerIsFound(identifier: String, carriesUserInfo: Bool) {
        let content =
            carriesUserInfo
            ? MessageNotification.content(info, accountId: 2, chatId: 10, msgId: 99, profile: nil, preview: true)
            : UNMutableNotificationContent()
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        let message = MessageNotification.message(of: request)
        #expect(message?.accountId == 2)
        #expect(message?.msgId == 99)
    }

    @Test func aReplyBannerIsNoMessage() {
        let content = UNMutableNotificationContent()
        content.userInfo = ["accountId": 2, "chatId": 10]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        #expect(MessageNotification.message(of: request) == nil)
    }

    @Test func onlyOneHolderRunsCoreNetwork() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "core-io-\(UUID()).lock")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try #require(await CoreIOLock.acquire(within: .zero, file: file))
        #expect(await CoreIOLock.acquire(within: .milliseconds(300), file: file) == nil)
        CoreIOLock.release(first)
        let second = try #require(await CoreIOLock.acquire(within: .zero, file: file))
        CoreIOLock.release(second)
    }
}
