import AppKit
import Chatmail
import Observation

@MainActor @Observable
final class ChatActivity {
    struct Chat: Hashable, Sendable {
        let account: Int
        let id: Int
    }

    enum Kind { case mention, reaction }

    private struct Targets {
        var mentions: [Int] = []
        var reactions: [Int] = []
    }

    private var targets: [Chat: Targets] = [:]

    func ids(_ kind: Kind, in chat: Chat) -> [Int] {
        let targets = targets[chat]
        return kind == .mention ? targets?.mentions ?? [] : targets?.reactions ?? []
    }

    func add(_ ids: [Int], kind: Kind, in chat: Chat) {
        let existing = self.ids(kind, in: chat)
        var known = Set(existing)
        let new = ids.filter { known.insert($0).inserted }
        guard !new.isEmpty else { return }
        switch kind {
        case .mention: targets[chat, default: Targets()].mentions += new
        case .reaction: targets[chat, default: Targets()].reactions += new
        }
    }

    /// Drops the targets the user has already seen on screen.
    func remove(_ ids: Set<Int>, in chat: Chat) {
        guard let old = targets[chat], !ids.isEmpty else { return }
        var current = old
        current.mentions.removeAll(where: ids.contains)
        current.reactions.removeAll(where: ids.contains)
        guard current.mentions != old.mentions || current.reactions != old.reactions else { return }
        targets[chat] = current.mentions.isEmpty && current.reactions.isEmpty ? nil : current
    }

    func clear(_ chat: Chat) {
        if targets[chat] != nil { targets[chat] = nil }
    }

    func take(_ kind: Kind, in chat: Chat) -> Int? {
        guard let id = ids(kind, in: chat).first else { return nil }
        switch kind {
        case .mention: targets[chat]?.mentions.removeFirst()
        case .reaction: targets[chat]?.reactions.removeFirst()
        }
        if targets[chat]?.mentions.isEmpty == true, targets[chat]?.reactions.isEmpty == true {
            targets.removeValue(forKey: chat)
        }
        return id
    }
}

/// Keep the address of IncomingReaction and MsgDeleted before Chatmail decodes them as unknown events without IDs.
/// The normal dispatcher reads the same batch once and continues delivering every event to its observers.
struct ReactionEventClient: CoreClient {
    let client: RPCClient
    let activity: ChatActivity

    struct Batch<R: Decodable & Sendable>: Decodable, Sendable {
        struct Envelope: Decodable {
            struct Event: Decodable {
                let kind: String
                let chatId: Int?
                let msgId: Int?
            }
            let contextId: Int
            let event: Event
        }
        let value: R
        var reactions: [(ChatActivity.Chat, Int)] = []
        var deleted: [WebxdcStore.Key] = []
        init(from decoder: Decoder) throws {
            value = try R(from: decoder)
            var list = try decoder.unkeyedContainer()
            while !list.isAtEnd {
                let element = try list.superDecoder()
                guard let row = try? Envelope(from: element), let id = row.event.msgId else { continue }
                if row.event.kind == "IncomingReaction", let chat = row.event.chatId {
                    reactions.append((.init(account: row.contextId, id: chat), id))
                } else if row.event.kind == "MsgDeleted" {
                    deleted.append(.init(accountId: row.contextId, messageId: id))
                }
            }
        }
    }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as type: R.Type) async throws
        -> R
    {
        let batch = try await client.request(method, params, as: Batch<R>.self)
        if !batch.reactions.isEmpty || !batch.deleted.isEmpty {
            await MainActor.run {
                for (chat, id) in batch.reactions { activity.add([id], kind: .reaction, in: chat) }
                for key in batch.deleted {
                    WebxdcWindow.close(key)
                    WebxdcStore.shared.remove(key)
                }
            }
        }
        return batch.value
    }
}

@MainActor
final class MacNavigationEvents {
    private static var installed: MacNavigationEvents?
    let activity = ChatActivity()
    let events: EventDispatcher
    private let client: RPCClient

    private init(_ client: RPCClient) {
        self.client = client
        events = EventDispatcher(client: ReactionEventClient(client: client, activity: activity))
    }

    static func install(_ session: CoreSession) -> EventDispatcher {
        if let current = current(session) { return current.events }
        let next = MacNavigationEvents(session.client)
        installed = next
        return next.events
    }

    static func current(_ session: CoreSession) -> MacNavigationEvents? {
        installed?.client === session.client ? installed : nil
    }
}

extension CoreSession {
    @MainActor var macEvents: EventDispatcher { MacNavigationEvents.current(self)?.events ?? events }
}
