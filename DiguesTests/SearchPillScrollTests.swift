import CoreGraphics
import Testing

@testable import Digues

/// 44pt field, 3pt under the bar, 55pt band.
struct SearchPillScrollTests {
    @Test func restsFullyShown() {
        let layout = SearchPillScroll.layout(offset: 0)
        #expect(layout.top == CGFloat(3))
        #expect(layout.height == CGFloat(44))
    }

    @Test func followsAPullDown() {
        #expect(SearchPillScroll.layout(offset: -20).top == CGFloat(23))
    }

    @Test func pinsUnderTheBarAndShrinks() {
        let layout = SearchPillScroll.layout(offset: 13)
        #expect(layout.top == CGFloat(0))
        #expect(layout.height == CGFloat(34))
        #expect(SearchPillScroll.layout(offset: 200).height == CGFloat(0))
    }

    @Test func snapsHalfShownBand() {
        #expect(SearchPillScroll.snapTarget(offset: 0) == nil)
        #expect(SearchPillScroll.snapTarget(offset: 10) == true)
        #expect(SearchPillScroll.snapTarget(offset: 50) == false)
        #expect(SearchPillScroll.snapTarget(offset: 55) == nil)
    }
}
