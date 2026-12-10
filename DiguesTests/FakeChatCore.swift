import Chatmail
import Foundation
import Synchronization
import Testing

/// Core double for one group chat (id 10): `send_msg` appends a new message id.
final class FakeChatCore: CoreClient {
    private let singleContactId: Int?
    private let failingContactReads: Set<Int>
    private let failingDraftRead: Bool

    init(singleContactId: Int? = nil, failingContactReads: Set<Int> = [], failingDraftRead: Bool = false) {
        self.failingDraftRead = failingDraftRead
        self.singleContactId = singleContactId
        self.failingContactReads = failingContactReads
    }

    private struct State {
        var ids = [1]
        var draft: String?
        var calls: [String: Int] = [:]
        var failingSends: Set<Int> = []
        var sent: [MessageData] = []
        var incoming: Set<Int> = []
        var seen: [Int] = []
        var texts: [Int: String] = [:]
        var summaries: [Int: String] = [:]
        var holds: Set<String> = []
        var muted: Set<Int> = []
        var fresh: [Int: Int] = [:]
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
    /// Messages with these ids arrive from a contact, still fresh.
    func setIncoming(_ ids: Set<Int>) { state.withLock { $0.incoming = ids } }
    var seen: [Int] { state.withLock { $0.seen } }
    /// Message `id` carries `text`; its summary, the whole text core keeps, is `summary`.
    func setText(_ id: Int, _ text: String, summary: String) {
        state.withLock {
            $0.texts[id] = text
            $0.summaries[id] = summary
        }
    }
    /// Banners skip a muted chat and one with nothing fresh left (read elsewhere); others hold one fresh message.
    func setMuted(_ chatId: Int) { state.withLock { _ = $0.muted.insert(chatId) } }
    func setFresh(_ chatId: Int, _ count: Int) { state.withLock { $0.fresh[chatId] = count } }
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
        case "place_outgoing_call":
            try Task.checkCancellation()
            json = "42"
        case "end_call": json = "null"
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
            let (incoming, texts) = state.withLock { ($0.incoming, $0.texts) }
            json =
                "{"
                + ids.map { "\"\($0)\":\(Self.message($0, kind: true, incoming: incoming.contains($0), text: texts[$0]))" }
                .joined(separator: ",") + "}"
        case "get_message":
            let id = params[1] as? Int ?? 0
            json = Self.message(id, kind: false, incoming: state.withLock { $0.incoming.contains(id) })
        case "get_message_summary_text":
            let id = params[1] as? Int ?? 0
            guard let summary = state.withLock({ $0.summaries[id] }) else {
                throw CoreError.rpc(code: -1, message: "no summary")
            }
            json = Self.jsonString(summary)
        case "get_pinned_messages":
            json = "[]"
        case "get_all_account_ids":
            json = "[1]"
        case "get_basic_chat_info":
            let id = params[1] as? Int ?? 0
            let muted = state.withLock { $0.muted.contains(id) }
            json =
                ##"{"id":\##(id),"name":"Chat \##(id)","color":"#876492","chatType":"Single","archived":false,"pinned":false,"isMuted":\##(muted),"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false}"##
        case "get_fresh_msg_cnt":
            json = String(state.withLock { $0.fresh[params[1] as? Int ?? 0] } ?? 1)
        case "get_message_notification_info":
            json = ##"{"chatName":"G","summaryPrefix":"Anna","summaryText":"m\##(params[1] as? Int ?? 0)"}"##
        case "get_draft":
            if failingDraftRead && call == 1 { throw CoreError.rpc(code: -1, message: "draft read failed") }
            json =
                state.withLock { $0.draft } == nil
                ? "null"
                : Self.message(900, kind: false)
                    .replacingOccurrences(of: "m900", with: state.withLock { $0.draft ?? "" })
        case "remove_draft", "misc_set_draft", "marknoticed_chat":
            json = "null"
        case "markseen_msgs":
            state.withLock { $0.seen += params[1] as? [Int] ?? [] }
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

    private static func jsonString(_ text: String) -> String {
        String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }

    private static func message(_ id: Int, kind: Bool, incoming: Bool = false, text: String? = nil) -> String {
        """
        {\(kind ? #""kind":"message","# : "")"id":\(id),"chatId":10,"fromId":\(incoming ? 5 : 1),"text":\(jsonString(text ?? "m\(id)")),"state":\(incoming ? 10 : 20),"timestamp":\(id),
         "sortTimestamp":\(id),"receivedTimestamp":\(id),
         "sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},
         "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
        """
    }
}
