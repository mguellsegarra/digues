import CoreGraphics
import Testing
@testable import Digues

struct BubbleLayoutTests {
    @Test func photoFitsSizeCaps() {
        // 1600x1200 landscape → 300 wide, 225 tall.
        #expect(MediaSizing.size(for: CGSize(width: 1600, height: 1200), isVideo: false, maxWidth: 400) == CGSize(width: 300, height: 225))
        // Tall portrait is capped at 380 high and grown to the 170pt minimum width.
        #expect(MediaSizing.size(for: CGSize(width: 300, height: 1200), isVideo: false, maxWidth: 400) == CGSize(width: 170, height: 380))
        // Very wide panorama keeps the 74pt minimum height.
        #expect(MediaSizing.size(for: CGSize(width: 3000, height: 300), isVideo: false, maxWidth: 400) == CGSize(width: 300, height: 74))
    }

    @Test func videoUsesOrientationHeightCaps() {
        #expect(MediaSizing.size(for: CGSize(width: 640, height: 360), isVideo: true, maxWidth: 400).height <= 250)
        #expect(MediaSizing.size(for: CGSize(width: 360, height: 640), isVideo: true, maxWidth: 400) == CGSize(width: 203, height: 360))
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
    }
}
