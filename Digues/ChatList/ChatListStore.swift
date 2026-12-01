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
            case let (.chat(x), .chat(y)):
                x.id == y.id && x.lastUpdated == y.lastUpdated && x.summaryText2 == y.summaryText2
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
    /// Newest archived chats, for the Archived Chats row and its long-press preview.
    private(set) var archivedTop: [ChatListItem] = []
    /// Bumped by each local edit of `rows`; a load that started before it is stale and dropped.
    private var edits = 0
    /// Chats a running archive or delete is taking out; loads leave them out until core is done with all of them.
    private var leaving: Set<Int> = []
    /// The Archived Chats row shows only while pulled down; remembered per profile.
    var archiveHidden: Bool {
        didSet { UserDefaults.standard.set(archiveHidden, forKey: Self.archiveHiddenKey(accountId)) }
    }

    init(client: any CoreClient, accountId: Int, archived: Bool = false) {
        self.client = client
        self.accountId = accountId
        self.archived = archived
        archiveHidden = UserDefaults.standard.bool(forKey: Self.archiveHiddenKey(accountId))
    }

    static func archiveHiddenKey(_ accountId: Int) -> String { "archiveHidden.\(accountId)" }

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

    func item(_ id: Int) -> ChatListItem? { rows.lazy.compactMap(\.chat).first { $0.id == id } }

    func load() async {
        let edit = edits
        let search = query.trimmingCharacters(in: .whitespaces)
        do {
            let flags = archived ? 0x01 : nil  // DC_GCL_ARCHIVED_ONLY
            let entries = try await client.getChatlistEntries(
                accountId: accountId, listFlags: flags,
                queryString: search.isEmpty ? nil : search)
            let items = try await client.getChatlistItemsByEntries(accountId: accountId, entries: entries)
            var archiveRow: Row?
            var top: [ChatListItem] = []
            var chats: [Row] = []
            for id in entries {
                switch items[id] {
                case .chat(let item): if !leaving.contains(item.id) { chats.append(.chat(item)) }
                case .archiveLink(let unread):
                    top = try await archivedItems()
                    archiveRow = .archive(unread: unread, names: top.map(\.name))
                case .error, nil: break
                }
            }
            // Mid-batch core's archive row names only some of the chats: keep the local one until the batch settles.
            if !leaving.isEmpty, search.isEmpty, case .archive? = rows.first {
                archiveRow = rows.first
                top = archivedTop
            }
            // Core appends the archive link; it goes on top of the list.
            let newRows = (archiveRow.map { [$0] } ?? []) + chats
            let newUnread: Int
            if search.isEmpty {
                newUnread = Self.unread(chats)
            } else {
                let all = try await client.getChatlistEntries(accountId: accountId, listFlags: flags)
                let allItems = try await client.getChatlistItemsByEntries(accountId: accountId, entries: all)
                newUnread = Self.unread(
                    all.compactMap {
                        if case .chat(let item) = allItems[$0], !leaving.contains(item.id) { .chat(item) } else { nil }
                    })
            }
            guard edit == edits, search == query.trimmingCharacters(in: .whitespaces) else { return }
            if search.isEmpty { archivedTop = top }
            unread = newUnread
            if newRows != rows {
                withAnimation(isLoaded ? DiguesMotion.standardSpring : nil) { rows = newRows }
            }
            isLoaded = true
            error = nil
        } catch {
            guard edit == edits, search == query.trimmingCharacters(in: .whitespaces) else { return }
            self.error = error.localizedDescription
        }
    }

    /// Unread messages in unmuted chats (the default badge).
    static func unread(_ rows: [Row]) -> Int {
        rows.reduce(0) { sum, row in
            guard let chat = row.chat, !chat.isMuted else { return sum }
            return sum + chat.freshMessageCounter
        }
    }

    private func archivedItems() async throws -> [ChatListItem] {
        let ids = try await client.getChatlistEntries(accountId: accountId, listFlags: 0x01)
        let items = try await client.getChatlistItemsByEntries(accountId: accountId, entries: Array(ids.prefix(4)))
        return ids.prefix(4).compactMap { if case .chat(let item) = items[$0] { item } else { nil } }
    }

    /// Takes a chat out of the list at once, so a full swipe doesn't snap the row back while core works.
    private func remove(_ chatId: Int, archiving: Bool) {
        guard rows.contains(where: { $0.chat?.id == chatId }) else { return }
        edits += 1
        let (newRows, top) = Self.removing(
            chatId, from: rows, archivedTop: archivedTop,
            archiving: archiving && query.isEmpty)  // searches show no Archived Chats row
        archivedTop = top
        withAnimation(DiguesMotion.standardSpring) { rows = newRows }
        if query.isEmpty { unread = Self.unread(newRows) }
    }

    /// The list without `chatId`; archiving also puts the Archived Chats row on top the way core will draw it.
    static func removing(
        _ chatId: Int, from rows: [Row], archivedTop: [ChatListItem],
        archiving: Bool
    ) -> (rows: [Row], archivedTop: [ChatListItem]) {
        var newRows = rows.filter { $0.chat?.id != chatId }
        guard archiving, let chat = rows.lazy.compactMap(\.chat).first(where: { $0.id == chatId }) else {
            return (newRows, archivedTop)
        }
        let top = Array(([chat] + archivedTop).sorted { ($0.lastUpdated ?? 0) > ($1.lastUpdated ?? 0) }.prefix(4))
        var archiveUnread = 0
        if case .archive(let unread, _) = newRows.first { archiveUnread = unread; newRows.removeFirst() }
        // Archiving marks the chat's messages noticed, so the archive's unread count stays the same.
        newRows.insert(.archive(unread: archiveUnread, names: top.map(\.name)), at: 0)
        return (newRows, top)
    }

    // MARK: Actions (core JSON-RPC; chatmail-swift has no typed wrappers for these yet)

    func setPinned(_ chat: ChatListItem, _ pinned: Bool) {
        run("set_chat_visibility", [[accountId, chat.id, pinned ? "Pinned" : "Normal"]])
    }

    func setArchived(_ chatId: Int, _ archive: Bool) { setArchived([chatId], archive) }

    func setArchived(_ chatIds: [Int], _ archive: Bool) {
        for id in chatIds { remove(id, archiving: archive && !archived) }
        run("set_chat_visibility", chatIds.map { [accountId, $0, archive ? "Archived" : "Normal"] }, removing: chatIds)
    }

    func setMuted(_ chat: ChatListItem, _ muted: Bool) {
        run("set_chat_mute_duration", [[accountId, chat.id, ["kind": muted ? "Forever" : "NotMuted"]]])
    }

    func delete(_ chatId: Int) { delete([chatId]) }

    func delete(_ chatIds: [Int]) {
        for id in chatIds { remove(id, archiving: false) }
        run("delete_chat", chatIds.map { [accountId, $0] }, removing: chatIds)
    }

    func toggleRead(_ chat: ChatListItem) {
        if chat.freshMessageCounter > 0 {
            markRead([chat.id])
        } else {
            run("markfresh_chat", [[accountId, chat.id]])
        }
    }

    func markRead(_ chatIds: [Int]) {
        run("marknoticed_chat", chatIds.map { [accountId, $0] })
    }

    func markAllRead() {
        if archived {
            markRead(rows.compactMap(\.chat?.id))
        } else {
            run("marknoticed_all_chats", [[accountId]])
        }
    }

    func markArchiveRead() {
        let (client, accountId) = (client, accountId)
        Task {
            let ids = (try? await client.getChatlistEntries(accountId: accountId, listFlags: 0x01)) ?? []
            markRead(ids)
        }
    }

    /// One task makes the calls in order, then reloads once. The reload brings back whatever core kept of `removing`.
    private func run(_ method: String, _ calls: [[any Encodable & Sendable]], removing: [Int] = []) {
        leaving.formUnion(removing)
        let client = client
        Task {
            var failure: (any Error)?
            for params in calls {
                do {
                    _ = try await client.request(method, params, as: Int?.self)  // these return null
                } catch {
                    failure = error
                }
            }
            if !removing.isEmpty {
                leaving.subtract(removing)
                edits += 1  // a load that read core mid-batch is stale
            }
            if let failure { self.error = failure.localizedDescription }
            reload()
        }
    }
}

/// Runs at most one reload at a time; requests made meanwhile collapse into one more run.
@MainActor
final class Coalescer {
    private var running: Task<Void, Never>?
    private var pending = false

    /// The returned task ends once this request, and any made while it runs, has been served.
    @discardableResult
    func run(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        if let running { pending = true; return running }
        let task = Task {
            repeat {
                pending = false
                await work()
            } while pending
            running = nil
        }
        running = task
        return task
    }
}
