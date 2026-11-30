import Chatmail
import Foundation
import Synchronization
import Testing
@testable import Digues

@MainActor
struct ChatStoreTests {
    @Test func pageStartKeepsAJumpTargetAndContextLoaded() {
        let ids = Array(1...300)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: nil) == 200)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 250) == 200) // already in the newest page
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 50) == 29) // 20 rows above id 50 (index 49)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 5) == 0)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 999) == 200) // unknown id: newest page
        #expect(ChatStore.pageStart([1, 2], pageSize: 100, including: nil) == 0)
    }

    @Test func partialAttachmentSendReturnsOnlyTheUnsentOnes() async throws {
        let core = FakeChatCore()
        core.failSend(call: 2)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let items = (1...3).map { OutgoingAttachment(url: URL(fileURLWithPath: "/tmp/\($0).jpg"), viewtype: "Image", filename: "\($0).jpg") }

        let unsent = await store.send(items, caption: "hi")
        #expect(unsent.map(\.id) == items.dropFirst().map(\.id))
        #expect(core.calls("send_msg") == 2)

        let retry = await store.send(unsent, caption: "hi")
        #expect(retry.isEmpty)
        #expect(core.calls("send_msg") == 4) // items 2 and 3 only
    }

    @Test func staleReloadDoesNotDropAShownSentMessage() async throws {
        let core = FakeChatCore()
        core.hold("get_messages#1")
        core.hold("get_message_ids#2")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)

        store.reload()
        try await core.waitUntilHeld("get_messages#1") // the load has read ids [1]
        #expect(await store.send("new"))
        #expect(store.messages.map(\.id) == [2])

        core.release("get_messages#1")
        // The reload queued by the send starts after the stale load ended; the sent message must still be there.
        try await core.waitUntilHeld("get_message_ids#2")
        #expect(store.messages.map(\.id) == [2])
        core.release("get_message_ids#2")
        try await waitFor { store.messages.count == 2 }
        #expect(store.messages.map(\.id) == [1, 2])
    }

    @Test func sentTextShowsAsPendingRowThatBecomesTheCoreMessageInPlace() async throws {
        let core = FakeChatCore()
        core.hold("send_msg#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.reload()
        try await waitFor { store.messages.map(\.id) == [1] }

        let send = Task { await store.send("hi") }
        try await core.waitUntilHeld("send_msg#1")
        // Shown before core answers, with the pending (clock) state.
        #expect(store.messages.map(\.id) == [1, -1])
        #expect(store.messages.last?.text == "hi")
        #expect(store.messages.last?.state == 20)
        let pendingKey = HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id

        // A reload while core is still sending keeps the row.
        store.reload()
        try await core.waitUntilHeld("send_msg#1")
        try await waitFor { core.calls("get_message_ids") == 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(store.messages.map(\.id) == [1, -1])

        core.release("send_msg#1")
        #expect(await send.value)
        #expect(store.messages.map(\.id) == [1, 2])
        // Same row key, so the history reconfigures the cell instead of inserting a new one.
        #expect(HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id == pendingKey)
        try await waitFor { core.calls("get_message_ids") == 3 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(store.messages.map(\.id) == [1, 2])
        #expect(HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id == pendingKey)
    }

    @Test func failedSendRemovesThePendingRow() async throws {
        let core = FakeChatCore()
        core.failSend(call: 1)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.reload()
        try await waitFor { store.messages.map(\.id) == [1] }

        #expect(await store.send("lost") == false)
        #expect(store.messages.map(\.id) == [1])
        #expect(store.error != nil)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(1)) }
        #expect(condition())
    }
}

/// Core double for one group chat (id 10): `send_msg` appends a new message id.
final class FakeChatCore: CoreClient {
    private struct State {
        var ids = [1]
        var calls: [String: Int] = [:]
        var failingSends: Set<Int> = []
        var holds: Set<String> = []
        var held: [String: CheckedContinuation<Void, Never>] = [:]
    }
    private let state = Mutex(State())

    func failSend(call: Int) { state.withLock { _ = $0.failingSends.insert(call) } }
    func hold(_ key: String) { state.withLock { _ = $0.holds.insert(key) } }
    func calls(_ method: String) -> Int { state.withLock { $0.calls[method] ?? 0 } }
    func release(_ key: String) { state.withLock { $0.held.removeValue(forKey: key) }?.resume() }

    func waitUntilHeld(_ key: String) async throws {
        for _ in 0..<2000 where state.withLock({ $0.held[key] == nil }) { try await Task.sleep(for: .milliseconds(1)) }
        #expect(state.withLock { $0.held[key] != nil }, "\(key) never ran")
    }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable],
                                          as: R.Type) async throws -> R {
        let (call, shouldHold) = state.withLock { state in
            state.calls[method, default: 0] += 1
            let call = state.calls[method]!
            return (call, state.holds.contains("\(method)#\(call)"))
        }
        if shouldHold {
            await withCheckedContinuation { continuation in state.withLock { $0.held["\(method)#\(call)"] = continuation } }
        }
        let json: String
        switch method {
        case "get_full_chat_by_id":
            json = ##"{"id":10,"name":"G","color":"#876492","chatType":"Group","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[],"canSend":true}"##
        case "get_message_ids":
            json = "[" + state.withLock { $0.ids }.map(String.init).joined(separator: ",") + "]"
        case "get_messages":
            let ids = params[1] as? [Int] ?? []
            json = "{" + ids.map { "\"\($0)\":\(Self.message($0, kind: true))" }.joined(separator: ",") + "}"
        case "get_message":
            json = Self.message(params[1] as? Int ?? 0, kind: false)
        case "get_pinned_messages":
            json = "[]"
        case "send_msg":
            if state.withLock({ $0.failingSends.contains(call) }) { throw CoreError.rpc(code: -1, message: "send failed") }
            json = String(state.withLock { state in
                state.ids.append((state.ids.last ?? 0) + 1)
                return state.ids.last!
            })
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }

    private static func message(_ id: Int, kind: Bool) -> String {
        """
        {\(kind ? #""kind":"message","# : "")"id":\(id),"chatId":10,"fromId":1,"text":"m\(id)","state":20,"timestamp":\(id),
         "sortTimestamp":\(id),"receivedTimestamp":\(id),
         "sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},
         "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
        """
    }
}
