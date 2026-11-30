import CoreGraphics
import Testing

@testable import Digues

struct PeerInfoHeaderLayoutTests {
    private func layout(offset: CGFloat = 0, expanded: Bool = false) -> PeerInfoHeaderLayout {
        PeerInfoHeaderLayout(
            width: 402, screenHeight: 874, statusBar: 54, offset: offset, isExpanded: expanded, hasSubtitle: true)
    }

    @Test func restingHeader() {
        let l = layout()
        #expect(l.avatarCenterY - 50 == 76)
        #expect(l.buttonsTop == 275)
        #expect(l.titleScale == 1)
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
        #expect(layout(expanded: true).expandedHeight == 500)
        #expect(layout(offset: -60, expanded: true).photoHeight == 560)
        #expect(layout(expanded: true).buttonsTop == 426)
        #expect(layout(expanded: true).titleScale == 0.8)
    }

    @Test func releaseSettlesOutsideTheSnapBand() {
        #expect(PeerInfoHeaderLayout.settledOffset(40) == 0)
        #expect(PeerInfoHeaderLayout.settledOffset(100) == 140)
        #expect(PeerInfoHeaderLayout.settledOffset(-20) == -20)
        #expect(PeerInfoHeaderLayout.settledOffset(300) == 300)
    }
}
