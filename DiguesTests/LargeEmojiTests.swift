import Testing

@testable import Digues

struct LargeEmojiTests {
    @Test(arguments: ["😀", "👍🏽", "👨‍👩‍👧", "🇨🇦", "❤️", "1️⃣", "😀 😂", "😀😂🥲", " 🎉\n"])
    func oneToThreeEmojiOnly(text: String) {
        #expect(BubbleContentKind.isLargeEmoji(text))
    }

    @Test(arguments: ["", "a", "1", "#", "😀😂🥲🎉", "ok 👍", "©", "😀."])
    func everythingElseIsNotLarge(text: String) {
        #expect(!BubbleContentKind.isLargeEmoji(text))
    }
}

struct AvatarInitialsTests {
    @Test func emojiInitialStandsAlone() {
        #expect(DiguesAvatarPalette.initials(for: "🎉 Festa Aniversari") == "🎉")
        #expect(DiguesAvatarPalette.initials(for: "Marc Güell") == "MG")
        #expect(DiguesAvatarPalette.initials(for: "Festa 🎉") == "F🎉")
    }
}
