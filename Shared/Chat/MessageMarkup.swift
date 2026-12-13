import SwiftUI

/// Markup in message text. Messages travel as plain text, so formatting is read from the text each time it is shown,
/// with the desktop client's rules: **bold** and __bold__, *italic* and _italic_, ~~strike~~, `code`, ``` / ~~~
/// fenced blocks with an optional language, # headings, `* [ ]` task boxes and pipe tables. On top of those:
/// ||spoiler||, `>` quotes, [text](url) links, backslash escapes, `---` dividers and `-` / `1.` lists.
enum MessageMarkup {
    struct Style: OptionSet, Hashable, Sendable {
        let rawValue: UInt16
        static let bold = Style(rawValue: 1 << 0)
        static let italic = Style(rawValue: 1 << 1)
        static let strike = Style(rawValue: 1 << 2)
        static let code = Style(rawValue: 1 << 3)
        static let spoiler = Style(rawValue: 1 << 4)
        static let heading1 = Style(rawValue: 1 << 5)
        static let heading2 = Style(rawValue: 1 << 6)
        static let heading3 = Style(rawValue: 1 << 7)
        static let headings: Style = [.heading1, .heading2, .heading3]
    }

    /// A stretch of display text with one style. `link` is set for links, written or detected.
    struct Run: Equatable, Sendable {
        let range: NSRange
        let style: Style
        let link: URL?
        /// A written link whose visible text isn't its address, so opening it asks first.
        var hidesURL = false
    }

    /// Text with its markers removed and the styled runs that cover all of it.
    struct Inline: Equatable, Sendable {
        let text: String
        let runs: [Run]
        var hasSpoiler: Bool { runs.contains { $0.style.contains(.spoiler) } }
    }

    enum Block: Equatable, Sendable {
        case paragraph(Inline)
        case quote(Inline)
        /// A fenced block, or a table over the size cap laid out as aligned monospaced text (`highlights` false).
        case code(language: String?, text: String, highlights: Bool)
        case table(Table)
        /// A line of only `---`, `***` or `___`.
        case divider
        /// Consecutive `-`, `*`, `+`, `1.` or `- [ ]` items.
        case list([ListItem])

        /// Every inline text in the block, in reading order.
        var inlines: [Inline] {
            switch self {
            case .paragraph(let inline), .quote(let inline): [inline]
            case .code, .divider: []
            case .table(let table): table.header + table.rows.flatMap { $0 }
            case .list(let items): items.map(\.content)
            }
        }

        fileprivate var isStructure: Bool {
            switch self {
            case .table, .divider, .list: true
            case .paragraph, .quote, .code: false
            }
        }
    }

    struct Table: Equatable, Sendable {
        enum Alignment: Equatable, Sendable { case left, center, right }
        let header: [Inline]
        /// Every row has `header.count` cells.
        let rows: [[Inline]]
        let alignments: [Alignment]

        /// The table as aligned plain text, spoilers hidden, for monospaced fallback drawing.
        var alignedText: String {
            let lines = ([header] + rows).map { $0.map(MessageMarkup.plain) }
            var widths = [Int](repeating: 3, count: header.count)
            for row in lines { for (c, cell) in row.enumerated() { widths[c] = max(widths[c], cell.count) } }
            var out: [String] = []
            for (r, row) in lines.enumerated() {
                out.append(row.enumerated().map { c, cell in Self.pad(cell, widths[c], alignments[c]) }.joined(separator: " | "))
                if r == 0 { out.append(widths.map { String(repeating: "-", count: $0) }.joined(separator: "-+-")) }
            }
            return out.joined(separator: "\n")
        }

        private static func pad(_ cell: String, _ width: Int, _ align: Alignment) -> String {
            let gap = max(0, width - cell.count)
            switch align {
            case .left: return cell + String(repeating: " ", count: gap)
            case .right: return String(repeating: " ", count: gap) + cell
            case .center: return String(repeating: " ", count: gap / 2) + cell + String(repeating: " ", count: gap - gap / 2)
            }
        }
    }

    struct ListItem: Equatable, Sendable {
        enum Marker: Equatable, Sendable {
            case bullet
            /// The number as written, so `3.` after a paragraph stays 3.
            case ordered(Int)
            case task(checked: Bool)

            /// The marker as plain text, for previews, copies and plain drawing.
            var prefix: String {
                switch self {
                case .bullet: "• "
                case .ordered(let number): "\(number). "
                case .task(let checked): checked ? "✅ " : "⬜ "
                }
            }
        }
        /// 0 for a top-level item, up to 3.
        let level: Int
        let marker: Marker
        let content: Inline
    }

    struct Formatted: Equatable, Sendable {
        let blocks: [Block]
        var hasSpoiler: Bool { blocks.contains { $0.inlines.contains(where: \.hasSpoiler) } }
        /// Links in reading order (written and detected), for the link preview.
        var links: [URL] { blocks.flatMap { $0.inlines.flatMap { $0.runs.compactMap(\.link) } } }
    }

    // MARK: Entry points

    private final class Box { let value: Formatted; init(_ value: Formatted) { self.value = value } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 600
        return cache
    }()

    /// The message split into blocks with inline styles; cached, since every layout pass asks again.
    static func format(_ text: String) -> Formatted {
        if let hit = cache.object(forKey: text as NSString) { return hit.value }
        let formatted = Formatted(blocks: blocks(in: text))
        cache.setObject(Box(formatted), forKey: text as NSString)
        return formatted
    }

    /// What follows `/me ` in an action message ("/me waves" → "waves"); nil for any other text.
    static func meAction(_ text: String) -> String? {
        guard text.hasPrefix("/me ") else { return nil }
        let action = text.dropFirst(4).trimmingCharacters(in: .whitespacesAndNewlines)
        return action.isEmpty ? nil : action
    }

    /// One-line preview of an action message, "name waves"; nil when the text isn't one.
    static func actionPreview(_ text: String, by name: String) -> String? {
        meAction(text).map { "\(name) \(preview($0))" }
    }

    /// Plain text for one-line previews (chat list, replies, notifications): markers removed, spoilers hidden.
    static func preview(_ text: String) -> String {
        guard mightContainMarkup(text) else { return text }
        return format(text).blocks.compactMap { block -> String? in
            switch block {
            case .paragraph(let inline), .quote(let inline): plain(inline)
            case .code(_, let code, _): code
            case .table(let table):
                ([table.header] + table.rows).map { $0.map(plain).joined(separator: " | ") }.joined(separator: "\n")
            case .divider: nil
            case .list(let items): plain(listText(items, indented: false))
            }
        }.joined(separator: "\n")
    }

    /// `preview` for the core's chat summary, which joins the message's lines with spaces: later `>` quote markers,
    /// `---` dividers and table pipes land mid-line, so they go too. `| a | b | |---|---| | 1 | 2 |` reads "a | b | 1 | 2".
    /// shortcut: also drops a literal " > " or "---" between words, accepted to keep quotes and dividers clean.
    static func summaryPreview(_ text: String) -> String {
        var line = text.replacing(#/(?:^|\s)(?:-{3,}|\*{3,}|_{3,})(?=\s|$)/#, with: " ")
        let rowless = line.replacing(#/\|(?:\s*:?-+:?\s*\|)+/#, with: " ")
        // Only a table loses its pipes; a lone "a|b" stays.
        if rowless != line { line = rowless.replacing(#/(?:\s*\|)+\s*/#, with: " | ") }
        line = preview(line).replacingOccurrences(of: " > ", with: " ")
        return line.replacing(#/\s+/#, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " |"))
    }

    /// Plain text for copying: markers removed, spoilers kept.
    static func plainText(_ text: String) -> String {
        guard mightContainMarkup(text) else { return text }
        return format(text).blocks.map { block -> String in
            switch block {
            case .paragraph(let inline), .quote(let inline): inline.text
            case .code(_, let code, _): code
            case .table(let table):
                ([table.header] + table.rows).map { $0.map(\.text).joined(separator: "\t") }.joined(separator: "\n")
            case .divider: ""
            case .list(let items): listText(items, indented: true).text
            }
        }.joined(separator: "\n")
    }

    /// The items as one text with their markers as prefixes, two spaces per level when `indented`.
    static func listText(_ items: [ListItem], indented: Bool) -> Inline {
        var text = "", runs: [Run] = [], length = 0
        for (index, item) in items.enumerated() {
            let lead =
                (index > 0 ? "\n" : "") + (indented ? String(repeating: "  ", count: item.level) : "") + item.marker.prefix
            runs.append(Run(range: NSRange(location: length, length: lead.utf16.count), style: [], link: nil))
            text += lead
            length += lead.utf16.count
            for run in item.content.runs {
                runs.append(
                    Run(
                        range: NSRange(location: length + run.range.location, length: run.range.length), style: run.style,
                        link: run.link, hidesURL: run.hidesURL))
            }
            text += item.content.text
            length += item.content.text.utf16.count
        }
        return Inline(text: text, runs: runs)
    }

    fileprivate static func plain(_ inline: Inline) -> String {
        guard inline.hasSpoiler else { return inline.text }
        let text = NSMutableString(string: inline.text)
        for run in inline.runs.reversed() where run.style.contains(.spoiler) {
            // Braille blocks hide the words but keep roughly their length.
            text.replaceCharacters(in: run.range, with: String(repeating: "⠿", count: min(run.range.length, 12)))
        }
        return text as String
    }

    /// Lines longer than this keep only their detected links: markup scans are quadratic in the worst case.
    static let maxLineLength = 8_000

    private static let markupCharacters = CharacterSet(charactersIn: "*_~`|[#>\\-+")
    private static func mightContainMarkup(_ text: String) -> Bool {
        text.rangeOfCharacter(from: markupCharacters) != nil || text.contains(/(?m)^[ \t]*\d{1,9}[.)][ \t]/)
    }

    // MARK: Blocks

    /// Group 4 marks a fence left open, which runs to the end: the core shortens long messages and cuts the close.
    private static let fence = try! NSRegularExpression(
        pattern: "(```|~~~)(?:([A-Za-z0-9_+#.-]+)?[ \\t]*\\n)?([\\s\\S]*?)(?:\\1|(\\z))")

    static func blocks(in text: String) -> [Block] {
        let source = text.replacingOccurrences(of: "\r\n", with: "\n") as NSString
        var blocks: [Block] = []
        var cursor = 0
        for match in fence.matches(in: source as String, range: NSRange(location: 0, length: source.length)) {
            // An open fence counts only on a line of its own, so a stray ``` in a sentence stays text.
            if match.range(at: 4).location != NSNotFound {
                let start = match.range.location, code = match.range(at: 3).location
                guard start == 0 || source.character(at: start - 1) == 0x0A, source.character(at: code - 1) == 0x0A
                else { continue }
            }
            var before = source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            if before.hasSuffix("\n") { before.removeLast() }
            textBlocks(before, into: &blocks)
            let language = match.range(at: 2).location == NSNotFound ? nil : source.substring(with: match.range(at: 2))
            var code = source.substring(with: match.range(at: 3))
            if code.hasSuffix("\n") { code.removeLast() }
            blocks.append(.code(language: language, text: code, highlights: true))
            cursor = NSMaxRange(match.range)
            if cursor < source.length, source.character(at: cursor) == 0x0A { cursor += 1 }
        }
        textBlocks(source.substring(from: cursor), into: &blocks)
        return blocks
    }

    /// Splits fence-free text into paragraphs, `>` quotes, pipe tables, dividers and lists.
    private static func textBlocks(_ text: String, into blocks: inout [Block]) {
        guard !text.isEmpty else { return }
        let lines = text.components(separatedBy: "\n")
        var paragraph: [String] = []
        var quote: [String] = []
        // Blank lines between a paragraph and a table, divider or list would only add a gap.
        func flushParagraph(beforeStructure: Bool = false) {
            if blocks.last?.isStructure == true { paragraph = Array(paragraph.drop(while: isBlank)) }
            if beforeStructure { while paragraph.last.map(isBlank) == true { paragraph.removeLast() } }
            if !paragraph.isEmpty { blocks.append(.paragraph(inline(paragraph.joined(separator: "\n")))) }
            paragraph = []
        }
        func flushQuote() {
            if !quote.isEmpty { blocks.append(.quote(inline(quote.joined(separator: "\n")))) }
            quote = []
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if let content = quoteContent(line) {
                flushParagraph()
                quote.append(content)
                i += 1
                continue
            }
            // Tables first, so a `---|---` separator isn't a divider; a divider before lists, so `- - -` isn't an item.
            let interrupting = paragraph.last.map { !isBlank($0) } ?? false
            let structure =
                TableParser.parse(lines, at: i)
                ?? (isDivider(line) ? (.divider, i + 1) : list(lines, at: i, interrupting: interrupting))
            if let (block, end) = structure {
                flushParagraph(beforeStructure: true)
                flushQuote()
                blocks.append(block)
                i = end
            } else {
                flushQuote()
                paragraph.append(line)
                i += 1
            }
        }
        flushParagraph()
        flushQuote()
    }

    private static func quoteContent(_ line: String) -> String? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, trimmed.first == ">" else { return nil }
        let rest = trimmed.dropFirst()
        return String(rest.first == " " ? rest.dropFirst() : rest)
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy { $0 == " " || $0 == "\t" } }

    private static func indent(_ line: String) -> Int {
        var width = 0
        for c in line {
            if c == " " { width += 1 } else if c == "\t" { width += 4 } else { break }
        }
        return width
    }

    /// Three or more of the same `-`, `*` or `_`, spaces allowed between them.
    private static func isDivider(_ line: String) -> Bool {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, let mark = trimmed.first, "-*_".contains(mark) else { return false }
        var count = 0
        for c in trimmed {
            if c == mark { count += 1 } else if c != " " && c != "\t" { return false }
        }
        return count >= 3
    }

    /// A `-`, `*` or `+` bullet or a `1.` / `1)` number followed by a space, and the item's text after it.
    private static func listItem(_ line: String) -> (indent: Int, marker: ListItem.Marker, content: Substring)? {
        let rest = line.drop { $0 == " " || $0 == "\t" }
        var marker: ListItem.Marker
        var content: Substring
        if let first = rest.first, "-*+".contains(first) {
            marker = .bullet
            content = rest.dropFirst()
        } else {
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard (1...9).contains(digits.count), let number = Int(digits),
                let dot = rest.dropFirst(digits.count).first, dot == "." || dot == ")"
            else { return nil }
            marker = .ordered(number)
            content = rest.dropFirst(digits.count + 1)
        }
        guard let space = content.first, space == " " || space == "\t" else { return nil }
        content = content.drop { $0 == " " || $0 == "\t" }
        let box = Array(content.prefix(4))
        if marker == .bullet, box.count >= 3, box[0] == "[", box[2] == "]", " xX".contains(box[1]),
            box.count == 3 || box[3] == " "
        {
            marker = .task(checked: box[1] != " ")
            content = content.dropFirst(3).drop { $0 == " " }
        } else if content.isEmpty {
            return nil
        }
        return (indent(line), marker, content)
    }

    /// Consecutive items from `start`, with indented continuation lines and blank lines between items. Inside a
    /// paragraph only bullets and a list starting at 1 begin a list, so a sentence starting with a year stays text.
    private static func list(_ lines: [String], at start: Int, interrupting: Bool) -> (Block, Int)? {
        guard let first = listItem(lines[start]) else { return nil }
        if interrupting, case .ordered(let number) = first.marker, number != 1 { return nil }
        var items: [(level: Int, marker: ListItem.Marker, lines: [Substring])] = []
        var indents: [Int] = []
        var i = start
        while i < lines.count {
            let line = lines[i]
            if isDivider(line) { break }
            if let item = listItem(line) {
                while let last = indents.last, last >= item.indent { indents.removeLast() }
                // Another kind of marker at the top level starts its own list, with its own marker column.
                if indents.isEmpty, !items.isEmpty, !sameKind(item.marker, first.marker) { break }
                items.append((min(indents.count, 3), item.marker, [item.content]))
                indents.append(item.indent)
                i += 1
            } else if isBlank(line) {
                var next = i + 1
                while next < lines.count, isBlank(lines[next]) { next += 1 }
                guard next < lines.count, !isDivider(lines[next]),
                    listItem(lines[next]) != nil || indent(lines[next]) > (indents.last ?? 0)
                else { break }
                i = next
            } else if indent(line) > (indents.last ?? 0) {
                items[items.count - 1].lines.append(line.drop { $0 == " " || $0 == "\t" })
                i += 1
            } else {
                break
            }
        }
        let parsed = items.map {
            ListItem(level: $0.level, marker: $0.marker, content: inline($0.lines.joined(separator: "\n"), lineSyntax: false))
        }
        return (.list(parsed), i)
    }

    private static func sameKind(_ a: ListItem.Marker, _ b: ListItem.Marker) -> Bool {
        switch (a, b) {
        case (.bullet, .bullet), (.ordered, .ordered), (.task, .task): true
        default: false
        }
    }

    // MARK: Inline

    /// `lineSyntax` false leaves `#` headings as text, for table cells and list items.
    static func inline(_ text: String, lineSyntax: Bool = true) -> Inline {
        var parser = InlineParser(text)
        parser.parseLines(lineSyntax: lineSyntax)
        return parser.build()
    }

    /// Marker and styled ranges in the source, for the composer, which keeps the markers visible.
    static func sourceStyles(_ text: String) -> (markers: [NSRange], styles: [(NSRange, Style)]) {
        var parser = InlineParser(text)
        parser.parseLines()
        return (parser.edits.filter { $0.replacement.isEmpty }.map(\.range), parser.styled)
    }

    private struct Edit { let range: NSRange; let replacement: String }

    private struct InlineParser {
        let source: NSString
        let units: [unichar]
        var edits: [Edit] = []
        var styled: [(NSRange, Style)] = []
        var links: [(NSRange, URL)] = []
        /// No `]` in `from..<at`, and `at` is a `]` or `hi`: a line full of `[` stays linear.
        private var bracket = (from: 0, at: -1, hi: -1)
        /// The same for the first `)` or space after a `](`, which ends the address.
        private var urlStop = (from: 0, at: -1, hi: -1)

        init(_ text: String) {
            source = text as NSString
            units = Array(text.utf16)
        }

        mutating func parseLines(lineSyntax: Bool = true) {
            var start = 0
            while start <= units.count {
                var end = start
                while end < units.count, units[end] != 0x0A { end += 1 }
                if end - start <= MessageMarkup.maxLineLength {
                    if lineSyntax { parseLine(start, end) } else { parse(start, end) }
                }
                start = end + 1
            }
        }

        /// Headings are line syntax; the rest of the line is inline markup.
        private mutating func parseLine(_ start: Int, _ end: Int) {
            var i = start
            while i < end, units[i] == 0x20 || units[i] == 0x09 { i += 1 }
            var level = 0
            while i + level < end, units[i + level] == 0x23 { level += 1 }  // #
            if i == start, (1...3).contains(level), i + level < end, units[i + level] == 0x20 {
                var content = i + level
                while content < end, units[content] == 0x20 { content += 1 }
                edits.append(Edit(range: NSRange(location: start, length: content - start), replacement: ""))
                let heading: Style = level == 1 ? .heading1 : level == 2 ? .heading2 : .heading3
                styled.append((NSRange(location: content, length: end - content), heading))
                parse(content, end)
                return
            }
            parse(start, end)
        }

        private static let doubles: [(unichar, Style)] = [(0x2A, .bold), (0x5F, .bold), (0x7E, .strike), (0x7C, .spoiler)]

        mutating func parse(_ lo: Int, _ hi: Int) {
            var i = lo
            scan: while i < hi {
                let c = units[i]
                if c == 0x5C, i + 1 < hi, Self.isEscapable(units[i + 1]) {  // \
                    edits.append(Edit(range: NSRange(location: i, length: 1), replacement: ""))
                    i += 2
                    continue
                }
                if c == 0x60, let close = closing(0x60, count: 1, from: i + 1, hi, allowEdgeSpace: true) {  // `
                    marker(i, 1); marker(close, 1)
                    styled.append((NSRange(location: i + 1, length: close - i - 1), .code))
                    i = close + 1
                    continue
                }
                if c == 0x5B, let link = linkAt(i, hi) {  // [
                    marker(i, 1)
                    marker(link.textEnd, link.end - link.textEnd)
                    links.append((NSRange(location: i + 1, length: link.textEnd - i - 1), link.url))
                    parse(i + 1, link.textEnd)
                    i = link.end
                    continue
                }
                for (delimiter, style) in Self.doubles where c == delimiter && i + 1 < hi && units[i + 1] == delimiter {
                    if delimiter == 0x5F, i > 0, Self.isWord(units[i - 1]) { break }
                    if let close = closing(delimiter, count: 2, from: i + 2, hi),
                        delimiter != 0x5F || close + 2 >= units.count || !Self.isWord(units[close + 2])
                    {
                        marker(i, 2); marker(close, 2)
                        styled.append((NSRange(location: i + 2, length: close - i - 2), style))
                        parse(i + 2, close)
                        i = close + 2
                        continue scan
                    }
                    i += 2
                    continue scan
                }
                if c == 0x2A || (c == 0x5F && (i == 0 || !Self.isWord(units[i - 1]))),  // * or _
                    let close = closing(c, count: 1, from: i + 1, hi),
                    c == 0x2A || close + 1 >= units.count || !Self.isWord(units[close + 1])
                {
                    marker(i, 1); marker(close, 1)
                    styled.append((NSRange(location: i + 1, length: close - i - 1), .italic))
                    parse(i + 1, close)
                    i = close + 1
                    continue
                }
                i += 1
            }
        }

        private mutating func marker(_ location: Int, _ length: Int) {
            edits.append(Edit(range: NSRange(location: location, length: length), replacement: ""))
        }

        /// The first unescaped closing delimiter on this line, with non-empty content that doesn't start or end with
        /// a space. A single `*` or `_` never closes on a doubled one.
        private func closing(
            _ delimiter: unichar, count: Int, from start: Int, _ hi: Int,
            allowEdgeSpace: Bool = false
        ) -> Int? {
            var j = start
            while j + count <= hi {
                if units[j] == 0x5C, delimiter != 0x60 { j += 2; continue }
                if (0..<count).allSatisfy({ units[j + $0] == delimiter }) {
                    if count == 1, delimiter != 0x60, j + 1 < hi, units[j + 1] == delimiter { j += 2; continue }
                    guard j > start else { return nil }
                    if !allowEdgeSpace, Self.isSpace(units[start]) || Self.isSpace(units[j - 1]) { return nil }
                    return j
                }
                j += 1
            }
            return nil
        }

        /// `[text](url)` on one line, with a scheme that may leave the app.
        private mutating func linkAt(_ open: Int, _ hi: Int) -> (textEnd: Int, end: Int, url: URL)? {
            if bracket.hi != hi || bracket.from > open + 1 || bracket.at <= open {
                var j = open + 1
                while j < hi, units[j] != 0x5D { j += 1 }
                bracket = (open + 1, j, hi)
            }
            let textEnd = bracket.at
            guard textEnd < hi, textEnd > open + 1, textEnd + 1 < hi, units[textEnd + 1] == 0x28 else { return nil }
            if urlStop.hi != hi || urlStop.from > textEnd + 2 || urlStop.at < textEnd + 2 {
                var j = textEnd + 2
                while j < hi, units[j] != 0x29, !Self.isSpace(units[j]) { j += 1 }
                urlStop = (textEnd + 2, j, hi)
            }
            let urlEnd = urlStop.at
            guard urlEnd < hi, units[urlEnd] == 0x29, urlEnd > textEnd + 2 else { return nil }
            let raw = source.substring(with: NSRange(location: textEnd + 2, length: urlEnd - textEnd - 2))
            guard let url = URL(string: raw), MessageLinks.isAllowedExternal(url) else { return nil }
            return (textEnd, urlEnd + 1, url)
        }

        private static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A }
        private static func isEscapable(_ c: unichar) -> Bool { "\\`*_{}[]()#+-.!>|~".utf16.contains(c) }
        private static func isWord(_ c: unichar) -> Bool {
            guard let scalar = Unicode.Scalar(c) else { return false }
            return c == 0x5F || CharacterSet.alphanumerics.contains(scalar)
        }

        /// Applies the edits and maps every styled source range onto the display text.
        func build() -> Inline {
            let sorted = edits.sorted { $0.range.location < $1.range.location }
            let display = NSMutableString()
            var map = [Int](repeating: 0, count: units.count + 1)
            var cursor = 0
            for edit in sorted where edit.range.location >= cursor {
                for k in cursor..<edit.range.location { map[k] = display.length + k - cursor }
                display.append(source.substring(with: NSRange(location: cursor, length: edit.range.location - cursor)))
                for k in edit.range.location..<NSMaxRange(edit.range) { map[k] = display.length }
                display.append(edit.replacement)
                cursor = NSMaxRange(edit.range)
            }
            for k in cursor...units.count { map[k] = display.length + k - cursor }
            display.append(source.substring(from: cursor))

            var styles = [Style](repeating: [], count: display.length)
            var urls = [URL?](repeating: nil, count: display.length)
            for (range, style) in styled {
                for k in map[range.location]..<map[NSMaxRange(range)] { styles[k].formUnion(style) }
            }
            var hides = [Bool](repeating: false, count: display.length)
            for (range, url) in links {
                let shown = NSRange(location: map[range.location], length: map[NSMaxRange(range)] - map[range.location])
                let hidden = display.substring(with: shown) != url.absoluteString
                for k in shown.location..<NSMaxRange(shown) { urls[k] = url; hides[k] = hidden }
            }
            let text = display as String
            // A message must not reach the internal copy and confirm actions.
            for match in MessageLinks.matches(in: text) where MessageTextAction(match.url) == nil {
                let range = match.range
                guard !(range.location..<NSMaxRange(range)).contains(where: { styles[$0].contains(.code) || urls[$0] != nil })
                else { continue }
                for k in range.location..<NSMaxRange(range) { urls[k] = match.url }
            }

            guard !styles.isEmpty else { return Inline(text: text, runs: []) }
            var runs: [Run] = []
            var start = 0
            for k in 1...styles.count
            where k == styles.count || styles[k] != styles[start] || urls[k] != urls[start] || hides[k] != hides[start] {
                if k > start {
                    runs.append(
                        Run(
                            range: NSRange(location: start, length: k - start), style: styles[start], link: urls[start],
                            hidesURL: hides[start]))
                }
                start = k
            }
            return Inline(text: text, runs: runs)
        }
    }

    // MARK: Tables

    private enum TableParser {
        static let maxColumns = 16
        static let maxCells = 500

        /// A header row, a `---` separator row and the body rows that follow. Short rows get empty cells and extra
        /// cells are dropped; a table over the cap stays aligned monospaced text.
        static func parse(_ lines: [String], at start: Int) -> (Block, Int)? {
            guard start + 1 < lines.count, let header = cells(lines[start]), let separator = cells(lines[start + 1]),
                header.cells.count == separator.cells.count, separator.cells.allSatisfy(isSeparator),
                header.cells.count >= 2 || (header.piped && separator.piped)
            else { return nil }
            let width = header.cells.count
            let alignments = separator.cells.map { cell -> Table.Alignment in
                cell.hasPrefix(":") && cell.hasSuffix(":") ? .center : cell.hasSuffix(":") ? .right : .left
            }
            var rows: [[String]] = []
            var end = start + 2
            while end < lines.count, !isBlank(lines[end]), let row = cells(lines[end]) {
                rows.append(Array((row.cells + Array(repeating: "", count: max(0, width - row.cells.count))).prefix(width)))
                end += 1
            }
            func cell(_ text: String) -> Inline { inline(text, lineSyntax: false) }
            let table = Table(header: header.cells.map(cell), rows: rows.map { $0.map(cell) }, alignments: alignments)
            guard width <= maxColumns, (rows.count + 1) * width <= maxCells else {
                return (.code(language: nil, text: table.alignedText, highlights: false), end)
            }
            return (.table(table), end)
        }

        /// The trimmed cells of a row, split on pipes outside `\|`, inline code and `||spoilers||`. `piped` is
        /// true when the row starts and ends with a pipe, which a one-column header and separator need.
        private static func cells(_ line: String) -> (cells: [String], piped: Bool)? {
            var chars = Array(line.trimmingCharacters(in: .whitespaces))
            guard chars.contains("|") else { return nil }
            let leading = chars.first == "|"
            if leading { chars.removeFirst() }
            var cells: [String] = []
            var current: [Character] = []
            var trailing = false
            var i = 0
            while i < chars.count {
                let c = chars[i]
                trailing = false
                if c == "\\", i + 1 < chars.count {
                    current += chars[i...i + 1]
                    i += 2
                } else if c == "`" {
                    var run = 1
                    while i + run < chars.count, chars[i + run] == "`" { run += 1 }
                    let next = closingTicks(chars, from: i + run, count: run).map { $0 + run } ?? i + run
                    current += chars[i..<next]
                    i = next
                } else if c == "|", i + 2 < chars.count, chars[i + 1] == "|",
                    let close = (i + 2..<chars.count - 1).first(where: { chars[$0] == "|" && chars[$0 + 1] == "|" })
                {
                    current += chars[i...close + 1]
                    i = close + 2
                } else if c == "|" {
                    cells.append(String(current))
                    current = []
                    trailing = i == chars.count - 1
                    i += 1
                } else {
                    current.append(c)
                    i += 1
                }
            }
            if !trailing { cells.append(String(current)) }
            let piped = leading && trailing
            return (cells.map { $0.trimmingCharacters(in: .whitespaces) }, piped)
        }

        /// The start of the next run of exactly `count` backticks.
        private static func closingTicks(_ chars: [Character], from start: Int, count: Int) -> Int? {
            var j = start
            while j < chars.count {
                guard chars[j] == "`" else {
                    j += 1
                    continue
                }
                var run = 1
                while j + run < chars.count, chars[j + run] == "`" { run += 1 }
                if run == count { return j }
                j += run
            }
            return nil
        }

        private static func isSeparator(_ cell: String) -> Bool {
            var s = Substring(cell)
            if s.hasPrefix(":") { s = s.dropFirst() }
            if s.hasSuffix(":") { s = s.dropLast() }
            return !s.isEmpty && s.allSatisfy { $0 == "-" }
        }
    }
}

// MARK: - Syntax highlighting

/// A language-agnostic tokenizer for code blocks: comments, strings, numbers and one keyword set shared by the
/// C family, Python, Java, TypeScript, Swift, Rust, Go and Vala, so untagged blocks still read well.
enum CodeHighlighter {
    enum Token: Sendable { case keyword, type, function, string, number, comment, constant, inserted, deleted }

    struct Palette {
        let colors: [Token: Color]
        static let light = Palette(colors: [
            .keyword: Color(hex: 0xCF222E), .type: Color(hex: 0x953800), .function: Color(hex: 0x8250DF),
            .string: Color(hex: 0x0A3069), .number: Color(hex: 0x0550AE), .comment: Color(hex: 0x6E7781),
            .constant: Color(hex: 0x0550AE), .inserted: Color(hex: 0x1A7F37), .deleted: Color(hex: 0xCF222E),
        ])
        static let dark = Palette(colors: [
            .keyword: Color(hex: 0xFF7B72), .type: Color(hex: 0xFFA657), .function: Color(hex: 0xD2A8FF),
            .string: Color(hex: 0xA5D6FF), .number: Color(hex: 0x79C0FF), .comment: Color(hex: 0x8B949E),
            .constant: Color(hex: 0x79C0FF), .inserted: Color(hex: 0x7EE787), .deleted: Color(hex: 0xFFA198),
        ])
    }

    private static let keywords: Set<String> = [
        "if", "else", "elif", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "goto",
        "new", "delete", "try", "catch", "finally", "throw", "throws", "class", "struct", "enum", "union", "interface",
        "protocol", "extension", "impl", "trait", "func", "function", "def", "fn", "var", "let", "const", "static",
        "public", "private", "protected", "internal", "open", "import", "export", "from", "package", "namespace", "using",
        "typedef", "sizeof", "typeof", "instanceof", "in", "of", "is", "as", "not", "and", "or", "async", "await", "yield",
        "lambda", "pass", "raise", "with", "except", "match", "guard", "defer", "init", "deinit", "override", "virtual",
        "abstract", "final", "extends", "implements", "module", "require", "global", "nonlocal", "assert", "del",
        "inline", "extern", "volatile", "register", "constexpr", "auto", "operator", "template", "ref", "out", "weak",
        "owned", "unowned", "construct", "mut", "pub", "unsafe", "where", "go", "chan",
    ]
    private static let types: Set<String> = [
        "void", "bool", "boolean", "char", "short", "int", "long", "float", "double", "byte", "unsigned", "signed",
        "string", "str", "object", "size_t", "ssize_t", "wchar_t", "uint", "int8", "int16", "int32", "int64", "uint8",
        "uint16", "uint32", "uint64", "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t", "uint32_t",
        "uint64_t", "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64", "usize", "isize", "number",
        "bigint", "any", "never", "unknown",
    ]
    private static let constants: Set<String> = [
        "true", "false", "True", "False", "null", "nullptr", "nil", "None", "NULL", "undefined", "NaN", "self", "this",
        "super", "Self",
    ]

    /// Token ranges (UTF-16) in `code`.
    static func tokens(in code: String, language: String? = nil) -> [(NSRange, Token)] {
        if ["diff", "patch"].contains(language?.lowercased()) || code.hasPrefix("diff --git ") { return diffTokens(in: code) }
        let u = Array(code.utf16)
        let n = u.count
        var result: [(NSRange, Token)] = []
        func lineEnd(_ from: Int) -> Int { var j = from; while j < n, u[j] != 0x0A { j += 1 }; return j }
        func isDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }
        func isIdentStart(_ c: unichar) -> Bool { (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || c == 0x5F }
        func isIdent(_ c: unichar) -> Bool { isIdentStart(c) || isDigit(c) }
        var i = 0
        while i < n {
            let c = u[i]
            var end = -1
            var token: Token?
            if c == 0x2F, i + 1 < n, u[i + 1] == 0x2F {  // //
                end = lineEnd(i); token = .comment
            } else if c == 0x2F, i + 1 < n, u[i + 1] == 0x2A {  // /*
                var j = i + 2
                while j + 1 < n, !(u[j] == 0x2A && u[j + 1] == 0x2F) { j += 1 }
                end = j + 1 < n ? j + 2 : n; token = .comment
            } else if c == 0x23 {  // #
                end = lineEnd(i); token = .comment
            } else if c == 0x22 || c == 0x27 || c == 0x60 {  // " ' `
                end = scanString(u, i); token = .string
            } else if isDigit(c), i == 0 || !isIdent(u[i - 1]) {
                var j = i
                while j < n {
                    let d = u[j]
                    if isIdent(d) || d == 0x2E { j += 1; continue }
                    if d == 0x2B || d == 0x2D, j > i, [0x65, 0x45, 0x70, 0x50].contains(u[j - 1]) { j += 1; continue }
                    break
                }
                end = j; token = .number
            } else if isIdentStart(c) {
                var j = i + 1
                while j < n, isIdent(u[j]) { j += 1 }
                let word = String(utf16CodeUnits: Array(u[i..<j]), count: j - i)
                token = classify(word, u, j)
                if token != nil { end = j } else { i = j; continue }
            }
            if let token, end > i {
                result.append((NSRange(location: i, length: end - i), token))
                i = end
            } else {
                i += 1
            }
        }
        return result
    }

    /// Whole lines: file headers, hunk headers, added and removed lines.
    private static func diffTokens(in code: String) -> [(NSRange, Token)] {
        var result: [(NSRange, Token)] = []
        (code as NSString).enumerateSubstrings(in: NSRange(location: 0, length: (code as NSString).length), options: .byLines) {
            line, range, _, _ in
            guard let line else { return }
            let token: Token? =
                ["diff ", "index ", "+++", "---"].contains(where: line.hasPrefix)
                ? .comment
                : line.hasPrefix("@@")
                    ? .function
                    : line.hasPrefix("+")
                        ? .inserted
                        : line.hasPrefix("-") ? .deleted : nil
            if let token, range.length > 0 { result.append((range, token)) }
        }
        return result
    }

    private static func classify(_ word: String, _ u: [unichar], _ end: Int) -> Token? {
        if keywords.contains(word) { return .keyword }
        if types.contains(word) { return .type }
        if constants.contains(word) { return .constant }
        if let first = word.unicodeScalars.first, ("A"..."Z").contains(first) {
            // CamelCase reads as a type name, ALL_CAPS as a constant.
            if word.unicodeScalars.dropFirst().contains(where: { ("a"..."z").contains($0) }) { return .type }
            return word.count > 1 ? .constant : nil
        }
        var j = end
        while j < u.count, u[j] == 0x20 || u[j] == 0x09 { j += 1 }
        return j < u.count && u[j] == 0x28 ? .function : nil
    }

    private static func scanString(_ u: [unichar], _ start: Int) -> Int {
        let quote = u[start], n = u.count
        if quote != 0x60, start + 2 < n, u[start + 1] == quote, u[start + 2] == quote {
            var j = start + 3
            while j + 2 < n, !(u[j] == quote && u[j + 1] == quote && u[j + 2] == quote) { j += 1 }
            return j + 2 < n ? j + 3 : n
        }
        var i = start + 1
        while i < n {
            if u[i] == 0x5C { i += 2; continue }
            if u[i] == quote { return i + 1 }
            // An unterminated quote (an apostrophe in prose) must not swallow the rest of the block.
            if u[i] == 0x0A, quote != 0x60 { return i }
            i += 1
        }
        return n
    }
}

/// Sticker detection and chat-list/notification summary formatting, shared with the notification service extension.
enum StickerSummary {
    nonisolated static let lottieExtension = "tgs"
    nonisolated static let lottieMaxFileBytes = 128 << 10
    nonisolated static let separator = "__"

    /// Emoji embedded in a `<pack>__<emoji>__<name>` sticker file name, or nil when absent or non-emoji.
    nonisolated static func emoji(in fileName: String) -> String? {
        let parts = fileName.split(separator: separator, maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, !parts[2].isEmpty else { return nil }
        let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.allSatisfy({ $0.isWhitespace || DiguesAvatarPalette.isEmojiCharacter($0) }) else {
            return nil
        }
        return value
    }

    nonisolated static func label(emoji: String?, bundle: Bundle = .main) -> String {
        if let emoji = emoji?.trimmingCharacters(in: .whitespacesAndNewlines), !emoji.isEmpty {
            return String(localized: "Sticker \(emoji)", bundle: bundle)
        }
        return String(localized: "Sticker", bundle: bundle)
    }

    nonisolated static func isLottieFile(fileName: String?, file: String?, mime: String?) -> Bool {
        mime == "application/x-tgsticker"
            || [fileName ?? "", file ?? ""].contains { $0.lowercased().hasSuffix(".\(lottieExtension)") }
    }

    nonisolated static func isLottieStickerFile(
        viewType: String, text: String, file: String?, fileName: String?, fileMime: String?, fileBytes: Int64?,
        isRefused: Bool = false
    ) -> Bool {
        viewType == "File" && text.isEmpty && file != nil
            && isLottieFile(fileName: fileName, file: file, mime: fileMime)
            && (1...lottieMaxFileBytes).contains(Int(fileBytes ?? 0)) && !isRefused
    }

    /// Formatted sticker summary ("Sticker ❤️" or "Sticker"), or nil when the message is not a sticker.
    nonisolated static func summary(
        viewType: String, text: String, file: String?, fileName: String?, fileMime: String?, fileBytes: Int64?,
        isRefused: Bool = false, bundle: Bundle = .main
    ) -> String? {
        let isSticker =
            (viewType == "Sticker" && text.isEmpty && file != nil)
            || isLottieStickerFile(
                viewType: viewType, text: text, file: file, fileName: fileName, fileMime: fileMime,
                fileBytes: fileBytes, isRefused: isRefused)
        guard isSticker else { return nil }
        let name = fileName ?? file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        return label(emoji: emoji(in: name), bundle: bundle)
    }

    /// Whether a core summary might represent a sticker whose message should be inspected for a cleaner preview.
    nonisolated static func isCandidate(_ summaryText: String, lastMessageType: String? = nil, bundle: Bundle = .main) -> Bool {
        if lastMessageType == "Sticker" { return true }
        if (lastMessageType == "File" || lastMessageType == nil)
            && summaryText.lowercased().hasSuffix(".\(lottieExtension)")
        {
            return true
        }
        if lastMessageType == nil {
            return summaryText == "Sticker" || summaryText == String(localized: "Sticker", bundle: bundle)
        }
        return false
    }
}
