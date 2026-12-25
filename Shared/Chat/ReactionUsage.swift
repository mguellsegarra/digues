import Chatmail
import Foundation

/// Reactions ranked by how often this device sent them, the most recent first on a tie, then the defaults.
enum ReactionUsage {
    static let key = "reactionUsage"
    static let recentKey = "reactionRecent"
    static let quickReactionKey = "quickReaction"
    static let quickReactionEnabledKey = "quickReactionEnabled"
    static let defaults = ["👍", "👎", "❤️", "🔥", "🥰", "👏", "😁"]
    static let quickDefault = "👍"
    /// Emojis accepted by Delta Chat core in broadcast channels (`InBroadcast` / `OutBroadcast`).
    static let broadcastAllowed: Set<String> = ["👍", "👎", "❤️", "😂", "🙁"]

    static func isQuickReactionEnabled(_ store: UserDefaults = .standard) -> Bool {
        store.object(forKey: quickReactionEnabledKey) as? Bool ?? true
    }

    static func quickReactionEmoji(_ store: UserDefaults = .standard) -> String {
        guard let stored = store.string(forKey: quickReactionKey), !stored.isEmpty else { return quickDefault }
        return stored
    }

    static func quickReaction(_ store: UserDefaults = .standard) -> String? {
        isQuickReactionEnabled(store) ? quickReactionEmoji(store) : nil
    }

    static func isAllowedInBroadcast(_ emoji: String?) -> Bool {
        guard let emoji else { return true }
        return broadcastAllowed.contains(emoji)
    }

    static func quickReactionToggle(for message: ChatMessage, quick: String) -> String? {
        let target = MessageMenuReactions.normalized(quick)
        let hasQuick =
            message.reactions?.reactions.contains {
                $0.isFromSelf && MessageMenuReactions.normalized($0.emoji) == target
            } ?? false
        return hasQuick ? nil : quick
    }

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

    static func normalized(_ emoji: String) -> String {
        emoji.replacingOccurrences(of: "\u{fe0f}", with: "")
    }
}
