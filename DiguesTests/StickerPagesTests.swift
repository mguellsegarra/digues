import Foundation
import Testing
import UIKit

@testable import Digues

@MainActor struct StickerPagesTests {
    private func panel(emojiOnly: Bool) -> StickerPanel {
        StickerPanel(
            theme: .classic, emojiOnly: emojiOnly, chatStickers: [], onSend: { _, _ in }, onSendGif: { _ in },
            onSearchGifs: {}, onSettings: {}, onKeyboard: {})
    }

    @Test func opensOnTheSavedTabAndKeepsOnePageForEmojiOnly() throws {
        let key = ComposerPanelTab.storageKey
        let saved = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.set(ComposerPanelTab.emoji.rawValue, forKey: key)

        let pages = StickerPages()
        let scroll = try #require(pages.view as? UIScrollView)
        scroll.frame = CGRect(x: 0, y: 0, width: 390, height: 300)
        pages.update(panel(emojiOnly: false))
        pages.shown = true
        scroll.layoutIfNeeded()
        #expect(scroll.contentOffset.x == 780)
        #expect(scroll.isScrollEnabled)

        pages.update(panel(emojiOnly: true))
        scroll.layoutIfNeeded()
        #expect(scroll.contentOffset.x == 0)
        #expect(scroll.contentSize.width == 390)
        #expect(!scroll.isScrollEnabled)
    }
}
