import Testing

@testable import Digui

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
        #expect(DiguiAvatarPalette.initials(for: "🎉 Festa Aniversari") == "🎉")
        #expect(DiguiAvatarPalette.initials(for: "Marc Güell") == "MG")
        #expect(DiguiAvatarPalette.initials(for: "Festa 🎉") == "F🎉")
    }
}
