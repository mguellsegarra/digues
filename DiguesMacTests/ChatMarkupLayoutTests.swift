import AppKit
import Testing

@testable import Digues

@MainActor @Suite
struct ChatMarkupLayoutTests {
    private static let font = NSFont.systemFont(ofSize: 13)

    private static func format(_ text: String) -> (text: NSAttributedString, blocks: [ChatTextLayout.Block]) {
        ChatMessageText.format(
            text, font: font, ink: .labelColor, accent: .linkColor, revealed: false, query: "", selected: false)
    }

    @Test
    func blocksSplitAroundTablesAndDividersAndTheTextCopiesLikePlainText() throws {
        let source = "Intro\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\n---\n\n- item\n  - nested"
        let (text, blocks) = Self.format(source)
        #expect(text.string == MessageMarkup.plainText(source))
        let string = text.string as NSString
        try #require(blocks.count == 4)
        guard case .text(let intro) = blocks[0], case .table(let rows, _) = blocks[1], case .divider(let divider) = blocks[2],
            case .text(let list) = blocks[3]
        else { Issue.record("unexpected blocks \(blocks)"); return }
        #expect(string.substring(with: intro) == "Intro")
        #expect(rows.map { $0.map(string.substring(with:)) } == [["A", "B"], ["1", "2"]])
        #expect(divider == NSMaxRange(rows[1][1]) + 1)
        #expect(string.substring(with: list) == "• item\n  • nested")
    }

    @Test
    func listMarkersEndAtTheGutterAndNestedLevelsStartAtTheParentText() {
        #expect(ChatMessageText.listMarkerEnds(gutters: [14, 5, 5, 5], gap: 6) == [14, 25, 36, 47])
        let (text, blocks) = Self.format("9. nine\n10. ten")
        let layout = ChatTextLayout(text, blocks: blocks, width: 300)
        let string = text.string as NSString
        // The item texts start at the same x, so 9. and 10. share their right edge.
        let starts = ["nine", "ten"].map { layout.rects(for: string.range(of: $0)).first?.minX ?? -1 }
        #expect(starts[0] > 0 && abs(starts[0] - starts[1]) < 0.5)
    }

    @Test
    func aTableTooWideForItsFloorsScrollsAndHitTestingFollowsTheScroll() throws {
        let header = (1...6).map { "Column\($0)" }.joined(separator: " | ")
        let row = (1...6).map { "unbreakable\($0)value" }.joined(separator: " | ")
        let (text, blocks) = Self.format("| \(header) |\n|\(String(repeating: " - |", count: 6))\n| \(row) |")
        var layout = ChatTextLayout(text, blocks: blocks, width: 450)
        let table = try #require(layout.tables.first)
        #expect(table.viewport.width == 450 && table.maxScroll > 0)
        #expect(layout.size.width == 450 && layout.lastLineEnd == nil)
        let string = text.string as NSString
        let last = string.range(of: "unbreakable6value")
        #expect(layout.rects(for: last).isEmpty)
        layout.scroll[0] = table.maxScroll
        let rect = try #require(layout.rects(for: last).first)
        #expect(rect.maxX <= 450)
        let index = layout.boundary(at: CGPoint(x: rect.minX + 1, y: rect.midY))
        #expect(NSLocationInRange(index, NSRange(location: last.location, length: last.length + 1)))
    }

    @Test
    func theTimeGoesBelowAMessageThatEndsWithATable() throws {
        let message = try ChatHistoryFixture.message(30, text: "| A | B |\n| - | - |\n| 1 | 2 |", from: 12)
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 30)
        let layout = ChatRowLayout(entry: .item(item), width: 450, style: ChatRowStyle(), options: ChatRowOptions())
        let body = try #require(layout.body)
        let meta = try #require(layout.parts.last)
        #expect(meta.origin.y >= body.origin.y + body.layout.size.height)
    }
}
