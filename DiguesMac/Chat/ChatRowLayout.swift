import AppKit
import Chatmail
import CoreText

/// The same CoreText lines supply the row height, glyph positions, drawing and link hit testing. A message body is one
/// text laid out in blocks: running text, dividers and tables whose cells are ranges of that text, so selection, copy
/// and links work across all of them.
struct ChatTextLayout {
    enum Block {
        case text(NSRange)
        case divider(Int)
        /// The header row first. Cells are ranges of the text, joined by tabs and rows by line breaks.
        case table(rows: [[NSRange]], alignments: [MessageMarkup.Table.Alignment])
    }

    struct Line {
        let line: CTLine
        /// Added to the line's string indices, which count from the start of its block or cell.
        let offset: Int
        let x: CGFloat
        let top: CGFloat
        let baseline: CGFloat
        let bottom: CGFloat
        let width: CGFloat
        let region: Int
    }

    /// A text block, divider or table cell: its box, where its text starts and its table.
    struct Region {
        let rect: CGRect
        let start: Int
        let table: Int?
    }

    struct Table {
        let frame: CGRect
        let columns: [CGFloat]
        let rows: [CGFloat]
        /// The visible part: the whole table, or the text width when it scrolls sideways.
        let viewport: CGRect
        var maxScroll: CGFloat { frame.width - viewport.width }
    }

    nonisolated static let cellInset = CGSize(width: 13, height: 7)
    nonisolated static let blockGap: CGFloat = 6
    private nonisolated static let dividerHeight: CGFloat = 9

    let text: NSAttributedString
    let lines: [Line]
    let regions: [Region]
    let tables: [Table]
    /// The middle of each divider.
    let dividers: [CGFloat]
    let size: CGSize
    /// Where the last line ends, or nil when the text ends with a table or divider.
    let lastLineEnd: CGFloat?
    /// Grid and divider colour.
    private let ink: NSColor
    /// Sideways scroll of each table, kept by the row view.
    var scroll: [CGFloat]

    /// `truncated` keeps one line and ends it with an ellipsis when it is wider than `width`; `lineLimit` does the same
    /// at the end of that many lines.
    init(
        _ text: NSAttributedString, blocks: [Block]? = nil, width: CGFloat, truncated: Bool = false,
        lineLimit: Int = .max, ink: NSColor = .labelColor
    ) {
        self.text = text
        self.ink = ink
        var lines: [Line] = [], regions: [Region] = [], tables: [Table] = [], dividers: [CGFloat] = []
        var y: CGFloat = 0, widest: CGFloat = 0, endsWithText = true
        if truncated {
            let line = CTLineCreateWithAttributedString(text)
            let ellipsis = CTLineCreateWithAttributedString(
                NSAttributedString(
                    string: "…", attributes: text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : [:]))
            let one = CTLineCreateTruncatedLine(line, Double(max(1, width)), .end, ellipsis) ?? line
            (lines, y) = Self.stack([one], xs: [0], offset: 0, top: 0, region: 0)
            regions = [Region(rect: CGRect(x: 0, y: 0, width: width, height: y), start: 0, table: nil)]
        } else {
            for (index, block) in (blocks ?? [.text(NSRange(location: 0, length: text.length))]).enumerated() {
                if index > 0 { y += Self.blockGap }
                endsWithText = false
                switch block {
                case .text(let range):
                    let (set, bottom) = Self.lines(
                        text.attributedSubstring(from: range), offset: range.location, width: width,
                        at: CGPoint(x: 0, y: y), region: regions.count, limit: lineLimit)
                    regions.append(
                        Region(rect: CGRect(x: 0, y: y, width: width, height: bottom - y), start: range.location, table: nil))
                    lines += set
                    y = bottom
                    endsWithText = true
                case .divider(let location):
                    regions.append(
                        Region(rect: CGRect(x: 0, y: y, width: width, height: Self.dividerHeight), start: location, table: nil))
                    dividers.append(y + floor(Self.dividerHeight / 2))
                    widest = max(widest, min(width, 80))
                    y += Self.dividerHeight
                case .table(let rows, let alignments):
                    let (table, set, cells) = Self.table(
                        text, rows: rows, alignments: alignments, width: width, top: y, region: regions.count,
                        index: tables.count)
                    tables.append(table)
                    lines += set
                    regions += cells
                    widest = max(widest, table.viewport.width)
                    y = table.frame.maxY
                }
            }
        }
        for line in lines where regions[line.region].table == nil { widest = max(widest, line.x + line.width) }
        self.lines = lines
        self.regions = regions
        self.tables = tables
        self.dividers = dividers
        scroll = tables.map { _ in 0 }
        lastLineEnd = endsWithText ? lines.last.map { $0.x + $0.width } : nil
        size = CGSize(width: min(width, ceil(widest)), height: y)
    }

    nonisolated static func width(_ text: NSAttributedString) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil))
    }

    /// The widest stretch between line break opportunities, the narrowest a column can get without breaking a word.
    nonisolated static func widestWord(_ text: NSAttributedString) -> CGFloat {
        let string = text.string as CFString
        let tokenizer = CFStringTokenizerCreate(
            nil, string, CFRange(location: 0, length: CFStringGetLength(string)), kCFStringTokenizerUnitLineBreak, nil)
        var widest: CGFloat = 0
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let line = CTLineCreateWithAttributedString(
                text.attributedSubstring(from: NSRange(location: token.location, length: token.length)))
            widest = max(
                widest, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - CTLineGetTrailingWhitespaceWidth(line))
        }
        return widest
    }

    private static func lines(
        _ string: NSAttributedString, offset: Int, width: CGFloat, at origin: CGPoint, region: Int, limit: Int = .max
    ) -> ([Line], CGFloat) {
        let setter = CTFramesetterCreateWithAttributedString(string)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(1, width), height: 10_000_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), path, nil)
        let wrapped = CTFrameGetLines(frame) as? [CTLine] ?? []
        var origins = [CGPoint](repeating: .zero, count: wrapped.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        let xs = origins.map { origin.x + $0.x }
        guard limit > 0, wrapped.count > limit else {
            return stack(wrapped, xs: xs, offset: offset, top: origin.y, region: region)
        }
        // The last kept line runs on to the end of the text, cut with an ellipsis.
        let start = CTLineGetStringRange(wrapped[limit - 1]).location
        let rest = string.attributedSubstring(from: NSRange(location: start, length: string.length - start))
        let ellipsis = CTLineCreateWithAttributedString(
            NSAttributedString(string: "…", attributes: rest.length > 0 ? rest.attributes(at: 0, effectiveRange: nil) : [:]))
        let full = CTLineCreateWithAttributedString(rest)
        let last = CTLineCreateTruncatedLine(full, Double(max(1, width)), .end, ellipsis) ?? full
        let (kept, top) = stack(Array(wrapped.prefix(limit - 1)), xs: xs, offset: offset, top: origin.y, region: region)
        let (tail, bottom) = stack([last], xs: [xs[limit - 1]], offset: offset + start, top: top, region: region)
        return (kept + tail, bottom)
    }

    private static func stack(_ wrapped: [CTLine], xs: [CGFloat], offset: Int, top: CGFloat, region: Int) -> ([Line], CGFloat) {
        var lines: [Line] = []
        var y = top
        for (line, x) in zip(wrapped, xs) {
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let length = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let baseline = y + ceil(ascent)
            let bottom = baseline + ceil(descent + leading)
            lines.append(
                Line(line: line, offset: offset, x: x, top: y, baseline: baseline, bottom: bottom, width: length, region: region))
            y = bottom
        }
        return (lines, y)
    }

    /// Columns get their natural width (one line per cell) until the table is wider than `width`; then they wrap,
    /// down to their longest word, and below that the table scrolls. The tallest cell sets each row's height.
    private static func table(
        _ text: NSAttributedString, rows: [[NSRange]], alignments: [MessageMarkup.Table.Alignment], width: CGFloat,
        top: CGFloat, region: Int, index: Int
    ) -> (Table, [Line], [Region]) {
        let inset = cellInset
        let cells = rows.map { row in
            row.enumerated().map { column, range in
                let cell = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment =
                    switch alignments[column] {
                    case .left: .left
                    case .center: .center
                    case .right: .right
                    }
                cell.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: cell.length))
                return cell
            }
        }
        var natural = [CGFloat](repeating: 0, count: alignments.count), unbreakable = natural
        for row in cells {
            for (column, cell) in row.enumerated() {
                natural[column] = max(natural[column], ceil(Self.width(cell)) + 2 * inset.width)
                unbreakable[column] = max(unbreakable[column], ceil(widestWord(cell)) + 2 * inset.width)
            }
        }
        let columns = TableColumns.widths(natural: natural, unbreakable: unbreakable, available: width).widths
        let lefts = columns.indices.map { columns[..<$0].reduce(0, +) }
        var lines: [Line] = [], regions: [Region] = [], heights: [CGFloat] = []
        var y = top
        for (number, row) in cells.enumerated() {
            var height: CGFloat = 0
            for (column, cell) in row.enumerated() {
                let (set, bottom) = Self.lines(
                    cell, offset: rows[number][column].location, width: columns[column] - 2 * inset.width,
                    at: CGPoint(x: lefts[column] + inset.width, y: y + inset.height), region: region + regions.count + column)
                lines += set
                height = max(height, bottom - y - inset.height)
            }
            height += 2 * inset.height
            for column in row.indices {
                regions.append(
                    Region(
                        rect: CGRect(x: lefts[column], y: y, width: columns[column], height: height),
                        start: rows[number][column].location, table: index))
            }
            heights.append(height)
            y += height
        }
        let frame = CGRect(x: 0, y: top, width: columns.reduce(0, +), height: y - top)
        let viewport = CGRect(x: 0, y: top, width: min(frame.width, width), height: frame.height)
        return (Table(frame: frame, columns: columns, rows: heights, viewport: viewport), lines, regions)
    }

    func draw(at origin: CGPoint, in context: CGContext, selected: NSRange? = nil, selectionColor: NSColor? = nil) {
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: origin.x, y: origin.y)
        context.setFillColor(ink.withAlphaComponent(0.25).cgColor)
        for y in dividers { context.fill(CGRect(x: floor(size.width / 4), y: y, width: floor(size.width / 2), height: 1)) }
        draw(lines.filter { regions[$0.region].table == nil }, in: context, selected: selected, selectionColor: selectionColor)
        for (index, table) in tables.enumerated() {
            context.saveGState()
            context.clip(to: table.viewport)
            context.translateBy(x: -scroll[index], y: 0)
            let frame = table.frame.insetBy(dx: 0.5, dy: 0.5)
            let border = CGPath(roundedRect: frame, cornerWidth: 10, cornerHeight: 10, transform: nil)
            let grid = ink.withAlphaComponent(0.2).cgColor
            context.saveGState()
            context.addPath(border)
            context.clip()
            context.setFillColor(ink.withAlphaComponent(0.06).cgColor)
            context.fill(CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: table.rows.first ?? 0))
            context.setFillColor(grid)
            var x = table.frame.minX
            for column in table.columns.dropLast() {
                x += column
                context.fill(CGRect(x: x - 0.5, y: frame.minY, width: 1, height: frame.height))
            }
            var y = table.frame.minY
            for row in table.rows.dropLast() {
                y += row
                context.fill(CGRect(x: frame.minX, y: y - 0.5, width: frame.width, height: 1))
            }
            context.restoreGState()
            context.addPath(border)
            context.setStrokeColor(grid)
            context.setLineWidth(1)
            context.strokePath()
            draw(
                lines.filter { regions[$0.region].table == index }, in: context, selected: selected,
                selectionColor: selectionColor)
            context.restoreGState()
        }
        context.restoreGState()
    }

    private func draw(_ lines: [Line], in context: CGContext, selected: NSRange?, selectionColor: NSColor?) {
        for line in lines {
            let range = CTLineGetStringRange(line.line)
            let nsRange = NSRange(location: range.location + line.offset, length: range.length)
            text.enumerateAttributes(in: nsRange) { attributes, run, _ in
                let background = attributes[.backgroundColor] as? NSColor
                let struck = attributes[.strikethroughStyle] != nil && attributes[ChatMessageText.spoiler] == nil
                guard background != nil || struck else { return }
                let left = line.x + CTLineGetOffsetForStringIndex(line.line, run.location - line.offset, nil)
                let right = line.x + CTLineGetOffsetForStringIndex(line.line, NSMaxRange(run) - line.offset, nil)
                let height = CTLineGetBoundsWithOptions(line.line, []).height
                if let background {
                    context.setFillColor(background.cgColor)
                    context.fill(CGRect(x: min(left, right), y: line.bottom - height, width: abs(right - left), height: height))
                }
                if struck {
                    let color = attributes[.foregroundColor] as? NSColor ?? .labelColor
                    let center = (attributes[.font] as? NSFont)?.xHeight ?? height / 2
                    context.setFillColor(color.cgColor)
                    context.fill(CGRect(x: min(left, right), y: line.baseline - center / 2, width: abs(right - left), height: 1))
                }
            }
        }
        if let selected, selected.length > 0, let selectionColor {
            context.setFillColor(selectionColor.cgColor)
            for line in lines {
                for rect in Self.rects(for: selected, in: line) { context.fill(rect) }
            }
        }
        context.saveGState()
        context.scaleBy(x: 1, y: -1)
        for line in lines {
            context.textPosition = CGPoint(x: line.x, y: -line.baseline)
            CTLineDraw(line.line, context)
        }
        context.restoreGState()
    }

    var spokenText: String {
        var result = ""
        text.enumerateAttribute(ChatMessageText.spoiler, in: NSRange(location: 0, length: text.length)) { hidden, run, _ in
            result += hidden == nil ? (text.string as NSString).substring(with: run) : String(localized: "Spoiler")
        }
        return result
    }

    /// The frame uses the same glyph offsets as pointer hit testing, including wrapped links.
    func interactiveRuns(at origin: CGPoint) -> [(CGRect, ChatRowAction, String)] {
        var controls: [(CGRect, ChatRowAction, String)] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, run, _ in
            let action: ChatRowAction
            let label: String
            if attributes[ChatMessageText.spoiler] != nil {
                action = .reveal
                label = String(localized: "Show spoiler")
            } else if let url = attributes[.link] as? URL {
                action = .url(url)
                label = (text.string as NSString).substring(with: run)
            } else {
                return
            }
            let rect = rects(for: run).reduce(CGRect.null) { $0.union($1) }
            if !rect.isNull { controls.append((rect.offsetBy(dx: origin.x, dy: origin.y), action, label)) }
        }
        return controls
    }

    /// The block or cell under `point`, else the nearest one, with the point moved into its table's scrolled content.
    private func region(at point: CGPoint) -> (index: Int, point: CGPoint, inside: Bool)? {
        var best: (index: Int, point: CGPoint, distance: CGFloat, visible: Bool)?
        for (index, region) in regions.enumerated() {
            var moved = point
            var visible = true
            if let table = region.table {
                let viewport = tables[table].viewport
                visible = point.x >= viewport.minX && point.x < viewport.maxX
                moved.x = min(max(point.x, viewport.minX), viewport.maxX) + scroll[table]
            }
            let dx = max(region.rect.minX - moved.x, 0, moved.x - region.rect.maxX)
            let dy = max(region.rect.minY - moved.y, 0, moved.y - region.rect.maxY)
            let distance = dx * dx + dy * dy
            if distance < best?.distance ?? .infinity { best = (index, moved, distance, visible) }
        }
        return best.map { ($0.index, $0.point, $0.distance == 0 && $0.visible) }
    }

    /// The character boundary nearest to `point`, clamped to the text: above it is 0, below it the end.
    func boundary(at point: CGPoint) -> Int {
        guard point.y >= 0 else { return 0 }
        guard point.y < size.height, let hit = region(at: point) else { return text.length }
        let inside = lines.filter { $0.region == hit.index }
        guard let line = inside.first(where: { hit.point.y < $0.bottom }) ?? inside.last else { return regions[hit.index].start }
        let index = CTLineGetStringIndexForPosition(line.line, CGPoint(x: max(0, hit.point.x - line.x), y: 0))
        return index == kCFNotFound ? text.length : min(max(0, index + line.offset), text.length)
    }

    /// At a change of writing direction a logical range can cover separate spans on the same line. Table cells are
    /// clipped to the visible part of their table.
    func rects(for range: NSRange) -> [CGRect] {
        lines.flatMap { line -> [CGRect] in
            let rects = Self.rects(for: range, in: line)
            guard let table = regions[line.region].table else { return rects }
            let viewport = tables[table].viewport
            return rects.map { $0.offsetBy(dx: -scroll[table], dy: 0).intersection(viewport) }.filter { !$0.isEmpty }
        }
    }

    private static func rects(for range: NSRange, in line: Line) -> [CGRect] {
        let coveredLine = CTLineGetStringRange(line.line)
        guard
            NSIntersectionRange(range, NSRange(location: coveredLine.location + line.offset, length: coveredLine.length))
                .length > 0
        else { return [] }
        var rects: [CGRect] = []
        for run in CTLineGetGlyphRuns(line.line) as? [CTRun] ?? [] {
            let characters = CTRunGetStringRange(run)
            let span = NSRange(location: characters.location + line.offset, length: characters.length)
            let covered = NSIntersectionRange(range, span)
            guard covered.length > 0, CTRunGetGlyphCount(run) > 0 else { continue }
            var first = CGPoint.zero
            CTRunGetPositions(run, CFRange(location: 0, length: 1), &first)
            let last = first.x + CTRunGetTypographicBounds(run, CFRange(), nil, nil, nil)
            let reversed = CTRunGetStatus(run).contains(.rightToLeft)
            func offset(_ index: Int) -> CGFloat {
                if index == span.location { return reversed ? last : first.x }
                if index == NSMaxRange(span) { return reversed ? first.x : last }
                return CTLineGetOffsetForStringIndex(line.line, index - line.offset, nil)
            }
            let start = offset(covered.location), end = offset(NSMaxRange(covered))
            rects.append(
                CGRect(x: line.x + min(start, end), y: line.top, width: abs(end - start), height: line.bottom - line.top))
        }
        return rects
    }

    /// Word clicks and links use the glyph under the pointer, even on the trailing half of its last character.
    func character(at point: CGPoint) -> Int? {
        guard let hit = region(at: point), hit.inside,
            let line = lines.first(where: { $0.region == hit.index && hit.point.y >= $0.top && hit.point.y < $0.bottom })
        else { return nil }
        let x = hit.point.x - line.x
        guard x >= 0, x < line.width else { return nil }
        for run in CTLineGetGlyphRuns(line.line) as? [CTRun] ?? [] {
            for glyph in 0..<CTRunGetGlyphCount(run) {
                let one = CFRange(location: glyph, length: 1)
                var position = CGPoint.zero, advance = CGSize.zero
                CTRunGetPositions(run, one, &position)
                CTRunGetAdvances(run, one, &advance)
                if x >= position.x, x < position.x + advance.width {
                    var index = 0
                    CTRunGetStringIndices(run, one, &index)
                    return (0..<text.length).contains(index + line.offset) ? index + line.offset : nil
                }
            }
        }
        return nil
    }

    func target(at point: CGPoint) -> ChatTextTarget? {
        guard let index = character(at: point) else { return nil }
        if text.attribute(ChatMessageText.spoiler, at: index, effectiveRange: nil) != nil { return .reveal }
        return (text.attribute(.link, at: index, effectiveRange: nil) as? URL).map(ChatTextTarget.link)
    }
}

enum ChatHistoryEntry: Equatable {
    case spacer
    case unread
    case item(HistoryItem)

    var id: String {
        switch self {
        case .spacer: "spacer"
        case .unread: "unread"
        case .item(let item): item.id
        }
    }

    var messageId: Int? { if case .item(let item) = self { item.messageId } else { nil } }
    var messageIds: [Int] { if case .item(let item) = self { item.messageIds } else { [] } }
    var hasInlinePlayback: Bool {
        guard case .item(.message(let message, _, _, _, _, _, let album)) = self else { return false }
        return ["Gif", "Video", "Sticker"].contains(message.viewType) || album.contains { $0.viewType == "Video" }
            || BubbleContentKind(message) == .sticker || StickerPackInstall.isPack(message.fileName)
    }
    var quote: MessageQuote? {
        guard case .item(.message(let message, _, _, _, _, _, let album)) = self else { return nil }
        return (album.first ?? message).quote
    }
    var message: ChatMessage? { if case .item(.message(let m, _, _, _, _, _, _)) = self { m } else { nil } }
}

@MainActor
struct ChatRowStyle {
    var incoming = NSColor.controlBackgroundColor
    var outgoing = NSColor.controlAccentColor.withAlphaComponent(0.25)
    var incomingText = NSColor.labelColor
    var outgoingText = NSColor.labelColor
    var incomingMeta = NSColor.secondaryLabelColor
    var outgoingMeta = NSColor.secondaryLabelColor
    var outgoingCheck = NSColor.secondaryLabelColor
    var failed = NSColor.systemRed
    var accent = NSColor.controlAccentColor
    var outgoingAccent = NSColor.controlAccentColor
    var outgoingGradient: [NSColor] = []
    var bubbleBorder: NSColor?
    var pill = NSColor.windowBackgroundColor.withAlphaComponent(0.9)
    var pillText = NSColor.labelColor
    var mediaPill = NSColor.black.withAlphaComponent(0.3)
    var mediaPillText = NSColor.white
    var unreadBar = NSColor.windowBackgroundColor.withAlphaComponent(0.9)
    var unreadText = NSColor.secondaryLabelColor
    var incomingSelection = NSColor.selectedTextBackgroundColor
    var outgoingSelection = NSColor.selectedTextBackgroundColor
    var plainSelection = NSColor.selectedTextBackgroundColor
    /// Sender name colours, indexed like the avatar gradients.
    var peerNames: [NSColor] = []
    var voiceTheme = DiguesTheme.classic
    var isDark = false
    var font = MacTypography.body
    var corner: CGFloat = 14
}

enum ChatRowAction {
    case url(URL), reveal, quote(Int), react(String?), media, voice, voiceSpeed, transcribe, download, webxdc, location, call,
        senderProfile
}

struct ChatRowOptions: Equatable {
    struct QuotedMedia: Equatable {
        let file: String?
        let isVideo: Bool
    }

    var webxdc: WebxdcBubble?
    var call: CallInfo?
    /// Who reacted, by message id, for chips that show avatars.
    var reactors: [Int: MessageReactors] = [:]
    var preview: URL?
    /// The page data for `preview` when it is already on disk, so the first layout has the whole card.
    var linkPreview: LinkPreview?
    var quotedMedia: QuotedMedia?
    var quotedSelfName: String?
    var revealed = false
    var query = ""
    var selected = false
    var editing = false
    var largeEmoji = true
    /// The profile's own name for our `/me` actions; core calls the self contact "Me".
    var selfName: String?
    var voice = ChatBubbleVoice.Options()
}

@MainActor
struct ChatRowLayout {
    struct TextPart {
        var layout: ChatTextLayout
        var origin: CGPoint
    }

    struct MediaTile {
        let message: ChatMessage
        let rect: CGRect
        let edges: MosaicLayout.Edges

        var ready: Bool { message.file != nil && (message.downloadState ?? "Done") == "Done" }
        var symbol: String? {
            if !ready { return message.downloadState == "InProgress" ? "ellipsis" : "arrow.down" }
            return message.viewType == "Video" ? "play.fill" : nil
        }
    }

    struct Target {
        var rect: CGRect
        let action: ChatRowAction
        var owner: ChatMessage? = nil
        var ownReaction: String?
        /// The reactors a reaction chip shows instead of its count, for VoiceOver.
        var reactors: String?
    }

    let entry: ChatHistoryEntry
    var height: CGFloat = 1
    var size = CGSize.zero
    /// Space above the bubble; 2 more below it, so consecutive bubbles stand 4 apart.
    var gap: CGFloat = 2
    var parts: [TextPart] = []
    /// The message text among `parts`, the one a pointer drag selects.
    var bodyPart: Int?
    var body: TextPart? { bodyPart.map { parts[$0] } }
    var bodyText: String? { body?.layout.text.string }
    var panels: [(rect: CGRect, color: NSColor, radius: CGFloat)] = []
    var targets: [Target] = []
    /// Reactor avatars on reaction chips, left to right, in bubble coordinates.
    var reactorAvatars: [(contact: ContactInfo, rect: CGRect)] = []
    nonisolated static let reactorAvatarSize: CGFloat = 18
    /// Each reactor avatar after the first covers the previous one's trailing third.
    nonisolated static let reactorAvatarStep: CGFloat = 12
    var editColor: NSColor?
    var selectionColor: NSColor?
    /// The reply panel with its stripe colour, and the quoted message's picture inside it.
    var quote: (rect: CGRect, tint: NSColor)?
    var quoteImage: (media: ChatRowOptions.QuotedMedia, rect: CGRect)?
    /// The outgoing delivery receipt after the time, drawn with the iPhone's shapes.
    var receipt: (status: MessageDeliveryStatus, rect: CGRect, check: NSColor, clock: NSColor, failed: NSColor)?
    private var mediaInset: CGFloat = 0
    var mediaTiles: [MediaTile] = []
    var locationCard: ChatLocationCard.Style?
    /// The link preview card with its accent, the picture's box (a 54 pt thumbnail or a wide image under the text) and
    /// the page data it was laid out with, nil until that data is on disk.
    var linkCard: (rect: CGRect, accent: NSColor, image: CGRect?, preview: LinkPreview?)?
    /// The red 22 pt marker beside a failed outgoing bubble, in bubble coordinates.
    var failedMarker: (rect: CGRect, color: NSColor)?
    /// The column the failed marker takes beside the bubble: the marker 2 off the bubble edge.
    nonisolated static let failedColumn: CGFloat = 24
    var webxdcKey: WebxdcStore.Key?
    var webxdcIcon: (rect: CGRect, image: CGImage?)?
    /// The app card's button title, for accessibility.
    var webxdcButton: String?
    /// A sticker pack's file, checked once the row shows.
    var stickerPackFile: (chatId: Int, file: String)?
    /// A sticker pack's animated cover, in place of its icon.
    var packCover: (rect: CGRect, key: String)?
    var voice: ChatBubbleVoice?
    var voiceRect: CGRect? { voice?.wave }
    var symbol: (name: String, rect: CGRect, color: NSColor)?
    /// A call's direction arrow, green when answered and red when missed or declined.
    var callArrow: (name: String, rect: CGRect, color: NSColor)?
    nonisolated static let callAnswered = NSColor(red: 0x36 / 255, green: 0xC0 / 255, blue: 0x33 / 255, alpha: 1)
    nonisolated static let callMissed = NSColor(red: 1, green: 0x47 / 255, blue: 0x47 / 255, alpha: 1)
    var previewURL: URL?
    var gradient: [NSColor] = []
    var position = BubbleMergePosition.standalone
    var isGroupColumn = false
    var avatar: ContactInfo?
    var fill: NSColor?
    var border: NSColor?
    var corner: CGFloat
    var isPill = false
    /// A `/me` thought cloud beside the sender's avatar, with its dots in bubble coordinates.
    var isCloud = false
    var thoughtDots: [CGRect] = []
    /// The time pill over captionless media and stickers, or under a large emoji; drawn above the pictures.
    var timePill: (rect: CGRect, color: NSColor)?
    /// The time inside `timePill`, among `parts`.
    var timePillPart: Int?
    /// The animated sticker, played by a layer of its own over the bubble.
    var lottieTile: MediaTile? {
        mediaTiles.count == 1 && mediaTiles[0].ready && mediaTiles[0].message.isLottieSticker ? mediaTiles[0] : nil
    }
    nonisolated static let timePillHeight: CGFloat = 17
    nonisolated static let timePillInset: CGFloat = 7
    var isDark = false
    /// The unread bar spans the row: its width comes from the row, not from `size`.
    var isBar = false
    /// The bubble's height when reactions hang under it; `size` then includes them.
    var backgroundHeight: CGFloat?
    var isOutgoing = false

    /// Bubble margins: 13 from the pane edges, 49 on the left when the group avatar column is shown.
    nonisolated static let margin: CGFloat = 13
    nonisolated static let avatarSize: CGFloat = 36

    /// Text width: at most 450, leaving the bubble insets (28), the far margin and room for a hover control (36 + 20).
    nonisolated static func textWidth(pane: CGFloat, group: Bool) -> CGFloat {
        max(30, min(450, pane - margin - (group ? avatarSize : 0) - 28 - 36 - 20))
    }

    /// The sender name colour: the palette hue matching the sender's avatar gradient.
    static func peerColor(id: Int, coreColor: String?, style: ChatRowStyle) -> NSColor {
        guard !style.peerNames.isEmpty else { return style.accent }
        let gradient = DiguesAvatarPalette.gradient(for: id, coreColor: coreColor)
        let index = DiguesAvatarPalette.peerGradients.firstIndex { $0.top == gradient.top } ?? 0
        return style.peerNames[index % style.peerNames.count]
    }

    init(entry: ChatHistoryEntry, width: CGFloat, style: ChatRowStyle, options: ChatRowOptions) {
        self.entry = entry
        corner = style.corner
        border = style.bubbleBorder
        switch entry {
        // The Mac draws its own unread bar; its store never adds this row.
        case .spacer, .item(.unread): return
        case .unread:
            // A 32 pt row holding a 20 pt bar inset 10 at the sides, its label centred when drawn.
            isBar = true
            fill = style.unreadBar
            corner = 10
            let label = add(
                String(localized: "Unread Messages"), font: MacTypography.body, color: style.unreadText, width: width,
                at: .zero)
            parts[0].origin.y = floor((20 - label.size.height) / 2)
            size = CGSize(width: label.size.width, height: 20)
            gap = 6
            height = 32
        case .item(.day(let day, _)): pill(HistoryItem.dateLabel(day), width: width, style: style)
        case .item(.service(_, let text)): pill(text, font: MacTypography.servicePill, width: width, style: style)
        case .item(.recovered(let message)):
            isOutgoing = message.outgoing
            fill = isOutgoing ? style.outgoing : style.incoming
            gradient = isOutgoing ? style.outgoingGradient : []
            let x: CGFloat = isOutgoing ? 11 : 17
            var y: CGFloat = 8, used: CGFloat = 0
            if let name = message.author, !isOutgoing {
                let author = add(name, font: MacTypography.header, color: style.accent, width: width, at: CGPoint(x: x, y: y))
                y += author.size.height + 2
                used = author.size.width
            }
            let body = add(
                message.text, font: style.font, color: isOutgoing ? style.outgoingText : style.incomingText,
                width: width, at: CGPoint(x: x, y: y))
            size = CGSize(width: max(used, body.size.width) + 28, height: y + body.size.height + 8)
            height = gap + size.height + 2
        case .item(.message(let message, let position, let name, let avatar, let group, _, let album)):
            editColor = options.editing ? style.accent : nil
            if !message.isLocation, message.viewType == "Text", message.quote == nil,
                let action = MessageMarkup.meAction(message.text)
            {
                actionCloud(message, action: action, width: width, group: group, style: style, options: options)
                return
            }
            // A captionless picture's reactions hang under the bubble, which loses its tail to them.
            let outside = message.reactionsOutsideBubble(album: album)
            self.position = outside ? position.mergedBelow : position
            isGroupColumn = group
            self.avatar = avatar ? message.sender : nil
            isOutgoing = message.isOutgoing
            let failed = isOutgoing && message.state == 24
            let available = failed ? max(30, width - Self.failedColumn) : width
            fill = isOutgoing ? style.outgoing : style.incoming
            selectionColor = isOutgoing ? style.outgoingSelection : style.incomingSelection
            let ink = isOutgoing ? style.outgoingText : style.incomingText
            let secondary = isOutgoing ? style.outgoingMeta : style.incomingMeta
            let x: CGFloat = isOutgoing ? 11 : 17
            let kind = BubbleContentKind(message, showsLargeEmoji: options.largeEmoji)
            let inset = DiguesMetrics.Bubble.backgroundInset + 2
            mediaInset = kind == .media ? 11 - inset : 0
            let mediaWidth = available + 2 * mediaInset
            let mosaic = album.isEmpty ? [] : MediaSizing.albumTiles(for: album, maxWidth: mediaWidth)
            let mosaicBounds = mosaic.reduce(CGRect.null) { $0.union($1.frame) }
            let width = mosaic.isEmpty ? available : max(1, mosaicBounds.width - 2 * mediaInset)
            var y: CGFloat = 8, used: CGFloat = 0
            if name {
                let author = message.overrideSenderName ?? message.sender.displayName
                let color = Self.peerColor(id: message.sender.id, coreColor: message.sender.color, style: style)
                let block = add(author, font: Self.nameFont, color: color, width: width, at: CGPoint(x: x, y: y))
                y += block.size.height + 2
                used = block.size.width
            }
            let accent = isOutgoing ? style.outgoingAccent : style.accent
            if isOutgoing { gradient = style.outgoingGradient }
            if message.isForwarded == true {
                let title = add(
                    String(localized: "Forwarded message"), font: .systemFont(ofSize: 11, weight: .medium),
                    color: accent, width: width, at: CGPoint(x: x, y: y))
                y += title.size.height + 3
                used = max(used, title.size.width)
            }
            if let quote = entry.quote {
                let content = MessageMarkup.preview(quote.text).replacingOccurrences(of: "\n", with: " ")
                let author =
                    quote.overrideSenderName ?? options.quotedSelfName ?? quote.authorDisplayName ?? String(localized: "Reply")
                let tint =
                    if isGroupColumn, let color = quote.authorDisplayColor {
                        Self.peerColor(id: 0, coreColor: color, style: style)
                    } else { accent }
                let picture = quote.image.map { ChatRowOptions.QuotedMedia(file: $0, isVideo: false) } ?? options.quotedMedia
                let media: CGFloat = picture == nil ? 0 : 36
                let textWidth = max(1, width - 14 - media)
                let title = ChatTextLayout(Self.string(author, Self.nameFont, tint), width: textWidth, truncated: true)
                let excerpt = ChatTextLayout(Self.string(content, Self.replyFont, ink), width: textWidth, truncated: true)
                let height = max(38, title.size.height + excerpt.size.height + 4)
                let top = y + floor((height - title.size.height - excerpt.size.height) / 2)
                parts.append(TextPart(layout: title, origin: CGPoint(x: x + 8 + media, y: top)))
                parts.append(TextPart(layout: excerpt, origin: CGPoint(x: x + 8 + media, y: top + title.size.height)))
                let box = CGRect(
                    x: x, y: y, width: max(title.size.width, excerpt.size.width) + 14 + media, height: height)
                if let picture {
                    quoteImage = (picture, CGRect(x: x + 8, y: y + floor((height - 30) / 2), width: 30, height: 30))
                }
                self.quote = (box, tint)
                y += height + 8
                used = max(used, box.width)
            }
            var caption = message.text
            let download = message.downloadState ?? "Done"
            let ready = message.file != nil && download == "Done"
            let icon = download == "InProgress" ? "ellipsis" : "arrow.down"
            switch kind {
            case .media, .sticker:
                if kind == .media && parts.isEmpty { y = inset }
                let origin = CGPoint(x: x - mediaInset, y: y)
                if !mosaic.isEmpty {
                    mediaTiles = zip(album, mosaic).map { owner, tile in
                        MediaTile(message: owner, rect: tile.frame.offsetBy(dx: origin.x, dy: origin.y), edges: tile.edges)
                    }
                } else {
                    var dims = CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight)
                    if dims.width <= 0 || dims.height <= 0, let file = message.file, let size = BubbleImageCache.pixelSize(file) {
                        dims = size
                    }
                    var dimensions =
                        kind == .sticker
                        ? MediaSizing.stickerSize(for: dims)
                        : MediaSizing.size(for: dims, isVideo: message.viewType == "Video", maxWidth: mediaWidth)
                    if dimensions.width > mediaWidth {
                        dimensions.height *= mediaWidth / dimensions.width; dimensions.width = mediaWidth
                    }
                    if kind == .media { dimensions.width = max(dimensions.width, used + 2 * mediaInset) }
                    mediaTiles = [
                        MediaTile(
                            message: message, rect: CGRect(origin: origin, size: dimensions),
                            edges: [.top, .bottom, .left, .right])
                    ]
                }
                if kind == .sticker { fill = nil; gradient = [] }
                for tile in mediaTiles where tile.ready || tile.message.downloadState != "InProgress" {
                    targets.append(Target(rect: tile.rect, action: tile.ready ? .media : .download, owner: tile.message))
                }
                let box = mediaTiles.reduce(CGRect.null) { $0.union($1.rect) }
                used = max(used, box.width - 2 * mediaInset)
                y = box.maxY + 3
            case .file where message.viewType == "Webxdc":
                let card = addWebxdc(
                    options.webxdc, message: message, at: CGPoint(x: x, y: y), width: width, style: style, ready: ready)
                used = max(used, card.width)
                y = card.maxY + 4
            case .voice:
                let controls = ChatBubbleVoice(
                    at: CGPoint(x: x, y: y), width: width, message: message, options: options.voice,
                    theme: style.voiceTheme, secondary: secondary)
                voice = controls
                targets += controls.targets.map { Target(rect: $0.0, action: $0.1) }
                y = controls.bounds.maxY + 2
                used = max(used, controls.bounds.width)
                if let transcript = options.voice.transcript {
                    let block = add(
                        transcript.text, font: style.font, color: transcript.failed ? secondary : ink,
                        width: controls.bounds.width, at: CGPoint(x: x, y: y + 6))
                    y += block.size.height + 8
                }
            case .call:
                // Title over a coloured direction arrow and the time, the phone (or camera) at the end; a click calls back.
                let summary = CallInfo.summary(options.call, isOutgoing: isOutgoing, fallback: message.text)
                let start = y
                let textWidth = max(1, width - 54)
                let title = add(
                    summary.title, font: MacTypography.callTitle, color: ink, width: textWidth, at: CGPoint(x: x, y: y + 4))
                let line = title.size.height + 4
                let sub = add(
                    CallInfo.subtitle(date: message.date, info: options.call), font: MacTypography.callSubtitle,
                    color: secondary, width: max(1, textWidth - 14), at: CGPoint(x: x + 14, y: y + 4 + line))
                callArrow = (
                    isOutgoing ? "arrow.up.right" : "arrow.down.left",
                    CGRect(x: x, y: y + 4 + line + floor((sub.size.height - 9) / 2), width: 9, height: 9),
                    summary.isSuccessful ? Self.callAnswered : Self.callMissed
                )
                let extent = max(title.size.width, 14 + sub.size.width)
                let content = line + sub.size.height
                symbol = (
                    options.call?.hasVideo == true ? "video" : "phone",
                    CGRect(x: x + extent + 29, y: y + 4 + floor((content - 20) / 2), width: 20, height: 20), accent
                )
                used = max(used, extent + 54)
                y += content + 8
                caption = ""
                targets.append(Target(rect: CGRect(x: x, y: start, width: used, height: y - start), action: .call))
            case .file:
                let boxWidth = min(width, 245)
                let start = y
                let title = message.fileName ?? String(localized: "File")
                let detail =
                    download == "InProgress"
                    ? String(localized: "Downloading…")
                    : download == "Failure" ? String(localized: "Retry") : BubbleFormat.fileSize(message.fileBytes) ?? ""
                let symbolName = ready ? "doc.fill" : icon
                symbol = (symbolName, CGRect(x: x + 4, y: y + 6, width: 25, height: 25), accent)
                let label = add(
                    title, font: .systemFont(ofSize: 13, weight: .semibold), color: ink, width: max(1, boxWidth - 38),
                    at: CGPoint(x: x + 38, y: y))
                y += label.size.height + 2
                var extent = 38 + label.size.width
                let sub = add(
                    detail, font: .systemFont(ofSize: 11), color: secondary, width: max(1, boxWidth - 38),
                    at: CGPoint(x: x + 38, y: y))
                extent = max(extent, 38 + sub.size.width)
                y = max(start + 35, y + sub.size.height) + 2
                used = max(used, extent)
                if ready || download != "InProgress" {
                    targets.append(
                        Target(
                            rect: CGRect(x: x, y: start, width: extent, height: y - start),
                            action: ready ? .media : .download
                        ))
                }
            case .emoji:
                fill = nil
                gradient = []
            case .location:
                let rect = CGRect(x: x, y: y, width: min(width, 256), height: ChatLocationCard.height)
                locationCard = .init(rect: rect, ink: ink, secondary: secondary, dark: style.isDark)
                targets.append(Target(rect: rect, action: .location))
                used = max(used, rect.width)
                y = rect.maxY + 4
                if message.isLiveLocationStart { caption = "" }
            case .text: break
            }
            let formatted = ChatMessageText.format(
                caption, font: kind == .emoji ? .systemFont(ofSize: 40) : style.font,
                ink: ink, accent: accent, revealed: options.revealed, query: options.query, selected: options.selected)
            let captionWidth = mediaTiles.isEmpty ? width : max(1, used)
            let body = ChatTextLayout(formatted.text, blocks: formatted.blocks, width: captionWidth, ink: ink)
            if !caption.isEmpty {
                bodyPart = parts.count
                parts.append(TextPart(layout: body, origin: CGPoint(x: x, y: y)))
            }
            used = max(used, body.size.width)
            y += body.size.height
            if let url = options.preview {
                let card = addLinkCard(
                    url, preview: options.linkPreview, at: CGPoint(x: x, y: y + 3), width: width, ink: ink, accent: accent)
                previewURL = url
                targets.append(Target(rect: card, action: .url(url)))
                used = max(used, card.width)
                y = card.maxY + 3
            }
            let reactions = (album.isEmpty ? [message] : album).flatMap { owner in
                (owner.reactions?.reactions ?? []).map { (owner, $0) }
            }
            var lastReaction: CGRect?
            let tint = isOutgoing ? secondary : accent
            let idle = isOutgoing ? secondary : style.isDark ? ink : accent
            let inverted = isOutgoing ? (style.outgoingGradient.first ?? style.outgoing) : tint.reactionCountColor
            if !reactions.isEmpty, !outside {
                var rx: CGFloat = 0
                y += 7
                for (owner, reaction) in reactions {
                    let chip = Self.reactionChip(
                        reaction, avatars: options.reactors[owner.id]?.avatars(for: reaction), ink: ink, idle: idle,
                        inverted: inverted)
                    if rx > 0, rx + chip.size.width > captionWidth { y += 31; rx = 0 }
                    lastReaction = place(chip, reaction, at: CGPoint(x: x + rx, y: y), tint: tint, owner: owner)
                    used = max(used, rx + chip.size.width)
                    rx += chip.size.width + 5
                }
                y += 26
            }
            if kind != .call {
                let stamp = message.date.formatted(date: .omitted, time: .shortened)
                // A failed send shows its marker beside the bubble instead of a receipt.
                let status = isOutgoing && !failed ? MessageDeliveryStatus(coreState: message.state) : nil
                let receiptSize = MacTypography.bubbleTime.pointSize
                let receiptWidth = status.map { ReceiptGlyph.width($0, context: .bubble, size: receiptSize) + 3 } ?? 0
                let edited = message.isEdited == true ? String(localized: "edited") + " " : ""
                // Captionless media and stickers carry the time in a pill over their corner, a large emoji under it.
                let overlay =
                    kind == .emoji || (kind == .media || kind == .sticker) && caption.isEmpty && (reactions.isEmpty || outside)
                let metaInk = overlay ? style.mediaPillText : secondary
                let meta = ChatTextLayout(Self.string(edited + stamp, MacTypography.bubbleTime, metaInk), width: width)
                let metaWidth = meta.size.width + receiptWidth
                if overlay {
                    let pill = CGSize(width: ceil(metaWidth) + 2 * Self.timePillInset, height: Self.timePillHeight)
                    let media = mediaTiles.reduce(CGRect.null) { $0.union($1.rect) }
                    let corner =
                        if kind == .emoji {
                            CGPoint(x: x + max(used, pill.width) - pill.width, y: y + 2)
                        } else {
                            CGPoint(
                                x: media.maxX - pill.width - (kind == .media ? 6 : 0),
                                y: media.maxY - pill.height - (kind == .media ? 6 : 0))
                        }
                    let box = CGRect(origin: corner, size: pill)
                    timePill = (box, style.mediaPill)
                    let metaOrigin = CGPoint(
                        x: box.minX + Self.timePillInset, y: box.minY + floor((pill.height - meta.size.height) / 2))
                    timePillPart = parts.count
                    parts.append(TextPart(layout: meta, origin: metaOrigin))
                    if let status {
                        receipt = (
                            status,
                            CGRect(
                                x: metaOrigin.x + meta.size.width + 3, y: metaOrigin.y, width: receiptWidth - 3,
                                height: meta.size.height),
                            style.mediaPillText, style.mediaPillText, style.failed
                        )
                    }
                    if kind == .emoji {
                        used = max(used, pill.width)
                        y = box.maxY
                    } else {
                        // The bubble closes 3 under the picture, as above it; a sticker keeps its row spacing.
                        y = media.maxY + (kind == .media ? 3 - 8 : 0)
                    }
                } else {
                    let lastWidth = lastReaction.map { $0.maxX - x } ?? body.lastLineEnd
                    let combined = (lastWidth ?? 0) + 10 + metaWidth
                    let inline =
                        lastWidth != nil && combined <= captionWidth
                        && (lastReaction != nil || options.preview == nil && kind != .emoji)
                    used = max(used, inline ? ceil(combined) : ceil(metaWidth))
                    if !inline { y += meta.size.height }
                    let metaY =
                        if inline, let lastReaction { lastReaction.midY - meta.size.height / 2 } else { y - meta.size.height }
                    let metaX = x + used - metaWidth
                    parts.append(TextPart(layout: meta, origin: CGPoint(x: metaX, y: metaY)))
                    if let status {
                        receipt = (
                            status,
                            CGRect(
                                x: metaX + meta.size.width + 3, y: metaY, width: receiptWidth - 3, height: meta.size.height),
                            style.outgoingCheck, secondary, style.failed
                        )
                    }
                }
            }
            if fill == nil { selectionColor = style.plainSelection }
            if var panel = quote {
                panel.rect.size.width = used
                quote = panel
                if let source = entry.quote, let id = source.messageId, source.chatId == nil || source.chatId == message.chatId {
                    targets.append(Target(rect: panel.rect, action: .quote(id)))
                }
            }
            size = CGSize(width: used + 28, height: y + 8)
            if outside {
                // Rows 4 under the bubble, 7 in from its leading edge (trailing when outgoing, first chip outermost).
                backgroundHeight = size.height
                let chips = reactions.map { owner, reaction in
                    Self.reactionChip(
                        reaction, avatars: options.reactors[owner.id]?.avatars(for: reaction), ink: ink, idle: idle,
                        inverted: inverted)
                }
                var rx: CGFloat = 0, ry = size.height + 4
                for (index, chip) in chips.enumerated() {
                    if rx > 0, rx + chip.size.width > size.width - 5 { ry += 31; rx = 0 }
                    let cx = isOutgoing ? size.width - 7 - rx - chip.size.width : 7 + rx
                    place(chip, reactions[index].1, at: CGPoint(x: cx, y: ry), tint: tint, owner: reactions[index].0)
                    rx += chip.size.width + 5
                }
                size.height = ry + 26 + 4
            }
            if failed {
                failedMarker = (CGRect(x: size.width + 2, y: size.height - 22, width: 22, height: 22), style.failed)
            }
            height = max(gap + size.height + 2, self.avatar == nil ? 0 : Self.avatarSize + gap + 2)
        }
    }

    /// `/me waves` as "Name waves" in a puffy cloud with the time inside, two thought dots rising to it from the
    /// sender's avatar; reactions sit inside the cloud under the text.
    private mutating func actionCloud(
        _ message: ChatMessage, action: String, width: CGFloat, group: Bool, style: ChatRowStyle, options: ChatRowOptions
    ) {
        isCloud = true
        isDark = style.isDark
        isOutgoing = message.isOutgoing
        avatar = message.sender
        fill = isOutgoing ? style.outgoing : style.incoming
        gradient = isOutgoing ? style.outgoingGradient : []
        border = style.bubbleBorder ?? (style.isDark ? NSColor.white.withAlphaComponent(isOutgoing ? 0.14 : 0.12) : nil)
        gap = 6
        selectionColor = isOutgoing ? style.outgoingSelection : style.incomingSelection
        let ink = isOutgoing ? style.outgoingText : style.incomingText
        let secondary = isOutgoing ? style.outgoingMeta : style.incomingMeta
        let accent = isOutgoing ? style.outgoingAccent : style.accent
        let failed = isOutgoing && message.state == 24
        // The cloud is at most a bubble less the avatar column (when the row has none), the dots and a failed marker.
        let textWidth = max(
            40,
            width + 28 - (group ? 0 : Self.avatarSize) - Self.thoughtBridge - 2 * Self.cloudInset.width
                - (failed ? Self.failedColumn : 0))
        let italic = { NSFontManager.shared.convert($0, toHaveTrait: .italicFontMask) }
        let author =
            message.sender.id == 1
            ? options.selfName ?? message.sender.displayName : message.overrideSenderName ?? message.sender.displayName
        let nameColor =
            isOutgoing
            ? style.outgoingAccent : Self.peerColor(id: message.sender.id, coreColor: message.sender.color, style: style)
        let text = NSMutableAttributedString(
            string: author + " ",
            attributes: [.font: NSFont.systemFont(ofSize: style.font.pointSize, weight: .semibold), .foregroundColor: nameColor])
        let body = ChatMessageText.inlineText(
            MessageMarkup.inline(action, lineSyntax: false), font: style.font, weight: .regular,
            ink: ink, accent: accent, revealed: options.revealed)
        let start = text.length
        text.append(body)
        text.enumerateAttribute(.font, in: NSRange(location: start, length: body.length)) { font, range, _ in
            if let font = font as? NSFont { text.addAttribute(.font, value: italic(font), range: range) }
        }
        let line = ChatTextLayout(text, width: textWidth)
        bodyPart = parts.count
        parts.append(TextPart(layout: line, origin: .zero))
        var used = line.size.width
        var y = line.size.height
        let reactions = message.reactions?.reactions ?? []
        var lastReaction: CGRect?
        if !reactions.isEmpty {
            let tint = isOutgoing ? secondary : accent
            let idle = isOutgoing ? secondary : style.isDark ? ink : accent
            let inverted = isOutgoing ? (style.outgoingGradient.first ?? style.outgoing) : tint.reactionCountColor
            var rx: CGFloat = 0
            y += 7
            for reaction in reactions {
                let chip = Self.reactionChip(
                    reaction, avatars: options.reactors[message.id]?.avatars(for: reaction), ink: ink, idle: idle,
                    inverted: inverted)
                if rx > 0, rx + chip.size.width > textWidth { y += 31; rx = 0 }
                lastReaction = place(chip, reaction, at: CGPoint(x: rx, y: y), tint: tint, owner: message)
                used = max(used, rx + chip.size.width)
                rx += chip.size.width + 5
            }
            y += 26
        }
        let status = isOutgoing && !failed ? MessageDeliveryStatus(coreState: message.state) : nil
        let receiptSize = MacTypography.bubbleTime.pointSize
        let receiptWidth = status.map { ReceiptGlyph.width($0, context: .bubble, size: receiptSize) + 3 } ?? 0
        let edited = message.isEdited == true ? String(localized: "edited") + " " : ""
        let stamp = edited + message.date.formatted(date: .omitted, time: .shortened)
        let meta = ChatTextLayout(Self.string(stamp, MacTypography.bubbleTime, secondary), width: textWidth)
        let metaWidth = meta.size.width + receiptWidth
        let lastWidth = lastReaction.map(\.maxX) ?? line.lastLineEnd ?? line.size.width
        let inline = lastWidth + 10 + metaWidth <= textWidth
        used = ceil(max(used, inline ? lastWidth + 10 + metaWidth : metaWidth))
        if !inline { y += meta.size.height }
        let metaY = if inline, let lastReaction { lastReaction.midY - meta.size.height / 2 } else { y - meta.size.height }
        parts.append(TextPart(layout: meta, origin: CGPoint(x: used - metaWidth, y: metaY)))
        if let status {
            receipt = (
                status, CGRect(x: used - receiptWidth + 3, y: metaY, width: receiptWidth - 3, height: meta.size.height),
                style.outgoingCheck, secondary, style.failed
            )
        }
        size = CGSize(
            width: max(Self.cloudMinimum.width, used + 2 * Self.cloudInset.width),
            height: max(Self.cloudMinimum.height, ceil(y) + 2 * Self.cloudInset.height))
        // The content is centred in a cloud stretched to its minimum size.
        let shift = CGPoint(x: floor((size.width - used) / 2), y: floor((size.height - ceil(y)) / 2))
        for index in parts.indices { parts[index].origin.x += shift.x; parts[index].origin.y += shift.y }
        panels = panels.map { ($0.rect.offsetBy(dx: shift.x, dy: shift.y), $0.color, $0.radius) }
        for index in targets.indices { targets[index].rect = targets[index].rect.offsetBy(dx: shift.x, dy: shift.y) }
        reactorAvatars = reactorAvatars.map { ($0.contact, $0.rect.offsetBy(dx: shift.x, dy: shift.y)) }
        receipt?.rect.origin.x += shift.x
        receipt?.rect.origin.y += shift.y
        // Two graduated dots between the avatar's top and the cloud, the small one by the avatar.
        let avatarTop = size.height + Self.cloudLift - Self.avatarSize
        thoughtDots = [(6.0, 10.5, 4.5), (16.0, 4.0, 7.5)].map { x, y, diameter in
            let centre = isOutgoing ? size.width + Self.thoughtBridge - x : x - Self.thoughtBridge
            return CGRect(x: centre - diameter / 2, y: avatarTop + y - diameter / 2, width: diameter, height: diameter)
        }
        // The marker sits 4 before an outgoing cloud, level with its bottom.
        if failed { failedMarker = (CGRect(x: -26, y: size.height - 22, width: 22, height: 22), style.failed) }
        height = gap + size.height + Self.cloudLift + gap
    }

    /// The link preview card: an accent bar on a tint, the site in the accent over the title and the description, with
    /// a 54 pt thumbnail beside them or a wide picture under them. Before the page data arrives it holds the host and
    /// the link, one line each.
    private mutating func addLinkCard(
        _ url: URL, preview: LinkPreview?, at origin: CGPoint, width: CGFloat, ink: NSColor, accent: NSColor
    ) -> CGRect {
        let picture = preview?.imageFile == nil ? nil : preview
        let large = picture.map { $0.imageWidth >= 200 && $0.imageWidth >= $0.imageHeight * 0.9 } ?? false
        let side: CGFloat = picture != nil && !large ? 54 + 6 : 0
        let textX = origin.x + 9
        let textWidth = max(1, width - 15 - side)
        let lines: [(String, NSFont, NSColor, Int)] =
            if let preview {
                [(preview.site, Self.cardTitleFont, accent, 2)]
                    + (preview.title.map { [($0, Self.cardTitleFont, ink, 5)] } ?? [])
                    + (preview.description.map { [($0, Self.replyFont, ink, 12)] } ?? [])
            } else {
                [
                    (url.host() ?? url.absoluteString, Self.cardTitleFont, accent, 1),
                    (url.absoluteString, Self.cardTitleFont, ink, 1),
                ]
            }
        var y = origin.y + 3
        for (text, font, color, limit) in lines {
            let layout = ChatTextLayout(Self.string(text, font, color), width: textWidth, lineLimit: limit)
            parts.append(TextPart(layout: layout, origin: CGPoint(x: textX, y: y)))
            y += layout.size.height
        }
        y += 3
        var image: CGRect?
        if let picture, large {
            let imageWidth = width - 15
            let ratio = max(1, picture.imageWidth / max(1, picture.imageHeight))
            image = CGRect(x: textX, y: y + 3, width: imageWidth, height: floor(imageWidth / ratio))
            y += 3 + floor(imageWidth / ratio) + 6
        } else if picture != nil {
            image = CGRect(x: origin.x + width - 60, y: origin.y + 6, width: 54, height: 54)
            y = max(y, origin.y + 66)
        }
        let rect = CGRect(x: origin.x, y: origin.y, width: width, height: y - origin.y)
        linkCard = (rect, accent, image, preview)
        return rect
    }

    /// The cloud's text inset, its smallest size, the dots' column and how far the cloud's bottom sits above the avatar's.
    nonisolated static let cloudInset = CGSize(width: 22, height: 15)
    nonisolated static let cloudMinimum = CGSize(width: 84, height: 50)
    nonisolated static let thoughtBridge: CGFloat = 24
    nonisolated static let cloudLift: CGFloat = 20

    typealias ReactionChip = (emoji: ChatTextLayout, count: ChatTextLayout, avatars: [ContactInfo]?, size: CGSize)

    /// A reaction capsule's emoji and count, or up to three reactors' avatars in place of the count, and its size.
    private static func reactionChip(
        _ reaction: MessageReactions.Reaction, avatars: [ContactInfo]?, ink: NSColor, idle: NSColor, inverted: NSColor
    ) -> ReactionChip {
        let emoji = ChatTextLayout(string(reaction.emoji, reactionFont, ink), width: 100)
        let count = ChatTextLayout(
            string(
                avatars == nil ? BubbleFormat.compactCount(reaction.count) : "", MacTypography.body,
                reaction.isFromSelf ? inverted : idle),
            width: 100)
        if let avatars {
            let stack = reactorAvatarSize + CGFloat(avatars.count - 1) * reactorAvatarStep
            return (emoji, count, avatars, CGSize(width: 10 + 16 + 5 + stack + 4, height: 26))
        }
        return (emoji, count, nil, CGSize(width: max(34, 10 + 16 + 5 + count.size.width + 10), height: 26))
    }

    /// Adds a reaction capsule at `origin`: its fill, emoji, count or avatars, and tap target.
    @discardableResult
    private mutating func place(
        _ chip: ReactionChip, _ reaction: MessageReactions.Reaction, at origin: CGPoint, tint: NSColor,
        owner: ChatMessage? = nil
    ) -> CGRect {
        let box = CGRect(origin: origin, size: chip.size)
        panels.append((box, reaction.isFromSelf ? tint : tint.withAlphaComponent(0.15), 13))
        parts.append(
            TextPart(
                layout: chip.emoji,
                origin: CGPoint(
                    x: box.minX + 10 + floor((16 - chip.emoji.size.width) / 2), y: box.midY - chip.emoji.size.height / 2)))
        var spoken: String?
        if let avatars = chip.avatars {
            let side = Self.reactorAvatarSize
            for (index, contact) in avatars.enumerated() {
                let rect = CGRect(
                    x: box.minX + 31 + CGFloat(index) * Self.reactorAvatarStep, y: box.midY - side / 2, width: side,
                    height: side)
                reactorAvatars.append((contact, rect))
            }
            spoken = MessageReactors.spokenLabel(avatars, emoji: reaction.emoji)
        } else {
            parts.append(
                TextPart(layout: chip.count, origin: CGPoint(x: box.minX + 31, y: box.midY - chip.count.size.height / 2)))
        }
        targets.append(
            Target(
                rect: box, action: .react(reaction.isFromSelf ? nil : reaction.emoji), owner: owner,
                ownReaction: reaction.isFromSelf ? reaction.emoji : nil, reactors: spoken))
        return box
    }

    private static let nameFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let replyFont = NSFont.systemFont(ofSize: 13)
    private static let cardTitleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let reactionFont = NSFont.systemFont(ofSize: 16)

    func mediaClip(in rect: CGRect, edges: MosaicLayout.Edges) -> CGPath {
        guard mediaInset > 0 else { return CGPath(rect: rect, transform: nil) }
        let radii = BubbleCornerRadii.resolve(
            direction: isOutgoing ? .outgoing : .incoming, position: position, mainRadius: corner)
        let path = CGMutablePath()
        let corners = [
            (
                CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                edges.contains([.top, .right]) ? radii.topRight - 2 : 4
            ),
            (
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
                edges.contains([.bottom, .right]) ? radii.bottomRight - 2 : 4
            ),
            (
                CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY),
                edges.contains([.bottom, .left]) ? radii.bottomLeft - 2 : 4
            ),
            (
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                edges.contains([.top, .left]) ? radii.topLeft - 2 : 4
            ),
        ]
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        for (corner, next, radius) in corners {
            path.addArc(tangent1End: corner, tangent2End: next, radius: min(max(0, radius), rect.width / 2, rect.height / 2))
        }
        path.closeSubpath()
        return path
    }

    private static func string(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    @discardableResult
    private mutating func add(_ text: String, font: NSFont, color: NSColor, width: CGFloat, at point: CGPoint) -> ChatTextLayout {
        let layout = ChatTextLayout(Self.string(text, font, color), width: width)
        parts.append(TextPart(layout: layout, origin: point))
        return layout
    }

    private mutating func pill(_ text: String, font: NSFont = MacTypography.datePill, width: CGFloat, style: ChatRowStyle) {
        isPill = true
        fill = style.pill
        // A capsule of text + 16 by text + 6, centred in a 30 pt row; wrapped lines are centred on the widest.
        let natural = ChatTextLayout(Self.string(text, font, style.pillText), width: width).size.width
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        let string = NSAttributedString(
            string: text, attributes: [.font: font, .foregroundColor: style.pillText, .paragraphStyle: centred])
        let label = ChatTextLayout(string, width: natural)
        parts.append(TextPart(layout: label, origin: CGPoint(x: 8, y: 3)))
        size = CGSize(width: label.size.width + 16, height: label.size.height + 6)
        height = max(30, size.height + 8)
        gap = floor((height - size.height) / 2)
    }

    func origin(in rowWidth: CGFloat) -> CGPoint {
        let margin = Self.margin
        let x =
            isBar
            ? 10
            : isPill
                ? (rowWidth - size.width) / 2
                : isCloud
                    ? isOutgoing
                        ? rowWidth - margin - Self.avatarSize - Self.thoughtBridge - size.width
                        : margin + Self.avatarSize + Self.thoughtBridge
                    : isOutgoing
                        ? rowWidth - margin - size.width - (failedMarker == nil ? 0 : Self.failedColumn)
                        : isGroupColumn ? margin + Self.avatarSize : margin
        return CGPoint(x: floor(x), y: gap)
    }

    /// The drawn background: the bubble, or for the unread bar the row's width less 10 at each side.
    func backgroundSize(in rowWidth: CGFloat) -> CGSize {
        isBar
            ? CGSize(width: max(0, rowWidth - 20), height: size.height)
            : CGSize(width: size.width, height: backgroundHeight ?? size.height)
    }
}
