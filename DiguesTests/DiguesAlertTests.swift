import Testing

@testable import Digues

@Suite("DiguesAlert arrangement")
struct DiguesAlertTests {
    @Test("Two short automatic actions sit side by side")
    func twoShortAutomaticActionsSitHorizontally() {
        let arrangement = DiguesAlertArrangement.resolve(layout: .automatic, actionCount: 2, fitsHalfWidth: true)
        #expect(arrangement == .horizontal)
    }

    @Test("Two overflowing automatic actions stack reversed so primary sits on top")
    func twoOverflowingAutomaticActionsStackReversed() {
        let arrangement = DiguesAlertArrangement.resolve(layout: .automatic, actionCount: 2, fitsHalfWidth: false)
        #expect(arrangement == .vertical(reversed: true))
    }

    @Test(
        "Explicit vertical layout or three actions stack in order",
        arguments: [(DiguesAlertLayout.vertical, 2, true), (.automatic, 3, true), (.automatic, 1, true)])
    func verticalOrNonPairActionsStackInOrder(layout: DiguesAlertLayout, count: Int, fits: Bool) {
        let arrangement = DiguesAlertArrangement.resolve(layout: layout, actionCount: count, fitsHalfWidth: fits)
        #expect(arrangement == .vertical(reversed: false))
    }
}
