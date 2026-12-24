import SwiftUI
import Testing

@testable import Digues

struct BubbleLayoutTests {
    @MainActor @Test func receiptKeepsItsSizeWhenDeliveryStatusChanges() {
        for context in [CheckmarksContext.bubble, .mediaOverlay] {
            for size: CGFloat in [8, 11, 17, 22] {
                let sizes = MessageDeliveryStatus.allCases.map { status in
                    let receipt = CheckmarksView(status: status, context: context, size: size)
                    return UIHostingController(rootView: receipt).sizeThatFits(in: CGSize(width: 100, height: 100))
                }
                #expect(sizes.allSatisfy { $0 == sizes[0] }, "\(context), \(size) pt: \(sizes)")
            }
        }
    }

    /// SwiftUI carries a word down rather than leave one alone on the last line; the inline date must measure that line.
    @Test func lastLineMatchesSwiftUIWrapping() throws {
        let font = UIFont.systemFont(ofSize: 26)
        func width(_ text: String) -> CGFloat { NSAttributedString(string: text, attributes: [.font: font]).size().width }
        let text = NSAttributedString(string: "Groceries for Saturday", attributes: [.font: font])
        let lines = TextLines.lines(text, width: width("Groceries for ") + 10)
        #expect(lines.count == 2)
        let last = try #require(lines.last)
        #expect(abs(CGFloat(CTLineGetTypographicBounds(last, nil, nil, nil)) - width("for Saturday")) < 1)
    }

    @MainActor @Test func outgoingReceiptAdvancesTwentyTwoPointsAfterTheTime() {
        func width(_ view: some View) -> CGFloat {
            UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 180, height: 60)).width
        }
        let time = "12:34"
        let text = width(BubbleTimestampView(timeText: time, isOutgoing: true))
        let photo = width(MediaTimestampPill(timeText: time))
        for status in [MessageDeliveryStatus.delivered, .read] {
            #expect(abs(width(BubbleTimestampView(timeText: time, isOutgoing: true, status: status)) - text - 22) < 0.5)
            #expect(abs(width(MediaTimestampPill(timeText: time, status: status)) - photo - 22) < 0.5)
        }
    }

    @MainActor @Test func shortCaptionUsesThePhotoWidthWhileAPlainBubbleStaysCompact() {
        func size(fillsWidth: Bool) -> CGSize {
            let caption = BubbleTimestampLayout(fillsWidth: fillsWidth) {
                Color.clear.frame(width: 30, height: 20)
                Color.clear.frame(width: 40, height: 13)
            }
            return UIHostingController(rootView: caption).sizeThatFits(in: CGSize(width: 250, height: 100))
        }
        #expect(size(fillsWidth: false) == CGSize(width: 75, height: 20))
        #expect(size(fillsWidth: true) == CGSize(width: 250, height: 20))
    }

    @MainActor @Test func dateStaysInlineWhenPlacementRoundsDownItsMeasuredWidth() {
        let timeWidth: CGFloat = 133 / 3
        let layout = BubbleTimestampLayout {
            Color.clear.frame(width: 60, height: 20)
            Color.clear.frame(width: timeWidth, height: 13)
        }
        let controller = UIHostingController(rootView: layout)
        let exactWidth = 60 + DiguesMetrics.Bubble.timestampInlineGap + timeWidth
        #expect(controller.sizeThatFits(in: CGSize(width: exactWidth.nextDown, height: 100)).height == 20)
        #expect(controller.sizeThatFits(in: CGSize(width: exactWidth - 1, height: 100)).height > 30)
    }

    @Test func photoFitsSizeCaps() {
        // 1600x1200 landscape → 300 wide, 225 tall.
        #expect(
            MediaSizing.size(for: CGSize(width: 1600, height: 1200), isVideo: false, maxWidth: 400)
                == CGSize(width: 300, height: 225))
        // Tall portrait is capped at 380 high and grown to the 170pt minimum width.
        #expect(
            MediaSizing.size(for: CGSize(width: 300, height: 1200), isVideo: false, maxWidth: 400)
                == CGSize(width: 170, height: 380))
        // Very wide panorama keeps the 74pt minimum height.
        #expect(
            MediaSizing.size(for: CGSize(width: 3000, height: 300), isVideo: false, maxWidth: 400)
                == CGSize(width: 300, height: 74))
    }

    @Test(arguments: [
        (CGSize(width: 3024, height: 4032), CGFloat(347), CGSize(width: 260, height: 347)),
        (CGSize(width: 1000, height: 1000), CGFloat(347), CGSize(width: 300, height: 300)),
        (CGSize(width: 4032, height: 3024), CGFloat(347), CGSize(width: 300, height: 225)),
        (CGSize(width: 1179, height: 2556), CGFloat(347), CGSize(width: 170, height: 369)),
        (CGSize(width: 300, height: 1200), CGFloat(347), CGSize(width: 170, height: 380)),
        (CGSize(width: 3024, height: 4032), CGFloat(265), CGSize(width: 199, height: 265)),
    ])
    func portraitHeightCapsAtAvailableBubbleWidth(dimensions: CGSize, maxWidth: CGFloat, expected: CGSize) {
        #expect(MediaSizing.size(for: dimensions, isVideo: false, maxWidth: maxWidth) == expected)
    }

    @Test func bubbleWidthUsesTheScreenGuttersAndTheAvailableWidthClass() {
        #expect(DiguesMetrics.Bubble.maxWidth(for: 402) == 357)
        #expect(DiguesMetrics.Bubble.maxWidth(for: 402, isRegular: true) == 357)
        #expect(DiguesMetrics.Bubble.maxWidth(for: 834) == 699)
        #expect(DiguesMetrics.Bubble.maxWidth(for: 834, isRegular: true) == 533)
    }

    @Test func videoUsesOrientationHeightCaps() {
        #expect(MediaSizing.size(for: CGSize(width: 640, height: 360), isVideo: true, maxWidth: 400).height <= 250)
        #expect(
            MediaSizing.size(for: CGSize(width: 360, height: 640), isVideo: true, maxWidth: 400)
                == CGSize(width: 203, height: 360))
    }

    @Test func dateSharesLastReactionRowWhenItFits() {
        let chip = CGSize(width: 50, height: 30), meta = CGSize(width: 40, height: 13)
        let r = ReactionFooterPacking.pack([chip, chip], meta: meta, width: 300)
        #expect(r.chips == [CGPoint(x: -1, y: 3), CGPoint(x: 55, y: 3)])
        #expect(r.meta == CGPoint(x: 111, y: 20))
        #expect(r.size == CGSize(width: 106 + 45, height: 34))
    }

    @Test func reactionsWrapAndDateDropsBelow() {
        let chip = CGSize(width: 50, height: 30), meta = CGSize(width: 40, height: 13)
        let r = ReactionFooterPacking.pack([chip, chip, chip], meta: meta, width: 120)
        #expect(r.chips[2] == CGPoint(x: -1, y: 39))
        // Last row 50 + 45 fits in 120: date shares it.
        #expect(r.meta.y == CGFloat(56))
        let full = ReactionFooterPacking.pack([chip, chip], meta: meta, width: 120)
        // 106 + 45 > 120: the date gets its own line.
        #expect(full.meta.y == CGFloat(36))
        #expect(full.size.height == CGFloat(47))
        // The drop lowers only a date that shares the reaction row.
        #expect(ReactionFooterPacking.pack([chip, chip], meta: meta, width: 300, dateDrop: 1).meta.y == CGFloat(21))
        #expect(ReactionFooterPacking.pack([chip, chip], meta: meta, width: 120, dateDrop: 1).meta.y == CGFloat(36))
    }

    @Test(arguments: [CGFloat(95).nextDown, 95 - CGFloat(1) / 3, 95 - ReactionFooterPacking.fitSlack])
    func dateKeepsItsRowWhenPlacedAFractionNarrower(width: CGFloat) {
        let chip = CGSize(width: 50, height: 30), meta = CGSize(width: 40, height: 13)
        let r = ReactionFooterPacking.pack([chip], meta: meta, width: width)
        #expect(r.meta.y == 20)
        #expect(r.size == CGSize(width: 95, height: 34))
    }

    @Test func dateKeepsItsRowAfterPaddingRoundTripAndWrapsWhenTooNarrow() {
        let chip = CGSize(width: 60, height: 30), meta = CGSize(width: 40.37, height: 13)
        let measured = ReactionFooterPacking.pack([chip], meta: meta, width: 300)
        let afterPadding = (measured.size.width + 28) - 28
        let placed = ReactionFooterPacking.pack([chip], meta: meta, width: afterPadding.nextDown)
        #expect(placed.meta.y == measured.meta.y)
        #expect(placed.size == measured.size)
        #expect(ReactionFooterPacking.pack([chip], meta: meta, width: measured.size.width - 1).meta.y == 36)
    }

    @Test func stickyDatePinsUnderTheBarAndIsPushedByTheNextDay() {
        // Every day row still at or below the bar: nothing pinned.
        #expect(StickyDatePlacement.place(dayTops: [100, 400], rowHeight: 34, top: 100) == nil)
        // The older day scrolled under the bar sticks at the bar.
        #expect(StickyDatePlacement.place(dayTops: [-300, 400], rowHeight: 34, top: 100)! == (0, 100))
        // The next day's row 20pt under the bar pushes it up by 14pt.
        #expect(StickyDatePlacement.place(dayTops: [-300, 120], rowHeight: 34, top: 100)! == (0, 86))
        // Once the next day passes the bar, it takes over.
        #expect(StickyDatePlacement.place(dayTops: [-300, 90], rowHeight: 34, top: 100)! == (1, 100))
    }

    @Test func outsideReactionsWrapAtTheBubbleWidth() {
        let chip = CGSize(width: 50, height: 30)
        let r = OutsideReactionsLayout.pack([chip, chip, chip], width: 115)
        #expect(r.positions == [CGPoint(x: 0, y: 0), CGPoint(x: 52, y: 0), CGPoint(x: 0, y: 32)])
        #expect(r.height == 62)
        #expect(OutsideReactionsLayout.pack([], width: 115).height == 0)
    }

    @MainActor @Test func bubbleColumnWithNarrowHeaderHugsWrappedTextWidth() {
        let view = BubbleColumnLayout {
            Text("Bob").frame(width: 30, height: 18).fillsBubbleColumn()
            BubbleTimestampLayout(inlineGap: 9, fillsWidth: false) {
                Color.clear.frame(width: 150, height: 42)
                Color.clear.frame(width: 32, height: 14)
            }
            .stretchesBubbleColumn()
        }
        let fitted = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 268, height: 200))
        #expect(fitted.width < 220)
    }

    @Test func reactionCountsUseCompactNotation() {
        let en = Locale(identifier: "en_US")
        #expect(BubbleFormat.compactCount(999, locale: en) == "999")
        #expect(BubbleFormat.compactCount(1000, locale: en) == "1K")
        #expect(BubbleFormat.compactCount(1234, locale: en) == "1.2K")
        #expect(BubbleFormat.compactCount(1999, locale: en) == "1.9K")
        #expect(BubbleFormat.compactCount(2_500_000, locale: en) == "2.5M")
        // The locale's own separators (Catalan puts a non-breaking space before "k").
        #expect(BubbleFormat.compactCount(1234, locale: Locale(identifier: "ca")).hasPrefix("1,2"))
    }
}
