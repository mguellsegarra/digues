import Chatmail
import Foundation
import Synchronization
import Testing

@testable import Digues

@MainActor @Suite(.timeLimit(.minutes(1)))
struct ChatStoreTests {
    @Test func pageStartKeepsAJumpTargetAndContextLoaded() {
        let ids = Array(1...300)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: nil) == 200)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 250) == 200)  // already in the newest page
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 50) == 29)  // 20 rows above id 50 (index 49)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 5) == 0)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 999) == 200)  // unknown id: newest page
        #expect(ChatStore.pageStart([1, 2], pageSize: 100, including: nil) == 0)
    }

    @Test func partialAttachmentSendReturnsOnlyTheUnsentOnes() async throws {
        let core = FakeChatCore()
        core.failSend(call: 2)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let items = (1...3).map {
            OutgoingAttachment(url: URL(fileURLWithPath: "/tmp/\($0).jpg"), viewtype: "Image", filename: "\($0).jpg")
        }

        let unsent = await store.send(items, caption: "hi")
        #expect(unsent.map(\.id) == items.dropFirst().map(\.id))
        #expect(core.calls("send_msg") == 2)

        let retry = await store.send(unsent, caption: "hi")
        #expect(retry.isEmpty)
        #expect(core.calls("send_msg") == 4)  // items 2 and 3 only
    }

    @Test func removedLinkPreviewStaysOffTheSentMessageOnly() async throws {
        let suite = "ChatStoreTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ChatStore(client: FakeChatCore(), accountId: 1, chatId: 10, linkPreviewDefaults: defaults)
        #expect(await store.send("https://example.org", hidesLinkPreview: true))
        let sent = try #require(store.messages.last?.id)

        #expect(LinkPreviewStore.isHidden(accountId: 1, messageId: sent, in: defaults))
        #expect(!LinkPreviewStore.isHidden(accountId: 2, messageId: sent, in: defaults))
        #expect(!LinkPreviewStore.isHidden(accountId: 1, messageId: -1, in: defaults))  // the pending row's entry is gone
    }

    @Test func aSentLinkPreviewGoesAsThePictureWithTheTextAsCaption() async throws {
        let core = FakeChatCore()
        core.hold("send_msg#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let preview = LinkPreview(
            url: URL(string: "https://example.org")!, site: "example.org", title: "Example", imageFile: "abc.jpg",
            imageWidth: 600, imageHeight: 300)
        let send = Task { await store.send("look https://example.org", linkPreview: preview) }
        try await core.waitUntilHeld("send_msg#1")

        let pending = try #require(store.messages.last)
        #expect(pending.viewType == "Image")
        #expect(pending.file == LinkPreviewStore.directory.appendingPathComponent("abc.jpg").path)
        #expect(pending.dimensionsWidth == 600 && pending.dimensionsHeight == 300)

        core.release("send_msg#1")
        #expect(await send.value)
        let data = try #require(core.sent.first)
        #expect(data.viewtype == "Image")
        #expect(data.file == pending.file)
        #expect(data.text == "look https://example.org")
    }

    @Test func aFailedContactRefreshKeepsTheLoadedProfile() async throws {
        let core = FakeChatCore(singleContactId: 7, failingContactReads: [2])
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        let peer = try #require(store.peer)
        await store.loadNow()
        #expect(core.calls("get_contact") == 2)
        #expect(store.peer == peer)
    }

    @Test func staleReloadDoesNotDropAShownSentMessage() async throws {
        let core = FakeChatCore()
        core.hold("get_messages#1")
        core.hold("get_message_ids#2")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)

        store.reload()
        try await core.waitUntilHeld("get_messages#1")  // the load has read ids [1]
        #expect(await store.send("new"))
        #expect(store.messages.map(\.id) == [2])

        core.hold("get_pinned_messages#1")
        core.release("get_messages#1")
        // The reload queued by the send starts after the stale load ended; the sent message must still be there.
        try await core.waitUntilHeld("get_message_ids#2")
        #expect(store.messages.map(\.id) == [2])
        core.release("get_message_ids#2")
        // A load asks for pinned messages right after it assigns the list.
        try await core.waitUntilHeld("get_pinned_messages#1")
        #expect(store.messages.map(\.id) == [1, 2])
        core.release("get_pinned_messages#1")
    }

    @Test func messageSentDuringMediaPreparationSurvivesTheStaleLoad() async throws {
        let core = FakeChatCore()
        core.hold("prepare_media#1")
        core.hold("get_pinned_messages#1")
        let store = ChatStore(
            client: core, accountId: 1, chatId: 10,
            prepareMedia: { _ in await core.checkpoint("prepare_media") })

        store.reload()
        try await core.waitUntilHeld("prepare_media#1")  // the load has its messages [1] but hasn't assigned them
        #expect(await store.send("new"))
        core.release("prepare_media#1")
        try await core.waitUntilHeld("get_pinned_messages#1")  // the first load that assigned a list
        #expect(store.messages.map(\.id) == [1, 2])
        core.release("get_pinned_messages#1")
    }

    @Test func sentTextShowsAsPendingRowThatBecomesTheCoreMessageInPlace() async throws {
        let core = FakeChatCore()
        core.hold("send_msg#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1])

        let send = Task { await store.send("hi") }
        try await core.waitUntilHeld("send_msg#1")
        // Shown before core answers, with the pending (clock) state.
        #expect(store.messages.map(\.id) == [1, -1])
        #expect(store.messages.last?.text == "hi")
        #expect(store.messages.last?.state == 20)
        let pendingKey = HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id

        // A reload while core is still sending keeps the row.
        core.hold("get_pinned_messages#2")
        store.reload()
        try await core.waitUntilHeld("get_pinned_messages#2")
        #expect(store.messages.map(\.id) == [1, -1])
        core.release("get_pinned_messages#2")

        core.hold("get_pinned_messages#3")
        core.release("send_msg#1")
        #expect(await send.value)
        #expect(store.messages.map(\.id) == [1, 2])
        // Same row key, so the history reconfigures the cell instead of inserting a new one.
        #expect(HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id == pendingKey)
        try await core.waitUntilHeld("get_pinned_messages#3")
        #expect(store.messages.map(\.id) == [1, 2])
        #expect(HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id == pendingKey)
        core.release("get_pinned_messages#3")
    }

    @Test func aDistantJumpLoadsOnePageAndReturningLoadsTheNewestOne() async {
        let core = FakeChatCore()
        core.setIds(Array(1...500))
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(401...500))

        store.include(50)
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(30...129))
        #expect(store.hasNewer)

        // The end of the page moves it on, keeping the rows above the end.
        store.reachedEnd()
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(109...208))

        store.showNewest()
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(401...500))
        #expect(!store.hasNewer)
        core.setIds(Array(1...501))
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(402...501))
    }

    @Test func sendingFromAJumpShowsTheNewestPage() async {
        let core = FakeChatCore()
        core.setIds(Array(1...500))
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        store.include(50)
        await store.loadNow()

        #expect(await store.send("hi"))
        await store.loadNow()
        #expect(!store.hasNewer)
        #expect(store.messages.last?.id == 501)
        #expect(store.messages.first?.id ?? 0 > 400)
    }

    @Test func eventDuringPreloadEndsWithTheNewerState() async throws {
        let core = FakeChatCore()
        core.hold("get_messages#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let preload = Task { await store.loadNow() }
        try await core.waitUntilHeld("get_messages#1")  // the preload has read ids [1]
        core.setIds([1, 2])
        store.reload()
        core.release("get_messages#1")
        await preload.value
        #expect(store.messages.map(\.id) == [1, 2])
        #expect(core.calls("get_message_ids") == 2)  // one trailing refresh
    }

    @Test func draftSeedsOnceAndIsRemovedAfterASend() async {
        let core = FakeChatCore()
        core.setDraft("from a link")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.draft == "from a link")
        await store.loadNow()
        #expect(core.calls("get_draft") == 1)

        core.failSend(call: 1)
        #expect(await store.send("lost") == false)
        #expect(core.calls("remove_draft") == 0)
        #expect(await store.send("from a link"))
        #expect(core.calls("remove_draft") == 1)
        #expect(store.draft == nil)
    }

    @Test func leavingSavesTheDraftOnlyWhenItChanged() async {
        let core = FakeChatCore()
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        await store.saveDraft("  ", replyingTo: nil)
        #expect(core.calls("misc_set_draft") == 0 && core.calls("remove_draft") == 0)
        await store.saveDraft("half typed ", replyingTo: nil)
        await store.saveDraft("half typed", replyingTo: nil)
        #expect(core.calls("misc_set_draft") == 1)
        #expect(store.draft == "half typed")

        await store.saveDraft("", replyingTo: nil)
        #expect(core.calls("remove_draft") == 1)
        #expect(store.draft == nil)
    }

    @Test func failedSendRemovesThePendingRow() async throws {
        let core = FakeChatCore()
        core.failSend(call: 1)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1])

        #expect(await store.send("lost") == false)
        #expect(store.messages.map(\.id) == [1])
        #expect(store.error != nil)
    }
}

/// Core double for one group chat (id 10): `send_msg` appends a new message id.
final class FakeChatCore: CoreClient {
    private let singleContactId: Int?
    private let failingContactReads: Set<Int>

    init(singleContactId: Int? = nil, failingContactReads: Set<Int> = []) {
        self.singleContactId = singleContactId
        self.failingContactReads = failingContactReads
    }

    private struct State {
        var ids = [1]
        var draft: String?
        var calls: [String: Int] = [:]
        var failingSends: Set<Int> = []
        var sent: [MessageData] = []
        var holds: Set<String> = []
        var held: [String: CheckedContinuation<Void, Never>] = [:]
        var signals: [String: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)] = [:]

        /// Yields once the call named `key` is held.
        mutating func signal(_ key: String) -> (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation) {
            if let signal = signals[key] { return signal }
            let signal = AsyncStream<Void>.makeStream()
            signals[key] = signal
            return signal
        }
    }
    private let state = Mutex(State())

    func setIds(_ ids: [Int]) { state.withLock { $0.ids = ids } }
    func setDraft(_ text: String) { state.withLock { $0.draft = text } }
    func failSend(call: Int) { state.withLock { _ = $0.failingSends.insert(call) } }
    func hold(_ key: String) { state.withLock { _ = $0.holds.insert(key) } }
    func calls(_ method: String) -> Int { state.withLock { $0.calls[method] ?? 0 } }
    var sent: [MessageData] { state.withLock { $0.sent } }
    func release(_ key: String) { state.withLock { $0.held.removeValue(forKey: key) }?.resume() }

    /// Returns once `key` is held; the test's time limit cancels the wait and fails it if the call never runs.
    func waitUntilHeld(_ key: String) async throws {
        let stream = state.withLock { $0.signal(key).stream }
        var iterator = stream.makeAsyncIterator()
        try #require(await iterator.next() != nil, "\(key) never ran")
    }

    /// Counts a call named `method` and suspends it if a test holds that one. Returns the call's number.
    @discardableResult
    func checkpoint(_ method: String) async -> Int {
        let (call, shouldHold) = state.withLock { state in
            state.calls[method, default: 0] += 1
            let call = state.calls[method]!
            return (call, state.holds.contains("\(method)#\(call)"))
        }
        if shouldHold {
            let key = "\(method)#\(call)"
            await withCheckedContinuation { continuation in
                state.withLock {
                    $0.held[key] = continuation
                    $0.signal(key).continuation.yield()
                }
            }
        }
        return call
    }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable],
        as: R.Type
    ) async throws -> R {
        let call = await checkpoint(method)
        let json: String
        switch method {
        case "get_full_chat_by_id":
            let type = singleContactId == nil ? "Group" : "Single"
            let contacts = singleContactId.map(String.init) ?? ""
            json =
                ##"{"id":10,"name":"G","color":"#876492","chatType":"\##(type)","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[\##(contacts)],"canSend":true}"##
        case "get_contact":
            guard let singleContactId, !failingContactReads.contains(call) else {
                throw CoreError.rpc(code: -1, message: "contact read failed")
            }
            json = """
                {"id":\(singleContactId),"displayName":"Guest","address":"guest@example.org","status":"","isBlocked":false,
                 "isBot":false,"e2eeAvail":true,"lastSeen":0}
                """
        case "get_message_ids", "search_messages":
            json = "[" + state.withLock { $0.ids }.map(String.init).joined(separator: ",") + "]"
        case "get_messages":
            let ids = params[1] as? [Int] ?? []
            json = "{" + ids.map { "\"\($0)\":\(Self.message($0, kind: true))" }.joined(separator: ",") + "}"
        case "get_message":
            json = Self.message(params[1] as? Int ?? 0, kind: false)
        case "get_pinned_messages":
            json = "[]"
        case "get_draft":
            json =
                state.withLock { $0.draft } == nil
                ? "null"
                : Self.message(900, kind: false)
                    .replacingOccurrences(of: "m900", with: state.withLock { $0.draft ?? "" })
        case "remove_draft", "misc_set_draft":
            json = "null"
        case "send_msg":
            if state.withLock({ $0.failingSends.contains(call) }) { throw CoreError.rpc(code: -1, message: "send failed") }
            json = String(
                state.withLock { state in
                    if let data = params[2] as? MessageData { state.sent.append(data) }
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
