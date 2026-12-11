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
}
