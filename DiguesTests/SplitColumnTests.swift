import CoreGraphics
import Testing

@testable import Digues

struct SplitColumnTests {
    @Test(arguments: [
        // Unfolded landscape: a third, raised to the 320pt minimum.
        (CGSize(width: 951, height: 669), nil as CGRect?, 320.0),
        // A wide window: a third.
        (CGSize(width: 1366, height: 1024), nil, 455),
        // Half open: one pane on each side of the fold.
        (CGSize(width: 951, height: 669), CGRect(x: 460, y: 0, width: 31, height: 669), 475),
        // A fold across the window doesn't move the column.
        (CGSize(width: 951, height: 669), CGRect(x: 0, y: 320, width: 951, height: 30), 320),
        // Never more than half.
        (CGSize(width: 600, height: 800), nil, 300),
    ])
    func columnWidth(container: CGSize, fold: CGRect?, expected: Double) {
        #expect(SplitRoot.columnWidth(container: container, fold: fold) == CGFloat(expected))
    }
}
