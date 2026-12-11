import CoreGraphics
import Testing

@testable import Digues

struct PeerInfoHeaderLayoutTests {
    private func layout(offset: CGFloat = 0, expansion: CGFloat = 0) -> PeerInfoHeaderLayout {
        PeerInfoHeaderLayout(
            width: 402, screenHeight: 874, statusBar: 54, offset: offset, expansion: expansion, hasSubtitle: true)
    }

    @Test func restingHeader() {
        let l = layout()
        #expect(l.portraitFrame == CGRect(x: 151, y: 76, width: 100, height: 100))
        #expect(l.buttonsTop == 275)
        #expect(l.titleScale == 1)
    }

    @Test func bioGapEndsAtTheStatusLine() {
        let l = layout()
        // The status line ends at its centre plus half its 20pt height.
        #expect(l.buttonsTop - l.labelsToButtons == l.subtitleCenterY + 10)
    }

    @Test func titleLocksAtBarCentre() {
        let distance = layout().titleCollapseDistance
        let locked = layout(offset: distance)
        #expect(abs(locked.titleCenterY - (54 + 16 + 7)) < 0.0001)
        #expect(abs(locked.titleScale - 0.6) < 0.0001)
        #expect(abs(locked.avatarScale - 0.55) < 0.0001)
        // Scrolling further leaves the title where it is.
        #expect(layout(offset: distance + 200).titleCenterY == locked.titleCenterY)
    }

    @Test func expandedPhotoStretchesWithOverscroll() {
        #expect(layout(expansion: 1).expandedHeight == 500)
        let stretched = layout(offset: -60, expansion: 1).portraitFrame
        #expect(stretched.width == 462)
        #expect(abs(stretched.width / stretched.height - 402 / 500) < 0.0001)
        #expect(stretched.midX == 201)
        #expect(abs(stretched.maxY - 560) < 0.0001)
        #expect(layout(expansion: 1).buttonsTop == 426)
        #expect(layout(expansion: 1).titleScale == 0.8)
    }

    @Test(arguments: [0.0, 0.25, 0.5, 0.75, 1.0])
    func photoLabelsAndActionsStayTogetherWhileTheSpringReverses(fraction: CGFloat) {
        let l = layout(offset: -32, expansion: fraction)
        #expect(l.portraitFrame.midX == 201)
        #expect(l.portraitFrame.width == 100 + 334 * fraction)
        let stretchedTop: CGFloat = -98 * 32 / 402
        #expect(abs(l.portraitFrame.minY - (108 + (stretchedTop - 108) * fraction)) < 0.0001)
        #expect(l.labelCenterX(width: 200, scale: l.titleScale) == 201 + (16 + 100 * l.titleScale - 201) * fraction)
        #expect(l.buttonsTop == 275 + 151 * fraction)
    }

    @Test func aShortWindowKeepsThePortraitCompact() {
        var l = layout()
        l.screenHeight = 430
        #expect(!l.expansionFits)
        l.screenHeight = 874
        #expect(l.expansionFits)
    }

    @Test func releaseSettlesOutsideTheSnapBand() {
        #expect(PeerInfoHeaderLayout.settledOffset(40) == 0)
        #expect(PeerInfoHeaderLayout.settledOffset(100) == 140)
        #expect(PeerInfoHeaderLayout.settledOffset(-20) == -20)
        #expect(PeerInfoHeaderLayout.settledOffset(300) == 300)
    }
}
