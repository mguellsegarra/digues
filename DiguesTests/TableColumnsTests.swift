import CoreGraphics
import Testing

@testable import Digues

struct TableColumnsTests {
    @Test func columnsThatFitKeepTheirNaturalWidth() {
        let result = TableColumns.widths(natural: [80, 120], unbreakable: [60, 70], available: 300)
        #expect(result.widths == [80, 120])
        #expect(!result.scrolls)
    }

    @Test func wideColumnsShrinkToTheAvailableWidthAndANarrowOneKeepsItsWidth() {
        let result = TableColumns.widths(natural: [40, 400, 400], unbreakable: [40, 70, 70], available: 300)
        #expect(result.widths[0] == 40)
        #expect(result.widths.reduce(0, +) == 300)
        #expect(!result.scrolls)
    }

    @Test func columnsThatOverflowAtTheirFloorsScroll() {
        let result = TableColumns.widths(
            natural: Array(repeating: 200, count: 8), unbreakable: Array(repeating: 70, count: 8), available: 300)
        #expect(result.widths == Array(repeating: 70, count: 8))
        #expect(result.scrolls)
    }

    @Test func aLongWordWrapsInsteadOfMakingTheTableScroll() {
        let result = TableColumns.widths(natural: [900, 300, 300], unbreakable: [900, 60, 60], available: 300)
        #expect(!result.scrolls)
        #expect(result.widths.reduce(0, +) == 300)
    }
}
