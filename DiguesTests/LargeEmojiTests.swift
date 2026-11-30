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

struct AvatarInitialsTests {
    @Test func emojiInitialStandsAlone() {
        #expect(DiguesAvatarPalette.initials(for: "🎉 Festa Aniversari") == "🎉")
        #expect(DiguesAvatarPalette.initials(for: "Marc Güell") == "MG")
        #expect(DiguesAvatarPalette.initials(for: "Festa 🎉") == "F🎉")
    }
}
