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
        var unencrypted: Set<Int> = []
        var isSelfTalk = false
        var isDeviceChat = false
        var canSend = true
        var deletedForAll: [[Int]] = []
        var deletedForMe: [[Int]] = []
        var failDeleteForAll = false
        var seen: [Int] = []
        var forwards: [String] = []
        var setup: [String] = []
        var configs: [String: String] = [:]
        var chatPhotos: [String] = []
        var failingChatPhoto = false
        /// The base64 body `get_http_response` returns.
        var httpBlob = ""
        var texts: [Int: String] = [:]
        /// Webxdc files by message id; `get_chat_media` lists these messages.
        var apps: [Int: String] = [:]
        /// Download state overrides by message id (e.g. "Available").
        var downloadStates: [Int: String] = [:]
        var summaries: [Int: String] = [:]
        /// Emojis by contact id, by message id.
        var reactions: [Int: [Int: [String]]] = [:]
        var failingContactsByIds = false
        var holds: Set<String> = []
        var muted: Set<Int> = []
        var fresh: [Int: Int] = [:]
        var firstUnread: Int?
        var failingFirstUnread = false
        var missingSender = false
        var malformedIds: Set<Int> = []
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
    func setUnencrypted(_ ids: Set<Int>) { state.withLock { $0.unencrypted = ids } }
    func setChatFlags(isSelfTalk: Bool = false, isDeviceChat: Bool = false, canSend: Bool = true) {
        state.withLock {
            $0.isSelfTalk = isSelfTalk
            $0.isDeviceChat = isDeviceChat
            $0.canSend = canSend
        }
    }
    func failDeleteForAll(_ fails: Bool = true) { state.withLock { $0.failDeleteForAll = fails } }
    var deletedForAll: [[Int]] { state.withLock { $0.deletedForAll } }
    var deletedForMe: [[Int]] { state.withLock { $0.deletedForMe } }
    /// Message `id` is a webxdc app with this file.
    func setApp(_ id: Int, file: String) { state.withLock { $0.apps[id] = file } }
    /// Message `id` carries this download state (e.g. "Available").
    func setDownloadState(_ id: Int, _ downloadState: String) { state.withLock { $0.downloadStates[id] = downloadState } }
    func setHTTPBlob(_ blob: String) { state.withLock { $0.httpBlob = blob } }
    func setConfig(_ key: String, _ value: String) { state.withLock { $0.configs[key] = value } }
    func setSummary(_ id: Int, _ text: String) { state.withLock { $0.summaries[id] = text } }
    func setMissingSender(_ on: Bool) { state.withLock { $0.missingSender = on } }
    func setMalformed(_ ids: Set<Int>) { state.withLock { $0.malformedIds = ids } }
    var seen: [Int] { state.withLock { $0.seen } }
    /// Forward requests as "method [params]".
    var forwards: [String] { state.withLock { $0.forwards } }
    /// Profile setup calls in order: "key=value" for set_config, the method name otherwise.
    var setup: [String] { state.withLock { $0.setup } }
    /// The photo parameter of each set_chat_profile_image call, as JSON.
    var chatPhotos: [String] { state.withLock { $0.chatPhotos } }
    func failChatPhoto() { state.withLock { $0.failingChatPhoto = true } }
    /// Message `id` carries `text`; its summary, the whole text core keeps, is `summary`.
    func setText(_ id: Int, _ text: String, summary: String) {
        state.withLock {
            $0.texts[id] = text
            $0.summaries[id] = summary
        }
    }
    /// Message `id` carries these reactions, emojis by contact id.
    func setReactions(_ id: Int, _ byContact: [Int: [String]]) { state.withLock { $0.reactions[id] = byContact } }
    func failContactsByIds() { state.withLock { $0.failingContactsByIds = true } }
    /// Banners skip a muted chat and one with nothing fresh left (read elsewhere); others hold one fresh message.
    func setMuted(_ chatId: Int) { state.withLock { _ = $0.muted.insert(chatId) } }
    func setFresh(_ chatId: Int, _ count: Int) { state.withLock { $0.fresh[chatId] = count } }
    /// What `get_first_unread_message_of_chat` answers; nil once the reader saw everything.
    func setFirstUnread(_ id: Int?) { state.withLock { $0.firstUnread = id } }
    func failFirstUnread(_ fails: Bool) { state.withLock { $0.failingFirstUnread = fails } }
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
            let (fresh, isSelfTalk, isDeviceChat, canSend) = state.withLock {
                ($0.fresh[10] ?? 0, $0.isSelfTalk, $0.isDeviceChat, $0.canSend)
            }
            json =
                ##"{"id":10,"name":"G","color":"#876492","chatType":"\##(type)","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":\##(isSelfTalk),"isDeviceChat":\##(isDeviceChat),"isContactRequest":false,"freshMessageCounter":\##(fresh),"contactIds":[\##(contacts)],"canSend":\##(canSend)}"##
        case "get_contact":
            guard let singleContactId, !failingContactReads.contains(call) else {
                throw CoreError.rpc(code: -1, message: "contact read failed")
            }
            json = """
                {"id":\(singleContactId),"displayName":"Guest","address":"guest@example.org","color":"#876492","status":"","isBlocked":false,
                 "isBot":false,"lastSeen":0}
                """
        case "get_existing_msg_ids":
            let ids = state.withLock { Set($0.ids) }
            json = "[" + (params[1] as? [Int] ?? []).filter(ids.contains).map(String.init).joined(separator: ",") + "]"
        case "get_message_ids", "search_messages":
            json = "[" + state.withLock { $0.ids }.map(String.init).joined(separator: ",") + "]"
        case "get_chat_media":
            json = "[" + state.withLock { $0.apps.keys.sorted() }.map(String.init).joined(separator: ",") + "]"
        case "get_messages":
            let ids = params[1] as? [Int] ?? []
            let (incoming, unencrypted, texts, reactions, apps, downloadStates, missingSender, malformedIds) = state.withLock {
                (
                    $0.incoming, $0.unencrypted, $0.texts, $0.reactions, $0.apps, $0.downloadStates, $0.missingSender,
                    $0.malformedIds
                )
            }
            if missingSender {
                json =
                    "{"
                    + ids.map { "\"\($0)\":{\"kind\":\"loadingError\",\"error\":\"missing sender\"}" }
                    .joined(separator: ",") + "}"
            } else {
                json =
                    "{"
                    + ids.map {
                        if malformedIds.contains($0) {
                            return "\"\($0)\":{\"kind\":\"message\",\"id\":\($0)}"
                        }
                        var message = Self.message(
                            $0, kind: true, incoming: incoming.contains($0), text: texts[$0],
                            showPadlock: !unencrypted.contains($0))
                        if let file = apps[$0] {
                            message = String(message.dropLast()) + ##","file":\##(Self.jsonString(file))}"##
                        }
                        if let downloadState = downloadStates[$0] {
                            message = String(message.dropLast()) + ##","downloadState":\##(Self.jsonString(downloadState))}"##
                        }
                        return "\"\($0)\":" + Self.adding(reactions[$0], to: message)
                    }
                    .joined(separator: ",") + "}"
            }
        case "get_message_reactions":
            let byContact = state.withLock { $0.reactions[params[1] as? Int ?? 0] }
            json = byContact.map(Self.reactionsJSON) ?? "null"
        case "get_contacts_by_ids":
            if state.withLock({ $0.failingContactsByIds }) { throw CoreError.rpc(code: -1, message: "contacts read failed") }
            let ids = params[1] as? [Int] ?? []
            json =
                "{"
                + ids.map {
                    ##""\##($0)":{"id":\##($0),"displayName":"C\##($0)","address":"c\##($0)@example.org","color":"#876492"}"##
                }
                .joined(separator: ",") + "}"
        case "get_message":
            let id = params[1] as? Int ?? 0
            json = Self.message(id, kind: false, incoming: state.withLock { $0.incoming.contains(id) })
        case "get_message_summary_text":
            let id = params[1] as? Int ?? 0
            if id == 900, let draft = state.withLock({ $0.draft }) {
                json = Self.jsonString(draft)
            } else if let summary = state.withLock({ $0.summaries[id] }) {
                json = Self.jsonString(summary)
            } else {
                throw CoreError.rpc(code: -1, message: "no summary")
            }
        case "get_pinned_messages":
            json = "[]"
        case "get_chat_ephemeral_timer":
            json = "604800"
        case "get_all_account_ids":
            json = "[1]"
        case "get_basic_chat_info":
            let id = params[1] as? Int ?? 0
            let muted = state.withLock { $0.muted.contains(id) }
            json =
                ##"{"id":\##(id),"name":"Chat \##(id)","color":"#876492","chatType":"Single","archived":false,"pinned":false,"isMuted":\##(muted),"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false}"##
        case "get_first_unread_message_of_chat":
            if state.withLock({ $0.failingFirstUnread }) { throw CoreError.rpc(code: -1, message: "lookup failed") }
            json = state.withLock { $0.firstUnread }.map(String.init) ?? "null"
        case "get_fresh_msg_cnt":
            json = String(state.withLock { $0.fresh[params[1] as? Int ?? 0] } ?? 1)
        case "get_message_notification_info":
            json = ##"{"chatName":"G","summaryPrefix":"Anna","summaryText":"m\##(params[1] as? Int ?? 0)"}"##
        case "get_draft":
            if failingDraftRead && call == 1 { throw CoreError.rpc(code: -1, message: "draft read failed") }
            if state.withLock({ $0.missingSender }) { throw CoreError.rpc(code: -1, message: "missing sender") }
            let draft = state.withLock { $0.draft }
            json = draft == nil ? "null" : Self.message(900, kind: false, text: draft)
        case "misc_set_draft":
            if state.withLock({ $0.missingSender }) { throw CoreError.rpc(code: -1, message: "missing sender") }
            state.withLock { $0.draft = params[2] as? String }
            json = "null"
        case "remove_draft", "marknoticed_chat":
            json = "null"
        case "get_chatlist_entries":
            // One chat per profile, id 100 + account; nothing archived (flag 0x01).
            json = (params[1] as? Int ?? 0) & 1 == 0 ? "[\(100 + (params[0] as? Int ?? 0))]" : "[]"
        case "get_chatlist_items_by_entries":
            let (missingSender, hasDraft) = state.withLock { ($0.missingSender, $0.draft != nil) }
            let draftFields =
                missingSender && hasDraft
                ? #","lastMessageId":900,"lastMessageType":"Text","summaryStatus":19"#
                : #","summaryStatus":0"#
            json =
                "{"
                + (params[1] as? [Int] ?? []).map { id in
                    """
                    "\(id)":{"kind":"ChatListItem","id":\(id),"name":"c\(id)","color":"#876492","chatType":"Group",\
                    "summaryText1":"","summaryText2":""\(draftFields),"freshMessageCounter":0,"lastUpdated":0,"isGroup":true,\
                    "isDeviceTalk":false,"isSelfTalk":false,"isArchived":false,"isPinned":false,"isMuted":false,"isContactRequest":false}
                    """
                }.joined(separator: ",") + "}"
        case "forward_messages", "forward_messages_to_account":
            state.withLock { $0.forwards.append("\(method) \(params.map { "\($0)" })") }
            json = "null"
        case "set_chat_profile_image":
            if state.withLock({ $0.failingChatPhoto }) { throw CoreError.rpc(code: -1, message: "photo failed") }
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            let photo = String(decoding: try encoder.encode(params[2]), as: UTF8.self)
            state.withLock { $0.chatPhotos.append(photo) }
            json = "null"
        case "get_config":
            let key = params[1] as? String ?? ""
            if let value = state.withLock({ $0.configs[key] }) {
                json = Self.jsonString(value)
            } else {
                json = "null"
            }
        case "set_config":
            let entry = "\(params[1])=\(params[2] as? String ?? "")"
            state.withLock { $0.setup.append(entry) }
            json = "null"
        case "export_backup":
            let dir = params[1] as? String ?? ""
            let passphrase = params[2] as? String ?? ""
            let tarURL = URL(fileURLWithPath: dir).appendingPathComponent("delta-chat-backup-test.tar")
            try Data("fake-backup-payload".utf8).write(to: tarURL)
            state.withLock { $0.setup.append("export_backup:\(passphrase)") }
            json = "null"
        case "import_backup":
            let path = params[1] as? String ?? ""
            let passphrase = params[2] as? String ?? ""
            let payload = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            state.withLock { $0.setup.append("import_backup:\(passphrase):\(payload)") }
            json = "null"
        case "add_or_update_transport":
            state.withLock { $0.setup.append(method) }
            json = "null"
        case "get_http_response":
            json = #"{"blob":\#(Self.jsonString(state.withLock { $0.httpBlob }))}"#
        case "markseen_msgs":
            state.withLock { $0.seen += params[1] as? [Int] ?? [] }
            json = "null"
        case "delete_messages":
            let ids = params[1] as? [Int] ?? []
            state.withLock { $0.deletedForMe.append(ids) }
            json = "null"
        case "delete_messages_for_all":
            if state.withLock({ $0.failDeleteForAll }) {
                throw CoreError.rpc(code: -1, message: "delete for all failed")
            }
            let ids = params[1] as? [Int] ?? []
            state.withLock { $0.deletedForAll.append(ids) }
            json = "null"
        case "send_edit_request", "download_full_message":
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

    /// Core's reaction summary: counts by emoji and emojis by contact.
    private static func reactionsJSON(_ byContact: [Int: [String]]) -> String {
        var counts: [String: (count: Int, own: Bool)] = [:]
        for (contact, emojis) in byContact {
            for emoji in emojis {
                counts[emoji, default: (0, false)].count += 1
                if contact == 1 { counts[emoji]?.own = true }
            }
        }
        let reactions = counts.sorted { $0.key < $1.key }.map {
            ##"{"emoji":\##(jsonString($0.key)),"count":\##($0.value.count),"isFromSelf":\##($0.value.own)}"##
        }
        let contacts = byContact.sorted { $0.key < $1.key }.map {
            "\"\($0.key)\":[" + $0.value.map(jsonString).joined(separator: ",") + "]"
        }
        return
            ##"{"reactionsByContact":{\##(contacts.joined(separator: ","))},"reactions":[\##(reactions.joined(separator: ","))]}"##
    }

    private static func adding(_ reactions: [Int: [String]]?, to message: String) -> String {
        guard let reactions else { return message }
        return String(message.dropLast()) + ##","reactions":\##(reactionsJSON(reactions))}"##
    }

    private static func message(
        _ id: Int, kind: Bool, incoming: Bool = false, text: String? = nil, showPadlock: Bool = true
    ) -> String {
        """
        {\(kind ? #""kind":"message","# : "")"id":\(id),"chatId":10,"fromId":\(incoming ? 5 : 1),"text":\(jsonString(text ?? "m\(id)")),"state":\(incoming ? 10 : 20),"timestamp":\(id),
         "sortTimestamp":\(id),"receivedTimestamp":\(id),"showPadlock":\(showPadlock),
         "sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},
         "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
        """
    }
}
