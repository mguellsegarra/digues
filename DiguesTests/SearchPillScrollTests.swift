import CoreGraphics
import Testing

@testable import Digues

/// 40pt field 2pt under the bar, 45pt band.
struct SearchPillScrollTests {
    @Test(arguments: [(-20, 44), (0, 44), (30, 22), (45, 11), (60, 0), (200, 0)])
    func contactSearchFoldsUnlessPinned(offset: Int, height: Int) {
        let layout = SearchPillScroll.contactLayout(offset: CGFloat(offset), pinned: false)
        #expect(layout.height == CGFloat(height))
        #expect(layout.top + layout.height <= max(0, 60 - CGFloat(offset)))
        #expect(SearchPillScroll.contactLayout(offset: CGFloat(offset), pinned: true).height == 44)
    }

    @Test func restsFullyShown() {
        let layout = SearchPillScroll.layout(offset: 0)
        #expect(layout.top == CGFloat(2))
        #expect(layout.height == CGFloat(40))
    }

    @Test func followsAPullDown() {
        #expect(SearchPillScroll.layout(offset: -20).top == CGFloat(22))
    }

    @Test func pinsUnderTheBarAndShrinks() {
        let layout = SearchPillScroll.layout(offset: 12)
        #expect(layout.top == CGFloat(0))
        #expect(layout.height == CGFloat(30))
        #expect(SearchPillScroll.layout(offset: 200).height == CGFloat(0))
    }

    @Test func snapsHalfShownBand() {
        #expect(SearchPillScroll.snapTarget(offset: 0) == nil)
        #expect(SearchPillScroll.snapTarget(offset: 10) == true)
        #expect(SearchPillScroll.snapTarget(offset: 30) == false)
        #expect(SearchPillScroll.snapTarget(offset: 45) == nil)
    }
}
