import Chatmail
import Foundation
import Observation

@MainActor @Observable final class ChatListSearch {
    enum Scope: CaseIterable { case all, chats, messages }

    struct Hit: Identifiable {
        let message: ChatMessage
        let chat: ChatListItem
        var id: Int { message.id }
    }

    var query = "" {
        didSet {
            let previous = oldValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard term != previous else { return }
            newAddress = nil
            if mediaPane == nil, !previous.isEmpty, term.localizedStandardContains(previous) {
                chats = chats?.filter { $0.name.localizedStandardContains(term) }
                contacts = contacts.filter {
                    $0.displayName.localizedStandardContains(term) || $0.address.localizedStandardContains(term)
                }
                hits = hits.filter { $0.message.text.localizedStandardContains(term) }
            } else {
                chats = nil
                contacts = []
                hits = []
            }
            restart()
        }
    }
    var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var scope = Scope.all
    private(set) var mediaPane: PeerInfoPane?

    func selectMedia(_ pane: PeerInfoPane?) {
        guard pane != mediaPane else { return }
        mediaPane = pane
        hits = []
        chats = nil
        contacts = []
        restart()
    }
    private(set) var revision = 0
    private(set) var chats: [ChatListItem]?
    private(set) var contacts: [PeerContact] = []
    /// The term when it is an email address no known contact has, offered as a new chat.
    private(set) var newAddress: String?
    private(set) var hits: [Hit] = []
    private(set) var finished = false
    private(set) var failure: String?
    private(set) var remaining: ArraySlice<Int> = []
    private(set) var pageFailure: String?
    private(set) var recentIDs: [Int]
    private var recentItems: [Int: ChatListItem] = [:]
    private var recentContacts: [Int: PeerContact] = [:]
    private var recentMemberCounts: [Int: Int] = [:]

    private let client: any CoreClient
    private let accountId: Int
    private let defaults: UserDefaults
    private var recentKey: String { Self.recentKey(accountId) }
    private static let pageSize = 32

    init(client: any CoreClient, accountId: Int, defaults: UserDefaults = .standard) {
        self.client = client
        self.accountId = accountId
        self.defaults = defaults
        recentIDs = defaults.array(forKey: Self.recentKey(accountId)) as? [Int] ?? []
    }

    static func recentKey(_ accountId: Int) -> String { "recentSearchChats.\(accountId)" }

    func restart() {
        revision += 1
        remaining = []
        failure = nil
        pageFailure = nil
        finished = false
    }

    func handle(_ event: CoreEvent) {
        guard event.contextId == accountId || event.kind == .overflow else { return }
        switch event.kind {
        case .msgsChanged, .incomingMsg, .incomingMsgBunch, .chatModified, .chatlistChanged, .overflow,
            .unknown("ContactsChanged"):
            restart()
        default: break
        }
    }

    func remember(_ item: ChatListItem) {
        recentItems[item.id] = item
        remember(item.id)
    }

    func remember(_ id: Int) {
        recentIDs = Array(([id] + recentIDs.filter { $0 != id }).prefix(16))
        defaults.set(recentIDs, forKey: recentKey)
    }

    func clearRecent() {
        recentIDs = []
        recentItems = [:]
        recentContacts = [:]
        recentMemberCounts = [:]
        defaults.removeObject(forKey: recentKey)
    }

    func recents(in home: ChatListStore) -> [ChatListItem] {
        recentIDs.compactMap { home.item($0) ?? recentItems[$0] }
    }

    func recentSubtitle(_ item: ChatListItem) -> String? {
        if item.isDeviceTalk { return String(localized: "Local system notices") }
        if let count = recentMemberCounts[item.id] { return String(localized: "\(count) members") }
        guard !item.isSelfTalk, let contact = recentContacts[item.id] else { return nil }
        return contact.isBot ? String(localized: "bot") : PeerStatus.lastSeen(contact.lastSeen)
    }

    func loadRecentItems() async {
        let ids = recentIDs, revision = revision
        guard !ids.isEmpty else { return }
        do {
            let entries = try await searchEntries(ids)
            guard current(revision), ids == recentIDs else { return }
            recentItems = entries.compactMapValues(\.item)
            let contactIDs = entries.compactMapValues(\.contactId)
            if !contactIDs.isEmpty {
                let contacts = try await client.request(
                    "get_contacts_by_ids", [accountId, Array(Set(contactIDs.values))], as: [Int: PeerContact].self)
                guard current(revision), ids == recentIDs else { return }
                recentContacts = contactIDs.compactMapValues { contacts[$0] }
            }
            var counts: [Int: Int] = [:]
            for item in recentItems.values where item.isGroup {
                let members = try await client.request("get_chat_contacts", [accountId, item.id], as: [Int].self)
                guard current(revision), ids == recentIDs else { return }
                counts[item.id] = members.count
            }
            recentMemberCounts = counts
        } catch {
            // Recent chats show without member counts.
        }
    }

    func load() async {
        guard !finished else { return }
        if let mediaPane {
            await loadMedia(mediaPane)
            return
        }
        guard !term.isEmpty else { return }
        let revision = revision, term = term
        async let names: Void = loadChats(term, revision: revision)
        async let messages: Void = loadMessages(term, revision: revision)
        _ = await (names, messages)
        guard current(revision) else { return }
        finished = true
    }

    private func current(_ request: Int) -> Bool { !Task.isCancelled && revision == request }

    private func loadChats(_ term: String, revision: Int) async {
        async let peers = client.request("get_contacts", [accountId, 0, term], as: [PeerContact].self)
        async let isAddress = client.request("check_email_validity", [term], as: Bool.self)
        var matches: [ChatListItem]?
        var represented = Set<Int>()
        let usesWildcards = term.contains("%") || term.contains("_")
        do {
            let ids = try await client.getChatlistEntries(accountId: accountId, queryString: term)
            try Task.checkCancellation()
            let entries = try await searchEntries(ids)
            guard current(revision) else { return }
            matches = ids.compactMap { id in
                guard let entry = entries[id], let item = entry.item,
                    !usesWildcards || item.name.localizedStandardContains(term)
                else { return nil }
                if let contactId = entry.contactId { represented.insert(contactId) }
                return item
            }
        } catch {
            guard current(revision) else { return }
            failure = error.localizedDescription
        }
        do {
            var found = try await peers
            let valid = (try? await isAddress) ?? false
            var offered: String?
            if valid, !found.contains(where: { $0.address.caseInsensitiveCompare(term) == .orderedSame }) {
                switch try await client.resolveChatAddress(term, accountId: accountId) {
                case .unknown: offered = nil
                case .known(let id):
                    if !represented.contains(id), !found.contains(where: { $0.id == id }) {
                        let peer = try await client.peerContact(accountId: accountId, contactId: id)
                        if !peer.isBlocked { found.append(peer) }
                    }
                case .blocked: break
                }
            }
            guard current(revision) else { return }
            newAddress = offered
            contacts = found.filter {
                !represented.contains($0.id)
                    && (!usesWildcards || $0.displayName.localizedStandardContains(term)
                        || $0.address.localizedStandardContains(term))
            }
        } catch {
            guard current(revision) else { return }
            newAddress = nil
            failure = error.localizedDescription
        }
        if let matches { chats = matches }
    }

    /// The core includes the contact id and last message type in its list response, avoiding extra lookups.
    struct SearchEntry: Decodable, Sendable {
        let entry: ChatListEntry
        var item: ChatListItem? { if case .chat(let chat) = entry { chat } else { nil } }
        let contactId: Int?
        let lastMessageType: String?
        enum CodingKeys: String, CodingKey { case dmChatContact, lastMessageType }

        init(from decoder: Decoder) throws {
            entry = try ChatListEntry(from: decoder)
            let container = try decoder.container(keyedBy: CodingKeys.self)
            contactId = try container.decodeIfPresent(Int.self, forKey: .dmChatContact)
            lastMessageType = try container.decodeIfPresent(String.self, forKey: .lastMessageType)
        }
    }

    private func searchEntries(_ ids: [Int]) async throws -> [Int: SearchEntry] {
        guard !ids.isEmpty else { return [:] }
        return try await client.request("get_chatlist_items_by_entries", [accountId, ids], as: [Int: SearchEntry].self)
    }

    private func loadMessages(_ term: String, revision: Int) async {
        do {
            let ids = try await MessageSearch.ids(client, accountId: accountId, query: term)
            guard current(revision) else { return }
            let valid = Set(ids)
            hits.removeAll { !valid.contains($0.id) }
            let previous = Set(hits.map(\.id))
            // Refresh the already displayed pages too: edits can still match but change the excerpt.
            let first = ids.prefix(Self.pageSize)
            let count = first.count + ids.dropFirst(first.count).prefix { previous.contains($0) }.count
            var refreshed: [Hit] = []
            for start in stride(from: 0, to: count, by: Self.pageSize) {
                guard current(revision) else { return }
                let end = min(start + Self.pageSize, count)
                let batch = try await fetchHits(Array(ids[start..<end]))
                refreshed += batch
            }
            var rest = ids.dropFirst(count)
            // If locked chats consumed the whole first page, keep scanning until unlocked hits appear or ids run out.
            while refreshed.isEmpty, !rest.isEmpty {
                guard current(revision) else { return }
                let page = Array(rest.prefix(Self.pageSize))
                refreshed += try await fetchHits(page)
                rest = rest.dropFirst(page.count)
            }
            guard current(revision) else { return }
            hits = refreshed
            remaining = rest
        } catch {
            if current(revision) { failure = error.localizedDescription }
        }
    }

    private func loadMedia(_ pane: PeerInfoPane) async {
        let version = revision
        let types = pane.viewtypes.map(Optional.some) + Array(repeating: nil, count: 3 - pane.viewtypes.count)
        do {
            let ids = try await client.request(
                "get_chat_media",
                [accountId, nil as Int?, types[0], types[1], types[2]], as: [Int].self)
            let (page, rest) = try await mediaPage(Array(ids.reversed())[...], pane: pane, term: term)
            guard current(version) else { return }
            hits = page
            remaining = rest
        } catch {
            guard current(version) else { return }
            failure = error.localizedDescription
        }
        finished = true
    }

    private func mediaPage(_ ids: ArraySlice<Int>, pane: PeerInfoPane, term: String) async throws -> ([Hit], ArraySlice<Int>) {
        var rest = ids
        var hits: [Hit] = []
        // Sparse searches (especially links) can inspect several batches without scanning an entire profile at once.
        for _ in 0..<4 where !rest.isEmpty && hits.count < Self.pageSize {
            let batch = rest.prefix(Self.pageSize)
            let fetched = try await fetchHits(Array(batch))
            hits += fetched.filter { hit in
                let message = hit.message
                if pane == .links, MessageLinks.firstWebURL(in: message.text) == nil { return false }
                return term.isEmpty || message.text.localizedStandardContains(term)
                    || message.fileName?.localizedStandardContains(term) == true
            }
            rest = rest.dropFirst(batch.count)
        }
        return (hits, rest)
    }

    func retryPage() { pageFailure = nil }

    func loadNextPage() async {
        let page = Array(remaining.prefix(Self.pageSize)), revision = revision
        guard !page.isEmpty else { return }
        do {
            let more: [Hit], rest: ArraySlice<Int>
            if let mediaPane {
                (more, rest) = try await mediaPage(remaining, pane: mediaPane, term: term)
            } else {
                var collected: [Hit] = []
                var cursor = remaining
                while collected.isEmpty, !cursor.isEmpty {
                    guard current(revision) else { return }
                    let batch = Array(cursor.prefix(Self.pageSize))
                    collected += try await fetchHits(batch)
                    cursor = cursor.dropFirst(batch.count)
                }
                more = collected
                rest = cursor
            }
            guard current(revision), remaining.starts(with: page) else { return }
            hits += more
            remaining = rest
        } catch {
            if current(revision) { pageFailure = error.localizedDescription }
        }
    }

    private func fetchHits(_ ids: [Int]) async throws -> [Hit] {
        let messages = try await MessageSearch.messages(client, accountId: accountId, ids: ids).filter {
            !ChatLockPreferences.isLocked(accountId: accountId, chatId: $0.chatId)
        }
        guard !messages.isEmpty else { return [] }
        try Task.checkCancellation()
        let entries = try await client.getChatlistItemsByEntries(
            accountId: accountId, entries: Array(Set(messages.map(\.chatId))))
        return messages.compactMap { message in
            guard case .chat(let item) = entries[message.chatId] else { return nil }
            return Hit(message: message, chat: item)
        }
    }
}
