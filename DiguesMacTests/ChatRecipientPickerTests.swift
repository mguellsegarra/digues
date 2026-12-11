import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor @Suite(.timeLimit(.minutes(1)))
struct ChatRecipientPickerTests {
    @Test func switchingProfileDropsALateLoadForThePreviousOneAndForwardsAcrossProfiles() async throws {
        let core = FakeChatCore()
        let choices = ChatRecipientChoices(client: core, accountId: 1, chats: [])
        core.hold("get_chatlist_entries#1")
        let stale = choices.show(2)
        try await core.waitUntilHeld("get_chatlist_entries#1")
        await choices.show(3).value
        #expect(choices.accountId == 3)
        #expect(choices.chats.map(\.id) == [103])

        core.release("get_chatlist_entries#1")
        await stale.value
        #expect(choices.chats.map(\.id) == [103])

        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let chat = try #require(choices.chats.first)
        #expect(await store.forward([2, 3], to: chat.id, in: choices.accountId))
        #expect(core.forwards == [#"forward_messages_to_account ["1", "[2, 3]", "3", "103"]"#])
    }

    /// Forwarding to a channel someone else sends to ends in a core error, so it isn't offered.
    @Test(arguments: [
        ("Group", false, false, true), ("InBroadcast", false, false, false), ("Single", true, false, false),
        ("Single", false, true, false),
    ])
    func onlyChatsThatCanReceiveAreOffered(type: String, deviceTalk: Bool, request: Bool, offered: Bool) throws {
        let json = """
            {"id":20,"name":"c","color":"#876492","chatType":"\(type)","summaryText1":"","summaryText2":"","summaryStatus":0,\
            "freshMessageCounter":0,"lastUpdated":0,"isGroup":false,"isDeviceTalk":\(deviceTalk),"isSelfTalk":false,\
            "isArchived":false,"isPinned":false,"isMuted":false,"isContactRequest":\(request)}
            """
        let item = try JSONDecoder().decode(ChatListItem.self, from: Data(json.utf8))
        #expect(item.canReceiveForward == offered)
    }
}
