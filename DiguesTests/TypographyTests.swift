import SwiftUI
import Testing

@testable import Digues

struct TypographyTests {
    @Test(arguments: [11.0, 12, 13, 14, 15, 16, 17, 20, 23, 26, 28, 34])
    func defaultTextSizeKeepsTheDesignedPointSize(size: CGFloat) {
        #expect(DiguesFont(size: size).pointSize(for: .large) == size)
    }

    @Test func messageTextGrowsWithTheSystemTextSize() {
        let body = DiguesTypography.messageBody()
        #expect(body.pointSize(for: .xSmall) < 17)
        #expect(body.pointSize(for: .accessibility2) > body.pointSize(for: .xxxLarge))
    }

    @Test(arguments: [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5])
    func accessibilitySizesStopAtTheLargestStep(size: DynamicTypeSize) {
        #expect(DiguesTypography.messageBody().pointSize(for: size) == DiguesFontScale.extraLargeX2.pointSize)
    }
}
