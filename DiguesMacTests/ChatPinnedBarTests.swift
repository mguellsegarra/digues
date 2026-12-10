import AppKit
import Testing

@testable import Digues

@MainActor
struct ChatPinnedBarTests {
    @Test func clickingJumpsToTheDisplayedPinAndFollowsANewPinOnReload() throws {
        let older = try ChatHistoryFixture.message(1, text: "First\npin")
        let newer = try ChatHistoryFixture.message(2, text: "Second")
        let newest = try ChatHistoryFixture.message(3, text: "Third")
        let bar = ChatPinnedBar()
        var jumps: [Int] = []
        bar.onJump = { jumps.append($0) }
        bar.show([older, newer])
        #expect(!bar.isHidden)
        bar.performClick(nil)
        #expect(bar.accessibilityLabel() == String(localized: "Pinned message \(1) of \(2): \("First pin")"))
        bar.show([older, newer])
        bar.performClick(nil)
        bar.performClick(nil)
        bar.show([older, newer, newest])
        bar.performClick(nil)
        #expect(jumps == [2, 1, 2, 3])
        bar.show([])
        #expect(bar.isHidden)
    }
}
