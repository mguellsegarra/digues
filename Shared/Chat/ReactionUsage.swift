import Foundation

/// Reactions ranked by how often this device sent them, the most recent first on a tie, then the defaults.
enum ReactionUsage {
    static let key = "reactionUsage"
    static let recentKey = "reactionRecent"
    static let defaults = ["👍", "👎", "❤️", "🔥", "🥰", "👏", "😁"]

    static func top(_ store: UserDefaults = .standard) -> [String] {
        let counts = store.dictionary(forKey: key) as? [String: Int] ?? [:]
        let recent = store.stringArray(forKey: recentKey) ?? []
        let rank = { (emoji: String) in
            recent.firstIndex(of: emoji) ?? recent.count + (defaults.firstIndex(of: emoji) ?? defaults.count)
        }
        let used = counts.keys.sorted {
            (counts[$0] ?? 0, rank($1), $1) > (counts[$1] ?? 0, rank($0), $0)
        }
        return used + defaults.filter { !used.contains($0) }
    }

    static func noteUsed(_ emoji: String, _ store: UserDefaults = .standard) {
        var counts = store.dictionary(forKey: key) as? [String: Int] ?? [:]
        counts[emoji, default: 0] += 1
        store.set(counts, forKey: key)
        store.set([emoji] + (store.stringArray(forKey: recentKey) ?? []).filter { $0 != emoji }, forKey: recentKey)
    }
}

struct MessageMenuReactions {
    let quick: [String]
    private let owned: Set<String>

    init(owned: [String], ranked: [String] = ReactionUsage.top()) {
        self.owned = Set(owned.map(Self.normalized))
        var quick = Array(ranked.prefix(7))
        if let first = owned.first, !quick.isEmpty, !quick.contains(where: { Self.normalized($0) == Self.normalized(first) }) {
            quick[quick.count - 1] = first
        }
        self.quick = quick
    }

    func isOwn(_ emoji: String) -> Bool { owned.contains(Self.normalized(emoji)) }

    private static func normalized(_ emoji: String) -> String {
        emoji.replacingOccurrences(of: "\u{fe0f}", with: "")
    }
}
