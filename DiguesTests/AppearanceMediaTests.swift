import Chatmail
import Foundation
import Testing
import UIKit

@testable import Digues

@MainActor
struct AppearanceMediaTests {
    @Test(arguments: [(0.0, -1), (79.0, -1), (80.0, 0), (200.0, 0), (320.0, 0), (321.0, 1), (400.0, 1)])
    func onlyTheOuterFifthsTurnThePage(_ x: Double, _ step: Int) {
        #expect(ZoomContainerView.edgeStep(x: x, width: 400) == step)
    }

    @Test func emojiStayInTheirBubbleWhenLargeEmojiIsOff() throws {
        let message = try #require(ChatMessage.pending(id: -1, chatId: 1, text: "🎉", replyingTo: nil))
        #expect(BubbleContentKind(message, showsLargeEmoji: true) == .emoji)
        #expect(BubbleContentKind(message, showsLargeEmoji: false) == .text)
    }

    @Test func removingAPackKeepsTheOthers() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppearanceMediaTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Cats____a.webp", "Cats____b.webp", "Dogs____c.webp"] {
            try Data([1]).write(to: root.appending(path: name))
        }
        let library = StickerLibrary(directory: root)
        await library.reload().value
        let cats = try #require(library.packs.first)

        await library.remove(cats)

        #expect(library.packs.map(\.name) == ["Dogs"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Dogs____c.webp"])
    }

    /// A name missing from the build setting makes iOS refuse the icon only when someone picks it.
    @Test func everyIconChoiceIsInTheBuiltApp() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try #require(icons["CFBundleAlternateIcons"] as? [String: Any])
        let missing = Set(AppIconChoice.allCases.compactMap(\.alternateName)).symmetricDifference(alternates.keys)
        // Debug simulator builds leave out the slow `.icon` files (EXCLUDED_SOURCE_FILE_NAMES): all of them or none.
        let iconFiles: Set = [
            "AppIconAquaDark", "AppIconBlack", "AppIconGoldDark", "AppIconMono", "AppIconNeonMint", "AppIconNeonPink",
            "AppIconOceanDark", "AppIconSunsetDark", "AppIconTerminal",
        ]
        #expect(missing.isEmpty || missing == iconFiles)
    }

    @Test(arguments: AppIconChoice.allCases)
    func everyIconChoiceHasAPreview(_ icon: AppIconChoice) {
        #expect(UIImage(named: icon.previewName) != nil)
    }
}
