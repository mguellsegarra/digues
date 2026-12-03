import AppKit
import Chatmail
import Foundation
import Testing
import UserNotifications

@testable import Digues

@MainActor
struct NotificationAvatarTests {
    private func group() throws -> ChatInfo {
        let json =
            ##"{"id":10,"name":"Design Team","color":"#876492","chatType":"Group","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[],"canSend":true,"isUnpromoted":false,"isProtected":false,"isEncrypted":true}"##
        return try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
    }

    @Test func aChatWithoutAPhotoGetsAnInitialsPicture() throws {
        let png = try #require(AppModel().initialsAvatar(group()))
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.pixelsWide >= 120 && image.pixelsHigh == image.pixelsWide)
    }

    @Test(arguments: ["", "Office"])
    func groupNotificationKeepsItsConversationAndProfileRoute(profileName: String) async throws {
        let chat = try group()
        let content = UNMutableNotificationContent()
        content.title = chat.name
        content.subtitle = profileName
        content.body = "Review at noon"
        content.threadIdentifier = "7-10"
        content.userInfo = ["accountId": 7, "chatId": 10]

        let intent = await AppModel().messageNotificationIntent(for: content, accountId: 7, chat: chat, sender: "Anna")
        #expect(intent.speakableGroupName?.spokenPhrase == (profileName.isEmpty ? "Design Team" : "Design Team · Office"))
        #expect(intent.sender?.displayName == "Anna")
        // The system keeps donations after the message is gone.
        #expect(intent.content == nil)
        #expect(intent.conversationIdentifier == content.threadIdentifier)
        #expect(intent.recipients?.contains { $0.personHandle?.value == "me-7" } == true)

        let shown = try content.updating(from: intent)
        #expect(shown.threadIdentifier == content.threadIdentifier)
        #expect(shown.userInfo["accountId"] as? Int == 7)
        #expect(shown.userInfo["chatId"] as? Int == 10)
    }
}
