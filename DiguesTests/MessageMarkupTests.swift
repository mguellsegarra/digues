import Foundation
import Testing
import UIKit

@testable import Digues

struct MessageMarkupTests {
    @MainActor @Test(arguments: [true, false])
    func downwardComposerFlickPreservesTextSelection(hasSelection: Bool) {
        let dismisses = ComposerBar.dismissesKeyboard(
            translation: CGSize(width: 4, height: 75), predictedEnd: CGSize(width: 5, height: 165), hasSelection: hasSelection)
        #expect(dismisses == !hasSelection)
    }

    private func styles(_ text: String) -> [(String, MessageMarkup.Style)] {
        let inline = MessageMarkup.inline(text)
        let source = inline.text as NSString
        return inline.runs.filter { !$0.style.isEmpty }.map { (source.substring(with: $0.range), $0.style) }
    }

    @Test func inlineMarkersBecomeStyles() {
        let inline = MessageMarkup.inline("**b** __b2__ *i* _i2_ ~~s~~ `c` ||sp||")
        #expect(inline.text == "b b2 i i2 s c sp")
        let found = styles("**b** __b2__ *i* _i2_ ~~s~~ `c` ||sp||")
        #expect(found.map(\.0) == ["b", "b2", "i", "i2", "s", "c", "sp"])
        #expect(found.map(\.1) == [.bold, .bold, .italic, .italic, .strike, .code, .spoiler])
    }

    @Test func stylesNest() {
        let found = styles("**bold _both_**")
        #expect(found.map(\.0) == ["bold ", "both"])
        #expect(found[1].1 == [.bold, .italic])
    }

    @Test func codeProtectsItsContents() {
        #expect(MessageMarkup.inline("`**not bold**`").text == "**not bold**")
        #expect(styles("`**x**`").map(\.1) == [.code])
    }

    @Test(arguments: [
        ("/me waves", "waves"), ("/me  is a **minairon** ", "is a **minairon**"), ("/me", nil), ("/meow", nil), ("a /me b", nil),
    ])
    func meActionNeedsTheLeadingCommand(text: String, action: String?) {
        #expect(MessageMarkup.meAction(text) == action)
    }

    @Test func actionPreviewReadsAsTheSender() {
        #expect(MessageMarkup.actionPreview("/me waves from the **Pyrenees**", by: "Marc") == "Marc waves from the Pyrenees")
        #expect(MessageMarkup.actionPreview("hello", by: "Marc") == nil)
    }

    @Test func plainTextStaysPlain() {
        for text in ["2 * 3 * 4", "snake_case_name", "a ** b", "price: 5*", "un*closed", "x__y__z"] {
            #expect(MessageMarkup.inline(text).text == text, "\(text)")
        }
    }

    @Test func backslashEscapes() {
        #expect(MessageMarkup.inline(#"\*not italic\*"#).text == "*not italic*")
        #expect(styles(#"\*not italic\*"#).isEmpty)
    }

    @Test func writtenLinksHideTheirAddress() throws {
        let inline = MessageMarkup.inline("see [the docs](https://example.org/docs) or https://example.net")
        #expect(inline.text == "see the docs or https://example.net")
        let links = inline.runs.filter { $0.link != nil }
        #expect(links.map { $0.link?.host() } == ["example.org", "example.net"])
        #expect(links.map(\.hidesURL) == [true, false])
        // Schemes that may not leave the app stay text.
        #expect(MessageMarkup.inline("[x](javascript:alert(1))").runs.allSatisfy { $0.link == nil })
    }

    @Test func linksInsideCodeAreNotDetected() {
        #expect(MessageMarkup.format("`https://example.org`").links.isEmpty)
        #expect(MessageLinks.firstWebURL(in: "```\nhttps://example.org\n```") == nil)
    }

    @Test func headings() {
        #expect(MessageMarkup.inline("# Title").text == "Title")
        #expect(styles("# Title").first?.1 == .heading1)
    }

    @Test func blocks() {
        let text = "intro\n```swift\nlet a = 1\n```\n> quoted **line**\n> second\nafter"
        let blocks = MessageMarkup.blocks(in: text)
        #expect(blocks.count == 4)
        #expect(blocks[0] == .paragraph(MessageMarkup.inline("intro")))
        #expect(blocks[1] == .code(language: "swift", text: "let a = 1", highlights: true))
        #expect(blocks[2] == .quote(MessageMarkup.inline("quoted **line**\nsecond")))
        #expect(blocks[3] == .paragraph(MessageMarkup.inline("after")))
    }

    @Test func oneLineFenceHasNoLanguage() {
        #expect(MessageMarkup.blocks(in: "```print(1)```") == [.code(language: nil, text: "print(1)", highlights: true)])
    }

    @Test func aFenceCutOffByTheCoreRunsToTheEnd() {
        #expect(
            MessageMarkup.blocks(in: "commit\n```diff\n+a\n-b [...]")
                == [.paragraph(MessageMarkup.inline("commit")), .code(language: "diff", text: "+a\n-b [...]", highlights: true)])
        #expect(MessageMarkup.blocks(in: "type ``` to start") == [.paragraph(MessageMarkup.inline("type ``` to start"))])
    }

    @Test func diffLinesTakeTheirColour() {
        let code = "--- a/x.c\n+++ b/x.c\n@@ -1 +1 @@\n-old\n+new\n same"
        let kinds = CodeHighlighter.tokens(in: code, language: "diff").map { ((code as NSString).substring(with: $0.0), $0.1) }
        #expect(kinds.map(\.0) == ["--- a/x.c", "+++ b/x.c", "@@ -1 +1 @@", "-old", "+new"])
        #expect(kinds.map(\.1) == [.comment, .comment, .function, .deleted, .inserted])
    }

    private typealias Item = MessageMarkup.ListItem

    private func table(_ text: String) throws -> MessageMarkup.Table {
        let blocks = MessageMarkup.blocks(in: text)
        guard blocks.count == 1, case .table(let table) = blocks[0] else {
            Issue.record("not one table: \(blocks)")
            throw CancellationError()
        }
        return table
    }

    @Test func pipeTablesKeepCellsAndAlignment() throws {
        let table = try table("| a | **bb** |  c |\n|---|---:|:-:|\n| ccc | d | [x](https://example.org) |")
        #expect(table.header.map(\.text) == ["a", "bb", "c"])
        #expect(table.rows.map { $0.map(\.text) } == [["ccc", "d", "x"]])
        #expect(table.alignments == [.left, .right, .center])
        #expect(table.header[1].runs.contains { $0.style == .bold })
        let linked = MessageMarkup.format("| a | b |\n|-|-|\n| [x](https://example.org) | y |")
        #expect(linked.links.map { $0.host() } == ["example.org"])
        #expect(table.alignedText == "a   |  bb |  c \n----+-----+----\nccc |   d |  x ")
    }

    @Test(arguments: [
        (#"| a\|b | c |"#, ["a|b", "c"]),
        ("| `a|b` | c |", ["a|b", "c"]),
        ("| ||x|y|| | c |", ["x|y", "c"]),
    ])
    func tableCellsKeepProtectedPipes(header: String, cells: [String]) throws {
        let table = try table("\(header)\n|-|-|")
        #expect(table.header.map(\.text) == cells)
    }

    @Test func spoilerInATableCell() throws {
        let formatted = MessageMarkup.format("| a | ||b|| |\n|-|-|")
        #expect(formatted.hasSpoiler)
        #expect(MessageMarkup.preview("| a | ||secret|| |\n|-|-|\n| c | d |") == "a | ⠿⠿⠿⠿⠿⠿\nc | d")
        #expect(MessageMarkup.plainText("| a | ||secret|| |\n|-|-|\n| c | d |") == "a\tsecret\nc\td")
    }

    @Test func oneColumnAndRaggedTables() throws {
        let single = try table("| only |\n|---|\n| one |\n| two |")
        #expect(single.header.map(\.text) == ["only"])
        #expect(single.rows.map { $0.map(\.text) } == [["one"], ["two"]])
        // One column needs its outer pipes.
        #expect(MessageMarkup.blocks(in: "only\n---").contains(.divider))

        let ragged = try table("a | b | c\n-|-|-\n1 |\n1 | 2 | 3 | 4")
        #expect(ragged.rows.map { $0.map(\.text) } == [["1", "", ""], ["1", "2", "3"]])
    }

    @Test func oversizedTablesStayMonospacedText() {
        let header = (1...17).map { "c\($0)" }.joined(separator: " | ")
        let separator = Array(repeating: "-", count: 17).joined(separator: " | ")
        let blocks = MessageMarkup.blocks(in: "\(header)\n\(separator)\n")
        guard case .code(nil, let text, false) = blocks.first else {
            Issue.record("expected the monospaced fallback: \(blocks)")
            return
        }
        #expect(text.hasPrefix("c1 "))
        let rows = String(repeating: "| a | b |\n", count: 250)
        guard case .code = MessageMarkup.blocks(in: "| x | y |\n|-|-|\n" + rows).first else {
            Issue.record("expected the monospaced fallback for 502 cells")
            return
        }
    }

    @Test(arguments: ["---", "***", "___", "- - -", " * * * ", "_____"])
    func dividers(line: String) {
        #expect(MessageMarkup.blocks(in: line) == [.divider])
        #expect(
            MessageMarkup.blocks(in: "text\n\(line)\nmore")
                == [.paragraph(MessageMarkup.inline("text")), .divider, .paragraph(MessageMarkup.inline("more"))])
    }

    @Test func dividersStayCodeInsideFencesAndTextNextToWords() {
        #expect(MessageMarkup.blocks(in: "```\n---\n```") == [.code(language: nil, text: "---", highlights: true)])
        #expect(MessageMarkup.blocks(in: "--- a/x.c") == [.paragraph(MessageMarkup.inline("--- a/x.c"))])
        #expect(MessageMarkup.blocks(in: "a\n\n---\n\nb").count == 3)  // blank lines around add no gap
    }

    @Test func bulletsAndOrderedLists() {
        #expect(
            MessageMarkup.blocks(in: "Steps:\n- one\n* **two**\n+ three")
                == [
                    .paragraph(MessageMarkup.inline("Steps:")),
                    .list([
                        Item(level: 0, marker: .bullet, content: MessageMarkup.inline("one")),
                        Item(level: 0, marker: .bullet, content: MessageMarkup.inline("**two**")),
                        Item(level: 0, marker: .bullet, content: MessageMarkup.inline("three")),
                    ]),
                ])
        #expect(
            MessageMarkup.blocks(in: "9. nine\n10. ten")
                == [
                    .list([
                        Item(level: 0, marker: .ordered(9), content: MessageMarkup.inline("nine")),
                        Item(level: 0, marker: .ordered(10), content: MessageMarkup.inline("ten")),
                    ])
                ])
        // Only a list starting at 1 interrupts a paragraph.
        #expect(MessageMarkup.blocks(in: "In\n2024. was good").count == 1)
    }

    @Test func markupInsideAFenceStaysCode() {
        let source = "| a | b |\n|---|---|\n| **1** | 2 |\n---\n- item"
        #expect(MessageMarkup.blocks(in: "```\n\(source)\n```") == [.code(language: nil, text: source, highlights: true)])
    }

    @Test func anotherMarkerKindStartsAnotherList() {
        let blocks = MessageMarkup.blocks(in: "- a\n\n1. one\n- [ ] todo\n- b")
        #expect(
            blocks == [
                .list([Item(level: 0, marker: .bullet, content: MessageMarkup.inline("a"))]),
                .list([Item(level: 0, marker: .ordered(1), content: MessageMarkup.inline("one"))]),
                .list([Item(level: 0, marker: .task(checked: false), content: MessageMarkup.inline("todo"))]),
                .list([Item(level: 0, marker: .bullet, content: MessageMarkup.inline("b"))]),
            ])
    }

    @Test func nestedItemsAndContinuationLines() {
        let blocks = MessageMarkup.blocks(in: "1. first\n   still first\n   - inner\n      - deeper\n\n2. second\nafter")
        #expect(
            blocks == [
                .list([
                    Item(level: 0, marker: .ordered(1), content: MessageMarkup.inline("first\nstill first")),
                    Item(level: 1, marker: .bullet, content: MessageMarkup.inline("inner")),
                    Item(level: 2, marker: .bullet, content: MessageMarkup.inline("deeper")),
                    Item(level: 0, marker: .ordered(2), content: MessageMarkup.inline("second")),
                ]),
                .paragraph(MessageMarkup.inline("after")),
            ])
    }

    @Test(arguments: [("- [ ] todo", false), ("* [x] done", true), ("- [X] Done", true)])
    func taskItems(line: String, checked: Bool) {
        guard case .list(let items) = MessageMarkup.blocks(in: line).first else {
            Issue.record("not a list")
            return
        }
        #expect(items.first?.marker == .task(checked: checked))
        #expect(MessageMarkup.preview(line) == (checked ? "✅ " : "⬜ ") + String(line.dropFirst(6)))
    }

    @Test func listPreviewsAndCopiesKeepMarkers() {
        let text = "- a ||s||\n  - b\n1. [c](https://example.org)"
        #expect(MessageMarkup.preview(text) == "• a ⠿\n• b\n1. c")
        #expect(MessageMarkup.plainText(text) == "• a s\n  • b\n1. c")
        #expect(MessageMarkup.format(text).hasSpoiler)
        #expect(MessageMarkup.format(text).links.map { $0.host() } == ["example.org"])
        #expect(MessageMarkup.preview("a\n---\nb") == "a\nb")
    }

    /// The core's chat summary has the message's lines joined with spaces.
    @Test(arguments: [
        ("from launch.sh: --- You are reviewing", "from launch.sh: You are reviewing"),
        (
            "Status: | PR | **Title** | |---|:---:| | #1 | Fix | | #2 | Add | Done",
            "Status: | PR | Title | #1 | Fix | #2 | Add | Done"
        ),
        ("a > b > c", "a b c"),
        ("pipes a|b stay", "pipes a|b stay"),
        ("a - b -- c", "a - b -- c"),
    ])
    func summariesDropFlattenedBlockMarkup(summary: String, expected: String) {
        #expect(MessageMarkup.summaryPreview(summary) == expected)
    }

    @Test func previewsHideSpoilersAndMarkers() {
        #expect(MessageMarkup.preview("**hi** ||secret||") == "hi ⠿⠿⠿⠿⠿⠿")
        #expect(MessageMarkup.plainText("**hi** ||secret||") == "hi secret")
        #expect(MessageMarkup.preview("no markup here") == "no markup here")
    }

    @Test func highlighterFindsTokens() {
        let code = "let x = 42 // answer\nprint(\"hi\")"
        let kinds = CodeHighlighter.tokens(in: code).map { ((code as NSString).substring(with: $0.0), $0.1) }
        #expect(kinds.contains { $0 == ("let", .keyword) })
        #expect(kinds.contains { $0 == ("42", .number) })
        #expect(kinds.contains { $0 == ("// answer", .comment) })
        #expect(kinds.contains { $0 == ("print", .function) })
        #expect(kinds.contains { $0 == ("\"hi\"", .string) })
    }

    @Test func hugeLinesSkipMarkup() {
        let text = String(repeating: "[**a ", count: 5000)
        let formatted = MessageMarkup.format(text)
        #expect(
            formatted.blocks == [
                .paragraph(
                    MessageMarkup.Inline(
                        text: text,
                        runs: [
                            MessageMarkup.Run(
                                range: NSRange(location: 0, length: (text as NSString).length), style: [], link: nil)
                        ]))
            ])
    }

    @Test func longMessagesKeepTheirMarkupLineByLine() {
        let filler = String(repeating: "word ", count: 4000)  // 20k units, many lines below the cap
        let text = (0..<10).map { _ in String(filler.prefix(2000)) }.joined(separator: "\n") + "\n**end**"
        let blocks = MessageMarkup.format(text).blocks
        guard case .paragraph(let inline) = blocks.last else {
            Issue.record("expected a paragraph")
            return
        }
        #expect(inline.text.hasSuffix("\nend"))
        // A line full of brackets stays linear.
        #expect(MessageMarkup.inline(String(repeating: "[", count: 7999)).text.count == 7999)
    }

    @Test func messagesCannotTriggerInternalActions() throws {
        let copy = try #require(MessageTextAction.url(copying: "x"))
        #expect(MessageMarkup.inline("tap \(copy.absoluteString) now").runs.allSatisfy { $0.link == nil })
    }

    @MainActor @Test func formatMenuWrapsAndUnwraps() {
        let view = ComposerTextView.InputView()
        view.text = "say hello now"
        view.selectedRange = NSRange(location: 3, length: 7)  // " hello " trims to "hello"
        view.toggle("**")
        #expect(view.text == "say **hello** now")
        #expect(view.selectedRange == NSRange(location: 6, length: 5))
        view.toggle("**")
        #expect(view.text == "say hello now")

        view.text = "one\ntwo"
        view.selectedRange = NSRange(location: 1, length: 5)
        view.toggleQuote()
        #expect(view.text == "> one\n> two")
        view.toggleQuote()
        #expect(view.text == "one\ntwo")

        view.text = "a code b"
        view.selectedRange = NSRange(location: 2, length: 4)
        view.toggleCodeBlock()
        #expect(view.text == "a \n```\ncode\n```\n b")
    }
}
