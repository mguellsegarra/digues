import Foundation
import Testing

@testable import Digues

struct ReactionUsageTests {
    @Test func mostUsedReactionsComeFirstThenTheDefaults() throws {
        let suite = "ReactionUsageTests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        #expect(ReactionUsage.top(store) == ReactionUsage.defaults)
        for emoji in ["🙏", "🔥", "🙏", "😂"] { ReactionUsage.noteUsed(emoji, store) }
        // Ties put the most recently sent first.
        #expect(ReactionUsage.top(store) == ["🙏", "😂", "🔥", "👍", "👎", "❤️", "🥰", "👏", "😁"])
    }

    @Test(arguments: [("heart", "❤️"), ("thumbs up", "👍"), ("fir", "🔥"), ("love", "😘")])
    func emojiSearchFindsByNameAndMood(query: String, emoji: String) {
        #expect(EmojiCatalog.search(query).contains(emoji))
    }

    @Test func emojiSearchWithoutAMatchIsEmpty() {
        #expect(EmojiCatalog.search("qzx").isEmpty)
        #expect(EmojiCatalog.search("  ").isEmpty)
    }
}
