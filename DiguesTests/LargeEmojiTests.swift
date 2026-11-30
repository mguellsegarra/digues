import Testing
@testable import Digues

struct LargeEmojiTests {
    @Test func oneToThreeEmojiOnly() {
        for text in ["😀", "👍🏽", "👨‍👩‍👧", "🇨🇦", "❤️", "1️⃣", "😀 😂", "😀😂🥲", " 🎉\n"] {
            #expect(BubbleContentKind.isLargeEmoji(text), "\(text)")
        }
        for text in ["", "a", "1", "#", "😀😂🥲🎉", "ok 👍", "©", "😀."] {
            #expect(!BubbleContentKind.isLargeEmoji(text), "\(text)")
        }
    }
}
