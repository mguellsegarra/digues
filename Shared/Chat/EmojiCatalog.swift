import Foundation

/// The emoji panel's data: Unicode's emoji in its order and grouping, the mood filters, and recently used emoji.
enum EmojiCatalog {
    struct Category: Identifiable, Sendable {
        let id: String
        let title: LocalizedStringResource
        let symbol: String
        let emoji: [String]
    }

    /// A filter in the panels' search row: emoji whose Unicode names hold one of `words`, or GIFs for `gifQuery`.
    struct Mood: Identifiable, Hashable, Sendable {
        let id: String
        let name: LocalizedStringResource
        let symbol: String
        let words: [String]
        let gifQuery: String

        nonisolated static func == (a: Mood, b: Mood) -> Bool { a.id == b.id }
        nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    nonisolated static let categories: [Category] = [
        Category(id: "smileys", title: "Smileys & People", symbol: "face.smiling", emoji: list(smileys)),
        Category(id: "animals", title: "Animals & Nature", symbol: "pawprint", emoji: list(animals)),
        Category(id: "food", title: "Food & Drink", symbol: "fork.knife", emoji: list(food)),
        Category(id: "activities", title: "Activity", symbol: "soccerball", emoji: list(activities)),
        Category(id: "travel", title: "Travel & Places", symbol: "car", emoji: list(travel)),
        Category(id: "objects", title: "Objects", symbol: "lightbulb", emoji: list(objects)),
        Category(id: "symbols", title: "Symbols", symbol: "number", emoji: list(symbols)),
        Category(id: "flags", title: "Flags", symbol: "flag", emoji: list(flags)),
    ]

    nonisolated static let moods: [Mood] = [
        Mood(id: "love", name: "Love", symbol: "heart", words: ["HEART", "KISS", "LOVE"], gifQuery: "love"),
        Mood(
            id: "approve", name: "Approval", symbol: "hand.thumbsup",
            words: ["THUMBS UP", "OK HAND", "CLAPPING", "VICTORY", "FLEXED", "HUNDRED"], gifQuery: "thumbs up"),
        Mood(
            id: "disapprove", name: "Disapproval", symbol: "hand.thumbsdown",
            words: ["THUMBS DOWN", "ROLLING EYES", "UNAMUSED", "EXPRESSIONLESS", "NO ENTRY"], gifQuery: "no"),
        Mood(
            id: "party", name: "Celebration", symbol: "party.popper",
            words: ["PARTY", "CONFETTI", "BALLOON", "SPARKLE", "BIRTHDAY", "FIREWORK", "CLINKING"], gifQuery: "party"),
        Mood(
            id: "hello", name: "Greeting", symbol: "hand.wave", words: ["WAVING HAND", "RAISED HAND", "SALUTING", "HUGGING"],
            gifQuery: "hello"),
        Mood(
            id: "happy", name: "Happy", symbol: "face.smiling",
            words: ["GRINNING", "SMILING", "LAUGH", "JOY", "ROLLING ON THE FLOOR", "WINK"], gifQuery: "happy"),
        Mood(
            id: "sad", name: "Sad", symbol: "cloud.rain",
            words: ["CRYING", "SAD", "PENSIVE", "DISAPPOINTED", "WORRIED", "FROWNING", "WEARY", "BROKEN HEART"], gifQuery: "sad"),
        Mood(
            id: "angry", name: "Angry", symbol: "flame",
            words: ["ANGRY", "POUTING", "STEAM", "SYMBOLS ON MOUTH", "RAGE"], gifQuery: "angry"),
    ]

    nonisolated static func matches(_ emoji: String, _ mood: Mood) -> Bool {
        let name = emoji.unicodeScalars.compactMap(\.properties.name).joined(separator: " ")
        return mood.words.contains { name.contains($0) }
    }

    /// Emoji whose Unicode name has a word starting with each typed word, or whose mood's name starts with the query.
    // shortcut: English Unicode names only (no synonyms such as "strong"), add CLDR keyword annotations if search misses.
    nonisolated static func search(_ query: String) -> [String] {
        let typed = query.uppercased().split(separator: " ")
        guard !typed.isEmpty else { return [] }
        let text = typed.joined(separator: " ")
        let hitMoods = moods.filter {
            String(localized: $0.name).uppercased().hasPrefix(text) || $0.id.uppercased().hasPrefix(text)
        }
        return named.filter { item in
            typed.allSatisfy { word in item.words.contains { $0.hasPrefix(word) } }
                || hitMoods.contains { matches(item.emoji, $0) }
        }.map(\.emoji)
    }

    private nonisolated static let named: [(emoji: String, words: [Substring])] = categories.flatMap(\.emoji).map { emoji in
        let name = emoji.unicodeScalars.compactMap(\.properties.name).joined(separator: " ")
        return (emoji, name.split { $0 == " " || $0 == "-" })
    }

    nonisolated static let recentKey = "recentEmoji"
    nonisolated static let recentLimit = 32

    /// Newest first. Read when the panel opens, so a tap never reshuffles the grid under the finger.
    static func recent(_ defaults: UserDefaults = .standard) -> [String] {
        (defaults.string(forKey: recentKey) ?? "").split(separator: " ").map(String.init)
    }

    static func noteUsed(_ emoji: String, _ defaults: UserDefaults = .standard) {
        let list = [emoji] + recent(defaults).filter { $0 != emoji }
        defaults.set(list.prefix(recentLimit).joined(separator: " "), forKey: recentKey)
    }

    static func clearRecent(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: recentKey) }

    private nonisolated static func list(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
