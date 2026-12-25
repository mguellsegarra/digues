import Foundation

/// A parsed Markdown document for full-screen reading: headings (1–6, ATX and Setext) split into outline
/// entries, blank-line-separated paragraphs, fenced code blocks, tables, lists, blockquotes, dividers,
/// and optional YAML frontmatter.
struct MarkdownDocument: Equatable, Sendable {
    struct Heading: Identifiable, Equatable, Sendable {
        let id: Int
        let level: Int
        let inline: MessageMarkup.Inline
        var plainTitle: String { inline.text }
    }

    struct FrontmatterEntry: Identifiable, Equatable, Sendable {
        let id: Int
        let key: String
        let value: String
    }

    enum Block: Identifiable, Equatable, Sendable {
        case heading(id: Int, level: Int, inline: MessageMarkup.Inline)
        case paragraph(id: Int, inline: MessageMarkup.Inline)
        case quote(id: Int, inline: MessageMarkup.Inline)
        case code(id: Int, language: String?, text: String, highlights: Bool)
        case table(id: Int, table: MessageMarkup.Table)
        case divider(id: Int)
        case list(id: Int, items: [MessageMarkup.ListItem])

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                .paragraph(let id, _),
                .quote(let id, _),
                .code(let id, _, _, _),
                .table(let id, _),
                .divider(let id),
                .list(let id, _):
                id
            }
        }
    }

    /// Safety cap for loading a `.md` attachment into the viewer; larger files fall back to Quick Look.
    nonisolated static let maxFileBytes: Int64 = 2 * 1024 * 1024

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdtxt"]
    private static let markdownMimes: Set<String> = ["text/markdown", "text/x-markdown"]

    let source: String
    let frontmatter: [FrontmatterEntry]
    let blocks: [Block]
    let headings: [Heading]

    /// True when the file's extension or MIME type identifies it as Markdown.
    nonisolated static func isMarkdownFile(fileName: String?, file: String?, mime: String?) -> Bool {
        if let mime = mime?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces),
            markdownMimes.contains(mime)
        {
            return true
        }
        for candidate in [fileName, file] {
            guard let candidate, !candidate.isEmpty else { continue }
            let ext = (candidate as NSString).pathExtension.lowercased()
            if markdownExtensions.contains(ext) { return true }
        }
        return false
    }

    /// True when a chat message contains enough Markdown structure to benefit from the full-screen reader.
    nonisolated static func isRichMessage(_ text: String) -> Bool {
        guard text.count >= 120 else { return false }
        let normalized = stripBOM(text).replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var fenceChar: Character?
        var fenceCount = 0
        var hasHeading = false
        var listLines = 0
        var hasTableSeparator = false

        for line in lines {
            if let open = fenceChar {
                if isClosingFence(line, char: open, minCount: fenceCount) {
                    fenceChar = nil
                    fenceCount = 0
                }
                continue
            }
            if let fence = parseOpeningFence(line) {
                // Any fenced code block in a >= 120-char message warrants the reader.
                fenceChar = fence.char
                fenceCount = fence.count
                return true
            }
            if parseHeading(line) != nil { hasHeading = true }
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if let first = trimmed.first, "-*+".contains(first), trimmed.dropFirst().first == " " {
                listLines += 1
            }
            if trimmed.contains("|"), trimmed.contains("---") {
                hasTableSeparator = true
            }
        }
        if hasHeading || hasTableSeparator { return true }
        return listLines >= 3 && text.count >= 240
    }

    /// Reads a UTF-8 Markdown file off the main actor; returns nil if missing, too large, or non-UTF8.
    @concurrent static func loadFile(at url: URL) async -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
            values.isRegularFile != false
        else { return nil }
        if let size = values.fileSize, Int64(size) > maxFileBytes { return nil }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            Int64(data.count) <= maxFileBytes,
            let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text
    }

    nonisolated static func parse(_ source: String) -> MarkdownDocument {
        let cleaned = stripBOM(source)
        let normalized = cleaned.replacingOccurrences(of: "\r\n", with: "\n")
        let (frontmatter, body) = extractFrontmatter(normalized)

        var nextId = 0
        func takeId() -> Int {
            defer { nextId += 1 }
            return nextId
        }

        let parsed = parseDocumentBlocks(body, takeId: takeId)
        return MarkdownDocument(
            source: cleaned,
            frontmatter: frontmatter,
            blocks: parsed.blocks,
            headings: parsed.headings)
    }

    /// Plain text representation with Markdown syntax stripped.
    var plainText: String {
        MessageMarkup.plainText(source)
    }

    // MARK: - Private parsing

    private nonisolated static func stripBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    private nonisolated static func extractFrontmatter(_ text: String) -> ([FrontmatterEntry], String) {
        guard text.hasPrefix("---\n") else { return ([], text) }
        let lines = text.components(separatedBy: "\n")
        guard lines.count >= 3 else { return ([], text) }
        var closingIndex: Int?
        for i in 1..<min(lines.count, 80) {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = i
                break
            }
        }
        guard let end = closingIndex, end > 1 else { return ([], text) }

        var entries: [FrontmatterEntry] = []
        for idx in 1..<end {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            // Nested YAML lines or list items belong to the previous key; reject plain prose paragraphs.
            if line.hasPrefix(" ") || line.hasPrefix("\t") || trimmed.hasPrefix("- ") {
                guard !entries.isEmpty else { return ([], text) }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { return ([], text) }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            // YAML keys are concise identifiers without spaces-only or sentence punctuation.
            guard !key.isEmpty, key.count <= 48, !key.contains("  ") else { return ([], text) }
            let rawValue = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let value = stripMatchedQuotes(rawValue)
            if !value.isEmpty {
                entries.append(FrontmatterEntry(id: entries.count, key: key, value: value))
            }
        }
        guard !entries.isEmpty else { return ([], text) }
        let remainder = lines[(end + 1)...].joined(separator: "\n")
        return (entries, remainder)
    }

    private nonisolated static func stripMatchedQuotes(_ text: String) -> String {
        guard text.count >= 2 else { return text }
        if (text.hasPrefix("\"") && text.hasSuffix("\"")) || (text.hasPrefix("'") && text.hasSuffix("'")) {
            return String(text.dropFirst().dropLast())
        }
        return text
    }

    private nonisolated static func parseOpeningFence(_ line: String) -> (char: Character, count: Int, language: String?)? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let count = trimmed.prefix { $0 == first }.count
        guard count >= 3 else { return nil }
        let info = trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces)
        // CommonMark: backtick info strings cannot contain backticks.
        if first == "`", info.contains("`") { return nil }
        let token = info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)
        let language = token?.isEmpty == false ? token : nil
        return (first, count, language)
    }

    private nonisolated static func isClosingFence(_ line: String, char: Character, minCount: Int) -> Bool {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3 else { return false }
        let count = trimmed.prefix { $0 == char }.count
        guard count >= minCount else { return false }
        return trimmed.dropFirst(count).allSatisfy { $0 == " " || $0 == "\t" }
    }

    private nonisolated static func parseDocumentBlocks(
        _ body: String, takeId: () -> Int
    ) -> (blocks: [Block], headings: [Heading]) {
        let lines = body.components(separatedBy: "\n")
        var blocks: [Block] = []
        var headings: [Heading] = []
        var proseLines: [String] = []
        var i = 0

        while i < lines.count {
            if let fence = parseOpeningFence(lines[i]) {
                if !proseLines.isEmpty {
                    parseProseLines(proseLines, into: &blocks, headings: &headings, takeId: takeId)
                    proseLines.removeAll(keepingCapacity: true)
                }
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    if isClosingFence(lines[i], char: fence.char, minCount: fence.count) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(
                    .code(id: takeId(), language: fence.language, text: codeLines.joined(separator: "\n"), highlights: true))
            } else {
                proseLines.append(lines[i])
                i += 1
            }
        }
        if !proseLines.isEmpty {
            parseProseLines(proseLines, into: &blocks, headings: &headings, takeId: takeId)
        }
        return (blocks, headings)
    }

    private nonisolated static func parseProseLines(
        _ lines: [String], into blocks: inout [Block], headings: inout [Heading], takeId: () -> Int
    ) {
        var buffer: [String] = []

        func flushBuffer() {
            let trimmed = trimBlankEdges(buffer)
            buffer.removeAll(keepingCapacity: true)
            guard !trimmed.isEmpty else { return }

            let chunk = trimmed.joined(separator: "\n")
            for sub in MessageMarkup.blocks(in: chunk) {
                switch sub {
                case .paragraph(let inline):
                    for part in splitInlineParagraphs(inline) {
                        blocks.append(.paragraph(id: takeId(), inline: part))
                    }
                case .quote(let inline):
                    blocks.append(.quote(id: takeId(), inline: inline))
                case .code(let language, let text, let highlights):
                    blocks.append(.code(id: takeId(), language: language, text: text, highlights: highlights))
                case .table(let table):
                    blocks.append(.table(id: takeId(), table: table))
                case .divider:
                    blocks.append(.divider(id: takeId()))
                case .list(let items):
                    blocks.append(.list(id: takeId(), items: items))
                }
            }
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            if let (level, title) = parseHeading(line) {
                flushBuffer()
                let id = takeId()
                let inline = MessageMarkup.inline(title, lineSyntax: false)
                blocks.append(.heading(id: id, level: level, inline: inline))
                headings.append(Heading(id: id, level: level, inline: inline))
                i += 1
            } else if i + 1 < lines.count,
                let setextLevel = setextUnderlineLevel(lines[i + 1]),
                let candidate = setextTitleCandidate(line)
            {
                flushBuffer()
                let id = takeId()
                let inline = MessageMarkup.inline(candidate, lineSyntax: false)
                blocks.append(.heading(id: id, level: setextLevel, inline: inline))
                headings.append(Heading(id: id, level: setextLevel, inline: inline))
                i += 2
            } else {
                buffer.append(line)
                i += 1
            }
        }
        flushBuffer()
    }

    private nonisolated static func setextUnderlineLevel(_ line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        if trimmed.allSatisfy({ $0 == "=" }) { return 1 }
        if trimmed.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    private nonisolated static func setextTitleCandidate(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
            !trimmed.hasPrefix(">"),
            !trimmed.hasPrefix("- "),
            !trimmed.hasPrefix("* "),
            !trimmed.hasPrefix("+ "),
            !trimmed.contains("|")
        else { return nil }
        return trimmed
    }

    /// Parses `#` through `######` ATX headings (optional trailing `#`s stripped).
    nonisolated static func parseHeading(_ line: String) -> (level: Int, title: String)? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3 else { return nil }
        var level = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex, trimmed[idx] == "#", level < 7 {
            level += 1
            idx = trimmed.index(after: idx)
        }
        guard (1...6).contains(level), idx < trimmed.endIndex, trimmed[idx] == " " || trimmed[idx] == "\t" else {
            return nil
        }
        var content = trimmed[idx...].trimmingCharacters(in: .whitespaces)
        while content.hasSuffix("#") {
            let without = content.dropLast()
            if without.isEmpty || without.last == " " || without.last == "#" {
                content = String(without)
            } else {
                break
            }
        }
        content = content.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return (level, content)
    }

    private nonisolated static func trimBlankEdges(_ lines: [String]) -> [String] {
        let isBlank: (String) -> Bool = { $0.allSatisfy { $0 == " " || $0 == "\t" } }
        var start = 0
        while start < lines.count, isBlank(lines[start]) { start += 1 }
        var end = lines.count
        while end > start, isBlank(lines[end - 1]) { end -= 1 }
        return Array(lines[start..<end])
    }

    /// Splits a `MessageMarkup.Inline` on blank lines (`\n\n`) while slicing and re-basing its styled runs.
    private nonisolated static func splitInlineParagraphs(_ inline: MessageMarkup.Inline) -> [MessageMarkup.Inline] {
        let ns = inline.text as NSString
        guard ns.contains("\n\n") else { return [inline] }
        let fullLength = ns.length
        var slices: [NSRange] = []
        var start = 0
        var cursor = 0

        while cursor < fullLength {
            if ns.character(at: cursor) == 0x0A {
                var end = cursor + 1
                var newlines = 1
                while end < fullLength {
                    let ch = ns.character(at: end)
                    if ch == 0x0A {
                        newlines += 1
                        end += 1
                    } else if ch == 0x20 || ch == 0x09 {
                        end += 1
                    } else {
                        break
                    }
                }
                if newlines >= 2 {
                    if cursor > start { slices.append(NSRange(location: start, length: cursor - start)) }
                    start = end
                    cursor = end
                    continue
                }
            }
            cursor += 1
        }
        if start < fullLength { slices.append(NSRange(location: start, length: fullLength - start)) }
        guard slices.count > 1 else { return [inline] }

        return slices.compactMap { slice -> MessageMarkup.Inline? in
            let text = ns.substring(with: slice)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let runs = inline.runs.compactMap { run -> MessageMarkup.Run? in
                let overlap = NSIntersectionRange(run.range, slice)
                guard overlap.length > 0 else { return nil }
                return MessageMarkup.Run(
                    range: NSRange(location: overlap.location - slice.location, length: overlap.length),
                    style: run.style,
                    link: run.link,
                    hidesURL: run.hidesURL)
            }
            return MessageMarkup.Inline(text: text, runs: runs)
        }
    }
}
