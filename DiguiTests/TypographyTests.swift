import SwiftUI
import Testing

@testable import Digui

struct TypographyTests {
    @Test(arguments: [11.0, 12, 13, 14, 15, 16, 17, 20, 23, 26, 28, 34])
    func defaultTextSizeKeepsTheDesignedPointSize(size: CGFloat) {
        #expect(DiguiFont(size: size).pointSize(for: .large) == size)
    }

    @Test func messageTextGrowsWithTheSystemTextSize() {
        let body = DiguiTypography.messageBody()
        #expect(body.pointSize(for: .xSmall) < 17)
        #expect(body.pointSize(for: .accessibility2) > body.pointSize(for: .xxxLarge))
    }
}
