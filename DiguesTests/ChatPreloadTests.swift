import Foundation
import Testing

@testable import Digues

@MainActor
struct ChatPreloadTests {
    @Test func readyStoreIncludesHeaderAndHistory() async {
        let store = await ChatPreload.load(FakeChatCore(), accountId: 1, chatId: 10, timeout: .seconds(10))
        #expect(store.chat?.id == 10)
        #expect(store.messages.map(\.id) == [1])
    }

    // Holding the first read past the timeout proves the waiting route returns while that load is still running.
    @Test(.timeLimit(.minutes(1))) func cancelledOpenAndReopenOfSameChatKeepTheirOwnStores() async throws {
        let core = FakeChatCore()
        core.hold("get_full_chat_by_id#1")
        let first = Task { await ChatPreload.load(core, accountId: 1, chatId: 10) }
        try await core.waitUntilHeld("get_full_chat_by_id#1")
        first.cancel()

        let reopened = await ChatPreload.load(core, accountId: 1, chatId: 10, timeout: .seconds(10))
        let slow = await first.value
        #expect(reopened !== slow)
        #expect(reopened.chat?.id == 10)
        #expect(slow.chat == nil)

        core.hold("get_pinned_messages#2")  // the reopened load made the first call
        core.release("get_full_chat_by_id#1")
        try await core.waitUntilHeld("get_pinned_messages#2")
        #expect(slow.chat?.id == 10)
        #expect(reopened.messages.map(\.id) == [1])
        core.release("get_pinned_messages#2")
    }
}
