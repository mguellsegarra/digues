import SwiftUI

/// Markup in message text. Messages travel as plain text, so formatting is read from the text each time it is shown,
/// with the desktop client's rules: **bold** and __bold__, *italic* and _italic_, ~~strike~~, `code`, ``` / ~~~
/// fenced blocks with an optional language, # headings, `* [ ]` task boxes and pipe tables. On top of those:
/// ||spoiler||, `>` quotes, [text](url) links and backslash escapes.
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
        /// A fenced block, or a pipe table laid out as aligned monospaced text (`highlights` false).
        case code(language: String?, text: String, highlights: Bool)
    }

    struct Formatted: Equatable, Sendable {
        let blocks: [Block]
        var hasSpoiler: Bool {
            blocks.contains {
                switch $0 {
                case .paragraph(let inline), .quote(let inline): inline.hasSpoiler
                case .code: false
                }
            }
        }
        /// Links in reading order (written and detected), for the link preview.
        var links: [URL] {
            blocks.flatMap { block -> [URL] in
                switch block {
                case .paragraph(let inline), .quote(let inline): inline.runs.compactMap(\.link)
                case .code: []
                }
            }
        }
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
        // Markup scans are quadratic in the worst case; a huge message shows as plain text with its links.
        let formatted = Formatted(
            blocks: text.utf16.count > maxMarkupLength
                ? [.paragraph(InlineParser(text).build())] : blocks(in: text))
        cache.setObject(Box(formatted), forKey: text as NSString)
        return formatted
    }

    /// Plain text for one-line previews (chat list, replies, notifications): markers removed, spoilers hidden.
    static func preview(_ text: String) -> String {
        guard mightContainMarkup(text) else { return text }
        return format(text).blocks.map { block -> String in
            switch block {
            case .paragraph(let inline), .quote(let inline): plain(inline)
            case .code(_, let code, _): code
            }
        }.joined(separator: "\n")
    }

    /// Plain text for copying: markers removed, spoilers kept.
    static func plainText(_ text: String) -> String {
        guard mightContainMarkup(text) else { return text }
        return format(text).blocks.map { block -> String in
            switch block {
            case .paragraph(let inline), .quote(let inline): inline.text
            case .code(_, let code, _): code
            }
        }.joined(separator: "\n")
    }

    private static func plain(_ inline: Inline) -> String {
        guard inline.hasSpoiler else { return inline.text }
        let text = NSMutableString(string: inline.text)
        for run in inline.runs.reversed() where run.style.contains(.spoiler) {
            // Braille blocks hide the words but keep roughly their length.
            text.replaceCharacters(in: run.range, with: String(repeating: "⠿", count: min(run.range.length, 12)))
        }
        return text as String
    }

    static let maxMarkupLength = 16_000

    private static let markupCharacters = CharacterSet(charactersIn: "*_~`|[#>\\")
    private static func mightContainMarkup(_ text: String) -> Bool {
        text.utf16.count <= maxMarkupLength && text.rangeOfCharacter(from: markupCharacters) != nil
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

    /// Splits fence-free text into paragraphs, `>` quotes and pipe tables.
    private static func textBlocks(_ text: String, into blocks: inout [Block]) {
        guard !text.isEmpty else { return }
        let lines = text.components(separatedBy: "\n")
        var paragraph: [String] = []
        var quote: [String] = []
        func flushParagraph() {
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
            } else if let (table, end) = Table.render(lines, at: i) {
                flushParagraph(); flushQuote()
                blocks.append(.code(language: nil, text: table, highlights: false))
                i = end
            } else {
                flushQuote()
                paragraph.append(line)
                i += 1
            }
        }
        flushParagraph(); flushQuote()
    }

    private static func quoteContent(_ line: String) -> String? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, trimmed.first == ">" else { return nil }
        let rest = trimmed.dropFirst()
        return String(rest.first == " " ? rest.dropFirst() : rest)
    }

    // MARK: Inline

    static func inline(_ text: String) -> Inline {
        var parser = InlineParser(text)
        parser.parseLines()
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

        init(_ text: String) {
            source = text as NSString
            units = Array(text.utf16)
        }

        mutating func parseLines() {
            var start = 0
            while start <= units.count {
                var end = start
                while end < units.count, units[end] != 0x0A { end += 1 }
                parseLine(start, end)
                start = end + 1
            }
        }

        /// Headings and task boxes are line syntax; the rest of the line is inline markup.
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
            // `* [ ]` / `* [x]` task boxes.
            if i + 5 <= end, units[i] == 0x2A, units[i + 1] == 0x20 {
                var j = i + 1
                while j < end, units[j] == 0x20 { j += 1 }
                if j + 2 < end, units[j] == 0x5B, units[j + 2] == 0x5D, units[j + 1] == 0x20 || units[j + 1] == 0x78 {
                    var content = j + 3
                    while content < end, units[content] == 0x20 { content += 1 }
                    edits.append(
                        Edit(
                            range: NSRange(location: i, length: content - i),
                            replacement: (units[j + 1] == 0x78 ? "✅" : "⬜") + (content < end ? " " : "")))
                    parse(content, end)
                    return
                }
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
        private func linkAt(_ open: Int, _ hi: Int) -> (textEnd: Int, end: Int, url: URL)? {
            guard let textEnd = (open + 1..<hi).first(where: { units[$0] == 0x5D }), textEnd > open + 1,
                textEnd + 1 < hi, units[textEnd + 1] == 0x28,
                let urlEnd = (textEnd + 2..<hi).first(where: { units[$0] == 0x29 || Self.isSpace(units[$0]) }),
                units[urlEnd] == 0x29, urlEnd > textEnd + 2
            else { return nil }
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

    private enum Table {
        enum Align { case left, right, center }

        /// A header row, a `---` separator row and the body rows that follow, laid out as aligned plain text.
        static func render(_ lines: [String], at start: Int) -> (String, Int)? {
            guard start + 1 < lines.count, let header = cells(lines[start]), let separator = cells(lines[start + 1]),
                header.count >= 2, header.count == separator.count, separator.allSatisfy(isSeparator)
            else { return nil }
            let aligns = separator.map { cell -> Align in
                let s = cell.trimmingCharacters(in: .whitespaces)
                return s.hasPrefix(":") && s.hasSuffix(":") ? .center : s.hasSuffix(":") ? .right : .left
            }
            var rows = [header.map(MessageMarkup.preview)]
            var end = start + 2
            while end < lines.count, !lines[end].trimmingCharacters(in: .whitespaces).isEmpty,
                let row = cells(lines[end]), row.count == header.count
            {
                rows.append(row.map(MessageMarkup.preview))
                end += 1
            }
            var widths = [Int](repeating: 3, count: header.count)
            for row in rows { for (c, cell) in row.enumerated() { widths[c] = max(widths[c], cell.count) } }
            var out: [String] = []
            for (r, row) in rows.enumerated() {
                out.append(row.enumerated().map { c, cell in pad(cell, widths[c], aligns[c]) }.joined(separator: " | "))
                if r == 0 { out.append(widths.map { String(repeating: "-", count: $0) }.joined(separator: "-+-")) }
            }
            return (out.joined(separator: "\n"), end)
        }

        private static func cells(_ line: String) -> [String]? {
            var inner = line.trimmingCharacters(in: .whitespaces)
            guard inner.contains("|") else { return nil }
            if inner.hasPrefix("|") { inner.removeFirst() }
            if inner.hasSuffix("|") { inner.removeLast() }
            let cells = inner.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            return cells.count >= 2 ? cells : nil
        }

        private static func isSeparator(_ cell: String) -> Bool {
            var s = Substring(cell.trimmingCharacters(in: .whitespaces))
            if s.hasPrefix(":") { s = s.dropFirst() }
            if s.hasSuffix(":") { s = s.dropLast() }
            return s.count >= 3 && s.allSatisfy { $0 == "-" }
        }

        private static func pad(_ cell: String, _ width: Int, _ align: Align) -> String {
            let gap = max(0, width - cell.count)
            switch align {
            case .left: return cell + String(repeating: " ", count: gap)
            case .right: return String(repeating: " ", count: gap) + cell
            case .center: return String(repeating: " ", count: gap / 2) + cell + String(repeating: " ", count: gap - gap / 2)
            }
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
