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
        // Ties keep the default order first, then the emoji's own order.
        #expect(ReactionUsage.top(store) == ["🙏", "🔥", "😂", "👍", "👎", "❤️", "🥰", "👏", "😁"])
    }
}
