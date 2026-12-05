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

    @Test func headingsAndTaskBoxes() {
        let inline = MessageMarkup.inline("# Title\n* [ ] todo\n* [x] done")
        #expect(inline.text == "Title\n⬜ todo\n✅ done")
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

    @Test func pipeTablesAlign() {
        let blocks = MessageMarkup.blocks(in: "| a | bb |\n|---|---:|\n| ccc | d |")
        #expect(blocks == [.code(language: nil, text: "a   |  bb\n----+----\nccc |   d", highlights: false)])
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

    @Test func hugeMessagesSkipMarkup() {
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
