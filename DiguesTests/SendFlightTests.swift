import SwiftUI
import Testing
import UIKit

@testable import Digues

struct SendFlightTests {
    @Test(arguments: [
        // Stale recycled tall bubble inside a 32pt 1-line cell.
        (
            CGRect(x: 215, y: 0, width: 181, height: 82),
            CGRect(x: 226, y: 6, width: 70, height: 20),
            CGRect(x: 0, y: 0, width: 402, height: 32),
            false
        ),
        // Stale recycled narrow tall bubble inside a 32pt 1-line cell.
        (
            CGRect(x: 283, y: 0, width: 113, height: 82),
            CGRect(x: 80, y: 6, width: 220, height: 20),
            CGRect(x: 0, y: 0, width: 402, height: 32),
            false
        ),
        // Text outside bubble bounds.
        (
            CGRect(x: 250, y: 0, width: 120, height: 35),
            CGRect(x: 100, y: 6, width: 180, height: 20),
            CGRect(x: 0, y: 0, width: 402, height: 35),
            false
        ),
        // Recycled incoming bubble on the leading edge is rejected for outgoing flights.
        (
            CGRect(x: 3, y: 0, width: 120, height: 35),
            CGRect(x: 14, y: 6, width: 65, height: 20),
            CGRect(x: 0, y: 0, width: 402, height: 35),
            false
        ),
        // Valid 1-line outgoing bubble inside its cell.
        (
            CGRect(x: 266, y: 0, width: 130, height: 35),
            CGRect(x: 277, y: 6, width: 65, height: 20),
            CGRect(x: 0, y: 0, width: 402, height: 35),
            true
        ),
        // Valid wide 1-line outgoing bubble inside its cell.
        (
            CGRect(x: 86, y: 0, width: 310, height: 35),
            CGRect(x: 97, y: 6, width: 245, height: 20),
            CGRect(x: 0, y: 0, width: 402, height: 35),
            true
        ),
    ])
    func validFlightRectsRejectsStaleRecycledFrames(bubble: CGRect, text: CGRect, bounds: CGRect, expected: Bool) {
        #expect(HistoryMessageCell.validFlightRects(bubble: bubble, text: text, in: bounds) == expected)
    }

    @Test(arguments: [
        // 1-line composer -> 1-line bubble: crossfades input, text aligned to first line.
        (
            CGRect(x: 266, y: 480, width: 130, height: 35),
            CGRect(x: 277, y: 486, width: 65, height: 20),
            CGRect(x: 62, y: 525, width: 286, height: 40),
            CGPoint(x: 74, y: 534.5), CGFloat(555.5), true,
            CGPoint(x: -204, y: 50), CGRect(x: 0, y: -5, width: 286, height: 40),
            CGPoint(x: 1, y: -1.5), true, true
        ),
        // 2-line wrapped composer -> 1-line bubble: no wrapped crossfade over 1-line bubble.
        (
            CGRect(x: 86, y: 480, width: 310, height: 35),
            CGRect(x: 97, y: 486, width: 245, height: 20),
            CGRect(x: 62, y: 504, width: 286, height: 61),
            CGPoint(x: 74, y: 513.5), CGFloat(555.5), false,
            CGPoint(x: -24, y: 50), CGRect(x: 0, y: -26, width: 286, height: 61),
            CGPoint(x: 1, y: -22.5), true, false
        ),
        // 4-line composer -> 4-line bubble: multi-line, bottom-aligned, no 1-line crossfade.
        (
            CGRect(x: 86, y: 410, width: 310, height: 105),
            CGRect(x: 97, y: 416, width: 280, height: 84),
            CGRect(x: 62, y: 462, width: 286, height: 103),
            CGPoint(x: 74, y: 471.5), CGFloat(555.5), false,
            CGPoint(x: -24, y: 50), CGRect(x: 0, y: 2, width: 286, height: 103),
            CGPoint(x: 1, y: 5.5), false, false
        ),
    ])
    func geometryComputesCrossfadeAndAlignedOffsets(
        bubble: CGRect, text: CGRect, field: CGRect, typed: CGPoint, typedBottom: CGFloat, inputOneLine: Bool,
        expectedStart: CGPoint, expectedFieldStart: CGRect, expectedTextOffset: CGPoint,
        expectedBubbleOneLine: Bool, expectedCrossfade: Bool
    ) {
        let plan = SendFlight.geometry(
            bubble: bubble, text: text, lineHeight: 21, field: field, typed: typed, typedBottom: typedBottom,
            inputOneLine: inputOneLine)
        #expect(plan.start == expectedStart)
        #expect(plan.fieldStart == expectedFieldStart)
        #expect(plan.textOffset == expectedTextOffset)
        #expect(plan.bubbleOneLine == expectedBubbleOneLine)
        #expect(plan.crossfadeInput == expectedCrossfade)
    }

    @Test(arguments: [
        (CGSize(width: 40, height: 32), CGFloat(16)),
        (CGSize(width: 60, height: 35), CGFloat(16)),
        (CGSize(width: 130, height: 35), CGFloat(18)),
        (CGSize(width: 310, height: 120), CGFloat(12)),
    ])
    func backgroundSliceLeavesStretchableCenter(size: CGSize, radius: CGFloat) {
        let slice = SendFlight.backgroundSlice(size: size, radius: radius)
        #expect(slice.capInsets.left + slice.capInsets.right < slice.renderSize.width)
        #expect(slice.capInsets.top + slice.capInsets.bottom < slice.renderSize.height)
    }

    @MainActor @Test func backgroundImageUsesRequestedScaleAndSafeCaps() throws {
        let image = try #require(
            SendFlight.background(size: CGSize(width: 60, height: 35), position: .last, theme: .night, radius: 16, scale: 3))
        #expect(image.scale == 3)
        #expect(image.capInsets.top + image.capInsets.bottom < image.size.height)
        #expect(image.capInsets.left + image.capInsets.right < image.size.width)
    }
}
