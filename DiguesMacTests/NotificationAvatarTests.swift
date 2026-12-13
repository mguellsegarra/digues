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
        let png = try #require(NotificationAvatarRenderer.initialsPNG(for: group()))
        let image = try #require(NSBitmapImageRep(data: png))
        #expect(image.pixelsWide == 240 && image.pixelsHigh == 240)
    }

    @Test(arguments: [nil as String?, "Office"])
    func groupNotificationKeepsItsConversationAndProfileRoute(profileName: String?) async throws {
        let chat = try group()
        let sender = NotificationSender(id: 42, name: "Anna", color: "#4CAF50", profileImage: nil)
        let content = UNMutableNotificationContent()
        content.title = profileName.map { "\(chat.name) → \($0)" } ?? chat.name
        content.subtitle = "Anna"
        content.body = "Review at noon"
        content.threadIdentifier = "7-10"
        content.userInfo = ["accountId": 7, "chatId": 10]

        let intents = await AppModel().messageNotificationIntents(
            for: content, accountId: 7, chat: chat, sender: sender, profile: profileName)
        #expect(intents.donated.sender?.displayName == "Anna")
        #expect(intents.donated.speakableGroupName?.spokenPhrase == "Design Team")
        #expect(intents.displayed.sender?.displayName == "Anna")
        #expect(
            intents.displayed.speakableGroupName?.spokenPhrase == (profileName == nil ? "Design Team" : "Design Team → Office"))
        #expect(intents.displayed.sender?.image != nil)
        // The system keeps donations after the message is gone.
        #expect(intents.donated.content == nil)
        #expect(intents.displayed.content == nil)
        #expect(intents.displayed.conversationIdentifier == content.threadIdentifier)
        #expect(intents.displayed.recipients?.count == 2)
        #expect(intents.displayed.recipients?.contains { $0.personHandle?.value == "me-7" } == true)

        let shown = try content.updating(from: intents.displayed)
        #expect(shown.threadIdentifier == content.threadIdentifier)
        #expect(shown.userInfo["accountId"] as? Int == 7)
        #expect(shown.userInfo["chatId"] as? Int == 10)
    }
}
