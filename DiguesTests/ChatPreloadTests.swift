import Foundation
import Testing
@testable import Digues

@MainActor
struct ChatPreloadTests {
    @Test func loadedChatIsHandedOverOnce() async {
        await ChatPreload.load(FakeChatCore(), accountId: 1, chatId: 10, timeout: .seconds(10))
        let store = ChatPreload.take(accountId: 1, chatId: 10)
        #expect(store?.chat?.id == 10)
        #expect(store?.messages.map(\.id) == [1])
        #expect(ChatPreload.take(accountId: 1, chatId: 10) == nil)
    }

    @Test func slowLoadReturnsAtTheTimeout() async throws {
        let core = FakeChatCore()
        core.hold("get_full_chat_by_id#1")
        let start = ContinuousClock.now
        await ChatPreload.load(core, accountId: 1, chatId: 11) // its own key: the tests run in parallel
        #expect(ContinuousClock.now - start < .seconds(1))
        let store = try #require(ChatPreload.take(accountId: 1, chatId: 11))
        #expect(store.chat == nil)
        // The load goes on after the push and fills the same store.
        core.release("get_full_chat_by_id#1")
        for _ in 0..<2000 where store.chat == nil { try await Task.sleep(for: .milliseconds(1)) }
        #expect(store.chat?.id == 10)
    }
}
