import Foundation
import Testing

@testable import Digues

@Suite("MarkdownDocument")
struct MarkdownDocumentTests {
    @Test("Detects Markdown files by extension and MIME type")
    func detectsMarkdownFiles() {
        #expect(MarkdownDocument.isMarkdownFile(fileName: "report.md", file: nil, mime: nil))
        #expect(MarkdownDocument.isMarkdownFile(fileName: "README.MARKDOWN", file: nil, mime: nil))
        #expect(MarkdownDocument.isMarkdownFile(fileName: nil, file: "/tmp/notes.mkd", mime: nil))
        #expect(MarkdownDocument.isMarkdownFile(fileName: "output.txt", file: nil, mime: "text/markdown; charset=utf-8"))
        #expect(MarkdownDocument.isMarkdownFile(fileName: "output", file: nil, mime: "text/x-markdown"))

        #expect(!MarkdownDocument.isMarkdownFile(fileName: "photo.jpg", file: "/tmp/photo.jpg", mime: "image/jpeg"))
        #expect(!MarkdownDocument.isMarkdownFile(fileName: "notes.txt", file: "/tmp/notes.txt", mime: "text/plain"))
        #expect(!MarkdownDocument.isMarkdownFile(fileName: nil, file: nil, mime: nil))
    }

    @Test("Identifies rich bot messages and rejects long plain prose")
    func detectsRichMessages() {
        let short = "Hello **world**"
        #expect(!MarkdownDocument.isRichMessage(short))

        let longPlain = String(repeating: "This is just a normal chat message without any markdown structure. ", count: 12)
        #expect(!MarkdownDocument.isRichMessage(longPlain))

        let withCode = """
            Here is the fix you asked for in the deployment script, including the rollback step:

            ```bash
            #!/usr/bin/env bash
            set -euo pipefail
            echo "deploying..."
            ```
            """
        #expect(MarkdownDocument.isRichMessage(withCode))

        let withHeading = """
            # Weekly Summary

            Here is a concise overview of all deployments, incidents, and pending items for this week across the team.
            """
        #expect(MarkdownDocument.isRichMessage(withHeading))
    }

    @Test("Parses ATX 1-6 and Setext headings into outline entries")
    func parsesHeadingsAndOutline() {
        let source = """
            Main Title
            ==========

            Intro paragraph.

            Sub Title
            ---------

            ## Section One ##

            #### Deep Detail

            ###### Level Six
            """
        let doc = MarkdownDocument.parse(source)
        #expect(doc.headings.map(\.level) == [1, 2, 2, 4, 6])
        #expect(doc.headings.map(\.plainTitle) == ["Main Title", "Sub Title", "Section One", "Deep Detail", "Level Six"])
    }

    @Test("Strips UTF-8 BOM and extracts valid YAML frontmatter without eating prose")
    func extractsFrontmatterSafely() {
        let source = "\u{FEFF}---\ntitle: \"Daily Digest\"\nauthor: Bot\n---\n\n# Hello\n\nBody text here."
        let doc = MarkdownDocument.parse(source)
        #expect(doc.frontmatter.count == 2)
        #expect(doc.frontmatter[0].key == "title")
        #expect(doc.frontmatter[0].value == "Daily Digest")
        #expect(doc.frontmatter[1].key == "author")
        #expect(doc.frontmatter[1].value == "Bot")
        #expect(doc.headings.first?.plainTitle == "Hello")

        // A divider followed by prose containing a colon is not YAML frontmatter.
        let notFrontmatter = "---\nThis is a regular sentence, not YAML.\nnote: still prose\n---\n\nAfter."
        let proseDoc = MarkdownDocument.parse(notFrontmatter)
        #expect(proseDoc.frontmatter.isEmpty)
    }

    @Test("Handles nested fences, info strings with spaces, and unclosed fences")
    func parsesComplexFences() {
        let source = """
            ````markdown {linenos}
            ```swift
            let inner = true
            ```
            ````

            ```python --strict
            print("unclosed")
            """
        let doc = MarkdownDocument.parse(source)
        let codes = doc.blocks.compactMap { block -> (String?, String)? in
            if case .code(_, let lang, let text, _) = block { return (lang, text) }
            return nil
        }
        #expect(codes.count == 2)
        #expect(codes[0].0 == "markdown")
        #expect(codes[0].1.contains("let inner = true"))
        #expect(codes[1].0 == "python")
        #expect(codes[1].1 == "print(\"unclosed\")")
    }

    @Test("Splits blank-line paragraphs with emoji and CRLF while preserving inline styles")
    func splitsBlankLineParagraphsWithEmoji() {
        let source = "First 🚀 paragraph with **bold** text.\r\n\r\nSecond 🎉 paragraph with `inlineCode` and *italic*."
        let doc = MarkdownDocument.parse(source)
        let paragraphs = doc.blocks.compactMap { block -> MessageMarkup.Inline? in
            if case .paragraph(_, let inline) = block { return inline }
            return nil
        }
        #expect(paragraphs.count == 2)
        #expect(paragraphs[0].text == "First 🚀 paragraph with bold text.")
        #expect(paragraphs[1].text == "Second 🎉 paragraph with inlineCode and italic.")
        #expect(paragraphs[0].runs.contains { $0.style.contains(.bold) })
        #expect(paragraphs[1].runs.contains { $0.style.contains(.code) })
    }

    @Test("Parses fenced code blocks, tables, lists, quotes, and dividers")
    func parsesRichMarkdownBlocks() {
        let source = """
            > A quoted note

            ```swift
            let x = 42
            ```

            | Name | Score |
            | --- | ---: |
            | Alice | 10 |
            | Bob | 8 |

            ---

            - [x] Done
            - [ ] Todo
            """
        let doc = MarkdownDocument.parse(source)
        #expect(
            doc.blocks.contains {
                if case .quote = $0 { return true }
                return false
            })
        #expect(
            doc.blocks.contains {
                if case .code(_, let lang, let text, _) = $0 { return lang == "swift" && text == "let x = 42" }
                return false
            })
        #expect(
            doc.blocks.contains {
                if case .table(_, let table) = $0 { return table.header.count == 2 && table.rows.count == 2 }
                return false
            })
        #expect(
            doc.blocks.contains {
                if case .divider = $0 { return true }
                return false
            })
        #expect(
            doc.blocks.contains {
                if case .list(_, let items) = $0 { return items.count == 2 }
                return false
            })
    }

    @Test("Loads valid UTF-8 Markdown files and rejects missing files")
    func loadsFilesSafely() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("digues-md-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("sample.md")
        try "# Hello\n\nWorld".write(to: file, atomically: true, encoding: .utf8)
        let loaded = await MarkdownDocument.loadFile(at: file)
        #expect(loaded == "# Hello\n\nWorld")

        let missing = await MarkdownDocument.loadFile(at: dir.appendingPathComponent("missing.md"))
        #expect(missing == nil)
    }
}
