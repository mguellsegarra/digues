import Chatmail
import SwiftUI

@MainActor @Observable
final class ChatListStore {
    enum Row: Identifiable, Equatable {
        case chat(ChatListItem)
        /// "Archived Chats" row: unread count and the names of the newest archived chats.
        case archive(unread: Int, names: [String])

        var id: String {
            switch self {
            case .chat(let item): "chat-\(item.id)"
            case .archive: "archive"
            }
        }

        var chat: ChatListItem? { if case .chat(let item) = self { item } else { nil } }

        static func == (a: Row, b: Row) -> Bool {
            switch (a, b) {
            case let (.chat(x), .chat(y)): x.id == y.id && x.lastUpdated == y.lastUpdated && x.summaryText2 == y.summaryText2
                && x.summaryText1 == y.summaryText1 && x.freshMessageCounter == y.freshMessageCounter
                && x.isPinned == y.isPinned && x.isMuted == y.isMuted && x.summaryStatus == y.summaryStatus
                && x.name == y.name && x.avatarPath == y.avatarPath
            case let (.archive(u1, n1), .archive(u2, n2)): u1 == u2 && n1 == n2
            default: false
            }
        }
    }

    let accountId: Int
    /// The Archived Chats screen lists only archived chats (DC_GCL_ARCHIVED_ONLY).
    let archived: Bool
    private(set) var rows: [Row] = []
    private(set) var isLoaded = false
    /// Unread messages in unmuted chats of the whole list, search or not (the Chats tab badge).
    private(set) var unread = 0
    private(set) var error: String?
    /// Chat search: core matches chat names and message text.
    var query = "" { didSet { if query != oldValue { reload() } } }
    let client: any CoreClient
    private let reloader = Coalescer()

    init(client: any CoreClient, accountId: Int, archived: Bool = false) {
        self.client = client
        self.accountId = accountId
        self.archived = archived
    }

    func handle(_ event: CoreEvent) {
        guard event.contextId == accountId || event.kind == .overflow else { return }
        switch event.kind {
        case .chatlistChanged, .chatlistItemChanged, .msgsChanged, .incomingMsg, .incomingMsgBunch, .msgsNoticed,
             .msgDelivered, .msgRead, .msgFailed, .chatModified, .reactionsChanged, .overflow, .unknown("ContactsChanged"):
            reload()
        default: break
        }
    }

    func reload() { reloader.run { await self.load() } }

    private func load() async {
        do {
            let search = query.trimmingCharacters(in: .whitespaces)
            let flags = archived ? 0x01 : nil // DC_GCL_ARCHIVED_ONLY
            let entries = try await client.getChatlistEntries(accountId: accountId, listFlags: flags,
                                                              queryString: search.isEmpty ? nil : search)
            let items = try await client.getChatlistItemsByEntries(accountId: accountId, entries: entries)
            var archiveRow: Row?
            var chats: [Row] = []
            for id in entries {
                switch items[id] {
                case .chat(let item): chats.append(.chat(item))
                case .archiveLink(let unread): archiveRow = .archive(unread: unread, names: try await archivedNames())
                case .error, nil: break
                }
            }
            // Core appends the archive link; it goes on top of the list.
            let newRows = (archiveRow.map { [$0] } ?? []) + chats
            if search.isEmpty {
                unread = Self.unread(chats)
            } else {
                let all = try await client.getChatlistEntries(accountId: accountId, listFlags: flags)
                let allItems = try await client.getChatlistItemsByEntries(accountId: accountId, entries: all)
                unread = Self.unread(all.compactMap { if case .chat(let item) = allItems[$0] { .chat(item) } else { nil } })
            }
            if newRows != rows {
                withAnimation(isLoaded ? DiguesMotion.standardSpring : nil) { rows = newRows }
            }
            isLoaded = true
            error = nil
        } catch {
            self.error = String(describing: error)
        }
    }

    /// Unread messages in unmuted chats (the default badge).
    static func unread(_ rows: [Row]) -> Int {
        rows.reduce(0) { sum, row in
            guard let chat = row.chat, !chat.isMuted else { return sum }
            return sum + chat.freshMessageCounter
        }
    }

    private func archivedNames() async throws -> [String] {
        let ids = try await client.getChatlistEntries(accountId: accountId, listFlags: 0x01)
        let items = try await client.getChatlistItemsByEntries(accountId: accountId, entries: Array(ids.prefix(4)))
        return ids.prefix(4).compactMap { if case .chat(let item) = items[$0] { item.name } else { nil } }
    }

    // MARK: Actions (core JSON-RPC; chatmail-swift has no typed wrappers for these yet)

    func setPinned(_ chat: ChatListItem, _ pinned: Bool) { setVisibility(chat.id, pinned ? "Pinned" : "Normal") }
    func setArchived(_ chatId: Int, _ archived: Bool) { setVisibility(chatId, archived ? "Archived" : "Normal") }

    func setMuted(_ chat: ChatListItem, _ muted: Bool) {
        run("set_chat_mute_duration", [accountId, chat.id, ["kind": muted ? "Forever" : "NotMuted"]])
    }

    func delete(_ chatId: Int) { run("delete_chat", [accountId, chatId]) }

    func toggleRead(_ chat: ChatListItem) {
        if chat.freshMessageCounter > 0 {
            run("marknoticed_chat", [accountId, chat.id])
        } else {
            run("markfresh_chat", [accountId, chat.id])
        }
    }

    func markRead(_ chatIds: [Int]) {
        for id in chatIds { run("marknoticed_chat", [accountId, id]) }
    }

    func markAllRead() {
        if archived {
            markRead(rows.compactMap(\.chat?.id))
        } else {
            run("marknoticed_all_chats", [accountId])
        }
    }

    func markArchiveRead() {
        let (client, accountId) = (client, accountId)
        Task {
            let ids = (try? await client.getChatlistEntries(accountId: accountId, listFlags: 0x01)) ?? []
            markRead(ids)
        }
    }

    private func setVisibility(_ chatId: Int, _ visibility: String) {
        run("set_chat_visibility", [accountId, chatId, visibility])
    }

    private func run(_ method: String, _ params: [any Encodable & Sendable]) {
        let client = client
        Task {
            do {
                _ = try await client.request(method, params, as: Int?.self) // these return null
                reload()
            } catch {
                self.error = String(describing: error)
            }
        }
    }
}

/// Runs at most one reload at a time; requests made meanwhile collapse into one more run.
@MainActor
final class Coalescer {
    private var running = false
    private var pending = false

    func run(_ work: @escaping @MainActor () async -> Void) {
        if running { pending = true; return }
        running = true
        Task {
            repeat {
                pending = false
                await work()
            } while pending
            running = false
        }
    }
}
