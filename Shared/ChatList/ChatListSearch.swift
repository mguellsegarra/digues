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
            if !previous.isEmpty, term.localizedStandardContains(previous) {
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
        guard !term.isEmpty, !finished else { return }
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
        // A new address has no key yet; with forced encryption core can't send to it.
        async let forced = client.request("get_config", [accountId, "force_encryption"], as: String?.self)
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
                case .unknown: offered = (try? await forced) == "0" ? term : nil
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

    /// The core includes the contact id in its list response, so matching both an address and its chat takes one row.
    private struct SearchEntry: Decodable, Sendable {
        let item: ChatListItem?
        let contactId: Int?
        enum CodingKeys: String, CodingKey { case dmChatContact }

        init(from decoder: Decoder) throws {
            let entry = try ChatListEntry(from: decoder)
            item = if case .chat(let chat) = entry { chat } else { nil }
            contactId = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Int.self, forKey: .dmChatContact)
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
            guard current(revision) else { return }
            hits = refreshed
            remaining = ids.dropFirst(count)
        } catch {
            if current(revision) { failure = error.localizedDescription }
        }
    }

    func retryPage() { pageFailure = nil }

    func loadNextPage() async {
        let page = Array(remaining.prefix(Self.pageSize)), revision = revision
        guard !page.isEmpty else { return }
        do {
            let more = try await fetchHits(page)
            guard current(revision), remaining.starts(with: page) else { return }
            hits += more
            remaining = remaining.dropFirst(page.count)
        } catch {
            if current(revision) { pageFailure = error.localizedDescription }
        }
    }

    private func fetchHits(_ ids: [Int]) async throws -> [Hit] {
        let messages = try await MessageSearch.messages(client, accountId: accountId, ids: ids)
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
