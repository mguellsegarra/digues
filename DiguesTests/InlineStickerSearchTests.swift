import CoreGraphics
import Testing

@testable import Digues

struct InlineStickerSearchTests {
    @Test(arguments: [
        ("😂", false, "😂"),
        ("😂 ", false, "😂"),
        ("👍🏽", false, "👍🏽"),
        ("❤️", false, "❤️"),
        ("😂  ", false, nil),
        (" 😂", false, nil),
        ("😂😂", false, nil),
        ("😂a", false, nil),
        ("hello", false, nil),
        ("1", false, nil),
        ("", false, nil),
        ("😂", true, nil),
    ])
    func extractsSingleEmojiQuery(_ text: String, _ hasSelection: Bool, _ expected: String?) {
        #expect(EmojiStickerQuery.extract(from: text, hasSelection: hasSelection) == expected)
    }

    @Test func gridComputesUpstreamColumnsAndItemSize() {
        let phone = InlineStickerSearchLayout(width: 393, itemCount: 7)
        #expect(phone.itemsPerRow == 5)
        #expect(phone.itemSize == floor((393 - 4 - 8) / 5))
        #expect(phone.itemFrames.count == 7)
        #expect(phone.itemFrames[0] == CGRect(x: 2, y: 7, width: phone.itemSize, height: phone.itemSize))
        #expect(
            phone.itemFrames[5]
                == CGRect(x: 2, y: 7 + phone.itemSize + 2, width: phone.itemSize, height: phone.itemSize))

        let wide = InlineStickerSearchLayout(width: 800, itemCount: 10)
        #expect(wide.itemsPerRow == 8)
    }

    @Test func singleRowFitsExactHeightWhileMultipleRowsPeekOneAndAHalfRows() {
        let size = CGSize(width: 393, height: 700)
        let bottomInset: CGFloat = 350

        let oneRow = InlineStickerSearchLayout(width: 393, itemCount: 3)
        let oneMetrics = oneRow.scrollMetrics(containerSize: size, bottomInset: bottomInset)
        let oneMaxY = 7 + oneRow.itemSize + 4
        #expect(oneMetrics.topInset == size.height - bottomInset - oneMaxY)

        let threeRows = InlineStickerSearchLayout(width: 393, itemCount: 13)
        let threeMetrics = threeRows.scrollMetrics(containerSize: size, bottomInset: bottomInset)
        #expect(threeMetrics.topInset == size.height - bottomInset - floor(threeRows.itemSize * 1.5))
        #expect(threeMetrics.contentHeight > size.height)
    }

    @Test func backgroundOffsetTracksScrollAndClampsAtZero() {
        #expect(InlineStickerSearchLayout.backgroundOffset(contentOffsetY: 0, topInset: 240) == 240)
        #expect(InlineStickerSearchLayout.backgroundOffset(contentOffsetY: 100, topInset: 240) == 140)
        #expect(InlineStickerSearchLayout.backgroundOffset(contentOffsetY: 300, topInset: 240) == 0)
        #expect(InlineStickerSearchLayout.backgroundOffset(contentOffsetY: -20, topInset: 240) == 260)
    }
}
