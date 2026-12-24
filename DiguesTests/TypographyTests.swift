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

    @MainActor @Test(arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility1], ["", "a"])
    func composerLineMatchesTextView(size: DynamicTypeSize, text: String) {
        let font = ComposerTextView.font(size)
        let input = ComposerTextView.InputView()
        input.font = font
        input.textContainerInset = ComposerTextView.insets
        input.textContainer.lineFragmentPadding = 0
        input.attributedText = NSAttributedString(string: text, attributes: ComposerTextView.attributes(font))
        input.typingAttributes = ComposerTextView.attributes(font)
        let measured = input.sizeThatFits(CGSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        #expect(max(DiguesMetrics.Composer.rowHeight, ceil(measured.height)) == ComposerTextView.singleLineHeight(font))
    }

    @MainActor @Test func composerSendButtonIsCircularGlass() {
        let button = ComposerSendButton.Control(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        button.icon.image = UIImage(systemName: "arrow.up")
        button.setNeedsLayout()
        button.layoutIfNeeded()
        #expect(button.glass.frame == button.bounds)
        #expect(abs(button.icon.center.y - 20) <= 0.5)
    }
}
