import Chatmail
import Foundation

/// Mentions are plain text, as in the GTK client: `@Display Name` or `@local@domain`, at the start of the text or after
/// whitespace. Core has no mention feature, so a token only becomes a mention when this chat's members resolve it.
struct MentionRoster: Equatable, Sendable {
    struct Member: Identifiable, Hashable, Sendable {
        let id: Int
        let name: String
        let address: String
        let color: String?
        let avatarPath: String?

        /// What the composer inserts after "@": the name, or the address when there is none.
        var token: String { name.isEmpty ? address : name }
    }

    /// The chat's members; the own contact (id 1) carries the profile's name so mentions of it resolve.
    var members: [Member] = []

    /// The `@query` the caret is in: from the "@" to the caret, with no whitespace between.
    struct Query: Equatable, Sendable {
        let range: NSRange
        let text: String
    }

    nonisolated static func query(in text: String, caret: Int) -> Query? {
        let s = text as NSString
        guard caret <= s.length else { return nil }
        var i = caret
        while i > 0, caret - i < 64 {
            i -= 1
            let c = s.character(at: i)
            // An "@" inside a word is part of an address being typed: keep looking for the one that starts it.
            if c == 0x40, i == 0 || isSpace(s.character(at: i - 1)) {
                return Query(
                    range: NSRange(location: i, length: caret - i),
                    text: s.substring(with: NSRange(location: i + 1, length: caret - i - 1)))
            }
            if isSpace(c) { return nil }
        }
        return nil
    }

    /// Members to offer for `query`: name anywhere, address from its start; never yourself.
    func suggestions(for query: String) -> [Member] {
        members.filter { member in
            member.id != 1
                && (query.isEmpty || member.name.localizedCaseInsensitiveContains(query)
                    || member.address.lowercased().hasPrefix(query.lowercased()))
        }
    }

    /// Every mention in `text` a member resolves, in order; an address wins over a name, a longer name over a shorter.
    func spans(in text: String) -> [(range: NSRange, contactId: Int)] {
        guard !members.isEmpty, text.contains("@") else { return [] }
        let s = text as NSString
        let names = members.filter { !$0.name.isEmpty }.sorted { $0.name.utf16.count > $1.name.utf16.count }
        var result: [(NSRange, Int)] = []
        var i = 0
        while i < s.length {
            guard s.character(at: i) == 0x40, i == 0 || Self.isSpace(s.character(at: i - 1)),
                let (length, id) = resolve(s, after: i + 1, names: names)
            else {
                i += 1
                continue
            }
            result.append((NSRange(location: i, length: length + 1), id))
            i += length + 1
        }
        return result
    }

    private func resolve(_ s: NSString, after start: Int, names: [Member]) -> (Int, Int)? {
        let rest = s.substring(from: start) as NSString
        var end = rest.rangeOfCharacter(from: .whitespacesAndNewlines).location
        if end == NSNotFound { end = rest.length }
        let address = rest.substring(to: end).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}\"'>"))
        if address.contains("@"),
            let member = members.first(where: { $0.address.caseInsensitiveCompare(address) == .orderedSame })
        {
            return ((address as NSString).length, member.id)
        }
        for member in names {
            let match = rest.range(of: member.name, options: [.caseInsensitive, .anchored])
            if match.location == 0, Self.endsToken(rest, at: match.length) { return (match.length, member.id) }
        }
        return nil
    }

    /// The token ends at `pos`: the end, or a character that can't continue a name. A joiner (`-` `.` `+`) ends it
    /// only when no word follows, so "@ann-marie" doesn't match "Ann" while "@Ann." does.
    nonisolated static func endsToken(_ s: NSString, at pos: Int) -> Bool {
        func isWord(_ c: unichar) -> Bool {
            c == 0x5F || (UnicodeScalar(c).map(CharacterSet.alphanumerics.contains) ?? false)
        }
        func isJoiner(_ c: unichar) -> Bool { c == 0x2D || c == 0x2E || c == 0x2B }
        guard pos < s.length else { return true }
        let c = s.character(at: pos)
        if isWord(c) { return false }
        guard isJoiner(c), pos + 1 < s.length else { return true }
        let next = s.character(at: pos + 1)
        return !(isWord(next) || isJoiner(next))
    }

    private nonisolated static func isSpace(_ c: unichar) -> Bool {
        UnicodeScalar(c).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }
}

extension MentionRoster.Member {
    init(_ contact: PeerContact, name: String? = nil) {
        self.init(
            id: contact.id, name: name ?? contact.displayName, address: contact.address, color: contact.color,
            avatarPath: contact.profileImage)
    }
}

/// `@` suggestions ranked per profile by how often the user sent them, most recent first on a tie, then default order.
enum MentionUsage {
    struct History: Equatable, Sendable {
        var counts: [String: Int] = [:]
        /// Suggestion ids ordered most recent first.
        var recent: [String] = []
    }

    private static func countsKey(accountId: Int) -> String { "mentionUsage.\(accountId)" }
    private static func recentKey(accountId: Int) -> String { "mentionRecent.\(accountId)" }

    static func noteUsed(
        _ suggestionId: String, accountId: Int, baseline: Int = 0, _ store: UserDefaults = .standard
    ) {
        let cKey = countsKey(accountId: accountId)
        let rKey = recentKey(accountId: accountId)
        var counts = store.dictionary(forKey: cKey) as? [String: Int] ?? [:]
        counts[suggestionId] = max(counts[suggestionId] ?? 0, baseline) + 1
        store.set(counts, forKey: cKey)
        let recent = store.stringArray(forKey: rKey) ?? []
        store.set([suggestionId] + recent.filter { $0 != suggestionId }, forKey: rKey)
    }

    /// Records every non-self member mentioned in an outgoing message.
    static func noteMentions(
        in text: String, roster: MentionRoster, accountId: Int, baseline: [String: Int] = [:],
        _ store: UserDefaults = .standard
    ) {
        for span in roster.spans(in: text) where span.contactId != 1 {
            let id = "member-\(span.contactId)"
            noteUsed(id, accountId: accountId, baseline: baseline[id] ?? 0, store)
        }
    }

    /// Records a sent inline search (`@gif` or `@pic`).
    static func noteInline(_ kind: InlineQuery.Kind, accountId: Int, _ store: UserDefaults = .standard) {
        noteUsed(ComposerSuggestion.search(kind).id, accountId: accountId, store)
    }

    /// Counts outgoing mentions in already-loaded chat messages so existing chats rank immediately.
    static func history(in messages: [ChatMessage], roster: MentionRoster) -> History {
        guard !roster.members.isEmpty else { return History() }
        var counts: [String: Int] = [:]
        var recent: [String] = []
        for message in messages where message.isOutgoing && message.text.contains("@") {
            for span in roster.spans(in: message.text) where span.contactId != 1 {
                let id = "member-\(span.contactId)"
                counts[id, default: 0] += 1
                recent.removeAll { $0 == id }
                recent.insert(id, at: 0)
            }
        }
        return History(counts: counts, recent: recent)
    }

    static func rank(
        _ suggestions: [ComposerSuggestion], accountId: Int, history: History = History(),
        _ store: UserDefaults = .standard
    ) -> [ComposerSuggestion] {
        guard suggestions.count > 1 else { return suggestions }
        let storedCounts = store.dictionary(forKey: countsKey(accountId: accountId)) as? [String: Int] ?? [:]
        let storedRecent = store.stringArray(forKey: recentKey(accountId: accountId)) ?? []
        let hasAny = !storedCounts.isEmpty || !history.counts.isEmpty
        guard hasAny else { return suggestions }
        let indexed = suggestions.enumerated().map { index, item -> (ComposerSuggestion, Int, Int, Int) in
            let count = max(storedCounts[item.id] ?? 0, history.counts[item.id] ?? 0)
            let recency: Int
            if let r = storedRecent.firstIndex(of: item.id) {
                recency = r
            } else if let h = history.recent.firstIndex(of: item.id) {
                recency = storedRecent.count + h
            } else {
                recency = storedRecent.count + history.recent.count
            }
            return (item, count, recency, index)
        }
        return indexed.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if lhs.1 > 0, lhs.2 != rhs.2 { return lhs.2 < rhs.2 }
            return lhs.3 < rhs.3
        }.map(\.0)
    }
}
