import Chatmail
import Foundation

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
