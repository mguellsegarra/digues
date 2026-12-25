import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct MessageTableTests {
    private func table(_ text: String) throws -> MessageMarkup.Table {
        guard case .table(let table) = try #require(MessageMarkup.format(text).blocks.first) else {
            Issue.record("No table in \(text)")
            throw CancellationError()
        }
        return table
    }

    /// Row heights come from CoreText; the cells are drawn by SwiftUI. They must agree or rows clip or gape.
    @Test(arguments: [
        ("Short", false, 200.0), ("Several words that wrap onto more lines", false, 90.0),
        ("**Bold** and `code` and a link https://example.org/path", false, 120.0), ("Header cell text", true, 70.0),
        ("日本語のテキストは単語の間で折り返します", false, 80.0), ("✅ done 👍 and 한국어 텍스트", false, 60.0),
    ])
    func measuredHeightMatchesTheDrawnCell(text: String, header: Bool, width: CGFloat) throws {
        let inline = try #require(MessageMarkup.format(text).blocks.first?.inlines.first)
        for base in [DiguesTypography.defaultBaseSize, 23] {
            let drawn = UIHostingController(
                rootView: InlineMarkupText(
                    inline: inline, base: base, textColor: .black, linkColor: .blue, revealed: .constant(true),
                    cell: header ? .header : .body)
            ).sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            let measure = MessageTextStyle.measure(inline, base: base, cell: header ? .header : .body)
            let measured = TableMetrics.textHeight(
                measure, width: width, lineSpacing: DiguesTypography.messageLineSpacing(size: base))
            #expect(abs(drawn.height - measured) < 1, "\(text) at \(base): drawn \(drawn.height), measured \(measured)")
            // A column at the measured natural width keeps the cell on one line.
            let natural = TableMetrics.lineWidth(measure)
            let oneLine = UIHostingController(
                rootView: InlineMarkupText(
                    inline: inline, base: base, textColor: .black, linkColor: .blue, revealed: .constant(true),
                    cell: header ? .header : .body)
            ).sizeThatFits(in: CGSize(width: natural, height: .greatestFiniteMagnitude))
            #expect(oneLine.height < measure.size().height * 1.5, "\(text) wrapped at its natural width \(natural)")
        }
    }

    @Test func narrowTableStretchesAndWideTableWrapsBetweenWords() throws {
        let base = DiguesTypography.defaultBaseSize
        let small = try table("| A | B | C |\n|---|:-:|--:|\n| 1 | 2 | 3 |")
        let fit = TableMetrics.make(small, base: base, available: 280)
        #expect(abs(fit.width - 280) < 0.01)
        #expect(fit.heights.count == 2)

        let wide = try table(
            "| Name | Address | Department | Telephone | Notes |\n|---|---|---|---|---|\n"
                + "| Somebody | somewhere-long@example.org | Engineering | +34 600 000 000 | Long free text here |")
        let wrapped = TableMetrics.make(wide, base: base, available: 250)
        let padding = 2 * TableMetrics.padding(base: base).width
        let words = (wide.header.indices).map { column in
            ([wide.header] + wide.rows).map {
                TableMetrics.widestSegment(MessageTextStyle.measure($0[column], base: base, cell: .body))
            }.max() ?? 0
        }
        for (width, word) in zip(wrapped.widths, words) {
            #expect(width >= min(word + padding, 125), "a column of \(width) breaks a word of \(word)")
        }
        // Full screen every column takes its natural width, so the same table is shorter.
        let full = TableMetrics.make(wide, base: base, available: .infinity)
        #expect(full.width >= wrapped.width && full.height < wrapped.height)
    }

    // Typed on purpose: inferred inside `@Test`, these nested literals took the compiler 4.6 s.
    private nonisolated static let columnCases:
        [(natural: [Double], unbreakable: [Double], available: Double, expected: [Double])] = [
            // Fits: natural widths.
            ([40.0, 60], [40.0, 60], 200.0, [40.0, 60]),
            // A narrow column keeps its width; the long ones share the rest in proportion.
            ([40.0, 400, 200], [40.0, 70, 70], 300.0, [40.0, 173, 87]),
            // Words that don't fit stay whole: the table runs past the bubble instead.
            ([300.0, 300, 300, 300], [100.0, 100, 100, 100], 300.0, [100.0, 100, 100, 100]),
            // A word over half the bubble (a URL) still wraps.
            ([400.0, 400], [400.0, 400], 300.0, [150.0, 150]),
            // Short words keep the six-character floor.
            ([300.0, 300, 300, 300, 300], [20.0, 20, 20, 20, 20], 250.0, [70.0, 70, 70, 70, 70]),
            // Rounding never takes a column below its longest word: 82.5 each rounds down, the two points left go first.
            ([500.0, 500, 500, 500], [82.0, 82, 82, 82], 330.0, [83.0, 83, 82, 82]),
        ]

    @Test(arguments: columnCases)
    func columnsNeverBreakAWord(natural: [Double], unbreakable: [Double], available: Double, expected: [Double]) {
        let widths = TableMetrics.fit(
            natural: natural.map { CGFloat($0) }, unbreakable: unbreakable.map { CGFloat($0) }, minimum: 70,
            available: available)
        #expect(widths == expected.map { CGFloat($0) })
    }

    /// History rows are sized offscreen from the same layout; the bubble must take exactly the preview's height.
    @Test(arguments: [
        ("| A | B |\n|---|---|\n| 1 | 2 |", false, false),
        ("| N |\n|---|\n" + (1...30).map { "| row \($0) |" }.joined(separator: "\n"), true, false),
        (
            "| Alpha | Bravo | Charlie | Delta | Echo |\n|---|---|---|---|---|\n| internationalization | telecommunications "
                + "| responsibilities | characterization | x |", false, true
        ),
    ])
    func bubbleTakesThePreviewHeight(text: String, cutBottom: Bool, cutSide: Bool) throws {
        let table = try table(text)
        for base in [DiguesTypography.defaultBaseSize, 23] {
            let preview = TableMetrics.preview(table, base: base, available: 260)
            #expect(preview.cutBottom == cutBottom && preview.cutSide == cutSide, "\(text) at \(base)")
            #expect((preview.footer > 0) == (cutBottom || cutSide))
            // Only a whole table shows the expand mark, so only it reserves the mark's room.
            #expect((preview.metrics.markInset > 0) == !(cutBottom || cutSide))
            #expect(preview.height == (cutBottom ? preview.visible + preview.footer : preview.metrics.height + preview.footer))
            if cutBottom {
                let line =
                    MessageTextStyle.uiFont([], base: base, cell: .body).lineHeight
                    + DiguesTypography.messageLineSpacing(size: base)
                #expect(preview.visible == (TableMetrics.previewLines * line).rounded())
            }
            let view = MessageTableView(
                table: table, base: base, textColor: Color.black, linkColor: Color.blue, revealed: .constant(false))
            let drawn = UIHostingController(rootView: view).sizeThatFits(
                in: CGSize(width: 260, height: CGFloat.greatestFiniteMagnitude))
            // The host snaps the height up to the pixel grid (a third of a point here).
            #expect(
                drawn.height >= preview.height && drawn.height - preview.height < 0.34,
                "\(text) at \(base): drawn \(drawn.height), measured \(preview.height)")
        }
    }

    @Test func fullScreenCapsColumnsAtFortyCharacters() throws {
        let long = String(repeating: "word ", count: 30)
        let metrics = TableMetrics.make(
            try table("| A | B |\n|---|---|\n| \(long) | x |"), base: DiguesTypography.defaultBaseSize, available: .infinity)
        let font = MessageTextStyle.uiFont([], base: DiguesTypography.defaultBaseSize, cell: .body)
        let character = NSAttributedString(string: "0", attributes: [.font: font]).size().width
        let padding = TableMetrics.padding(base: DiguesTypography.defaultBaseSize)
        #expect(metrics.widths[0] == (40 * character).rounded(.up) + 2 * padding.width)
        #expect(metrics.heights[1] > metrics.heights[0])
        #expect(padding == CGSize(width: 9, height: 5))
        #expect(TableMetrics.padding(base: 60) == CGSize(width: 12, height: 7))
    }

    @Test func voiceOverNeverSpeaksAnUnrevealedSpoiler() throws {
        let cell = try table("| a ||secret|| b |\n|---|").header[0]
        #expect(!MessageTableView.spoken(cell, revealed: false).contains("secret"))
        #expect(MessageTableView.spoken(cell, revealed: true) == cell.text)
    }

    @Test func unbreakableWidthIsAWordOrOneCJKCharacter() {
        let font = MessageTextStyle.uiFont([], base: DiguesTypography.defaultBaseSize)
        func attributed(_ text: String) -> NSAttributedString { NSAttributedString(string: text, attributes: [.font: font]) }
        #expect(TableMetrics.widestSegment(attributed("tiny enormousword")) == TableMetrics.lineWidth(attributed("enormousword")))
        let cjk = attributed("日本語のテキスト")
        #expect(TableMetrics.widestSegment(cjk) < TableMetrics.lineWidth(cjk) / 3)
    }

    @Test func nestedItemsStartUnderTheirParentsText() throws {
        guard case .list(let items) = try #require(MessageMarkup.format("- a\n  - b\n    - c\n- d").blocks.first) else {
            Issue.record("Not a list")
            return
        }
        let layout = MessageListView.layout(items, base: DiguesTypography.defaultBaseSize)
        #expect(layout[1].indent == layout[0].marker + layout[0].gap)
        #expect(layout[2].indent == layout[1].indent + layout[1].marker + layout[1].gap)
        #expect(layout[3].indent == 0)
    }

    @Test func orderedMarkersShareAGutterSizedForTheWidestNumber() throws {
        let text = (1...10).map { "\($0). item" }.joined(separator: "\n")
        guard case .list(let items) = try #require(MessageMarkup.format(text).blocks.first) else {
            Issue.record("Not a list")
            return
        }
        let font = MessageTextStyle.uiFont([], base: DiguesTypography.defaultBaseSize)
        let layout = MessageListView.layout(items, base: DiguesTypography.defaultBaseSize)
        let ten = TableMetrics.lineWidth(NSAttributedString(string: "10.", attributes: [.font: font]))
        #expect(layout.allSatisfy { $0.marker == ten && $0.indent == 0 })
        #expect(MessageListView.label(.task(checked: true)) == "✅")
    }
}
