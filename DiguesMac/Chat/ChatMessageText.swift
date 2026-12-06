import AppKit

enum ChatTextTarget {
    case link(URL)
    case reveal
}

@MainActor
enum ChatMessageText {
    nonisolated static let spoiler = NSAttributedString.Key("DiguesSpoiler")
    /// Space between a list marker and its text.
    private static let markerGap: CGFloat = 6

    /// The message as one text (what a selection copies: tabs between table cells, nothing for a divider, as
    /// `MessageMarkup.plainText`) and the blocks that say how to lay it out.
    static func format(_ text: String, font: NSFont, ink: NSColor, accent: NSColor, revealed: Bool, query: String, selected: Bool)
        -> (text: NSAttributedString, blocks: [ChatTextLayout.Block])
    {
        let result = NSMutableAttributedString()
        var blocks: [ChatTextLayout.Block] = []
        var textStart: Int?
        func closeText() {
            if let start = textStart { blocks.append(.text(NSRange(location: start, length: result.length - start))) }
            textStart = nil
        }
        let newline = NSAttributedString(string: "\n", attributes: [.font: font])
        let styled = { (inline: MessageMarkup.Inline, weight: NSFont.Weight) in
            inlineText(inline, font: font, weight: weight, ink: ink, accent: accent, revealed: revealed)
        }
        for (index, block) in MessageMarkup.format(text).blocks.enumerated() {
            if case .table = block { closeText() } else if case .divider = block { closeText() }
            if index > 0 { result.append(newline) }
            switch block {
            case .table, .divider: break
            default: textStart = textStart ?? result.length
            }
            switch block {
            case .paragraph(let inline): result.append(styled(inline, .regular))
            case .quote(let inline):
                result.append(NSAttributedString(string: "▏", attributes: [.font: font, .foregroundColor: accent]))
                result.append(styled(inline, .regular))
            case .code(_, let code, _): result.append(codeText(code, font: font, ink: ink))
            case .list(let items): result.append(list(items, font: font, ink: ink, styled: { styled($0, .regular) }))
            case .divider: blocks.append(.divider(result.length))
            case .table(let table):
                var rows: [[NSRange]] = []
                for (number, row) in ([table.header] + table.rows).enumerated() {
                    if number > 0 { result.append(newline) }
                    var cells: [NSRange] = []
                    for (column, cell) in row.enumerated() {
                        if column > 0 { result.append(NSAttributedString(string: "\t", attributes: [.font: font])) }
                        let start = result.length
                        result.append(styled(cell, number == 0 ? .semibold : .regular))
                        cells.append(NSRange(location: start, length: result.length - start))
                    }
                    rows.append(cells)
                }
                blocks.append(.table(rows: rows, alignments: table.alignments))
            }
        }
        closeText()
        if !query.isEmpty {
            let string = result.string as NSString
            var start = 0
            while start < string.length {
                let match = string.range(
                    of: query, options: [.caseInsensitive, .diacriticInsensitive],
                    range: NSRange(location: start, length: string.length - start))
                guard match.location != NSNotFound, match.length > 0 else { break }
                result.enumerateAttribute(spoiler, in: match) { hidden, visible, _ in
                    guard hidden == nil else { return }
                    let highlight = selected ? NSColor.systemOrange : NSColor.systemYellow.withAlphaComponent(0.48)
                    result.addAttribute(.backgroundColor, value: highlight, range: visible)
                    if selected { result.addAttribute(.foregroundColor, value: NSColor.black, range: visible) }
                }
                start = NSMaxRange(match)
            }
        }
        return (result, blocks)
    }

    private static func inlineText(
        _ inline: MessageMarkup.Inline, font: NSFont, weight: NSFont.Weight, ink: NSColor, accent: NSColor, revealed: Bool
    ) -> NSAttributedString {
        let base = weight == .regular ? font : NSFont.systemFont(ofSize: font.pointSize, weight: weight)
        let part = NSMutableAttributedString(string: inline.text, attributes: [.font: base, .foregroundColor: ink])
        for run in inline.runs {
            let style = run.style
            let code = style.contains(.code)
            let bold = style.contains(.bold) || !style.isDisjoint(with: .headings) || weight != .regular
            let size = font.pointSize + (style.contains(.heading1) ? 3 : style.contains(.heading2) ? 2 : 0)
            var face =
                code
                ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
                : NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            if style.contains(.italic) { face = NSFontManager.shared.convert(face, toHaveTrait: .italicFontMask) }
            part.addAttribute(.font, value: face, range: run.range)
            if style.contains(.strike) { part.addAttribute(.strikethroughStyle, value: 1, range: run.range) }
            if style.contains(.spoiler), !revealed {
                part.addAttributes(
                    [
                        .foregroundColor: NSColor.clear, .backgroundColor: ink.withAlphaComponent(0.35),
                        spoiler: true,
                    ], range: run.range)
            } else if code {
                let value = (inline.text as NSString).substring(with: run.range)
                if let url = MessageTextAction.url(copying: value) {
                    part.addAttribute(.link, value: url, range: run.range)
                }
            } else if let url = run.link, MessageLinks.isAllowedExternal(url) {
                let target = run.hidesURL ? MessageTextAction.url(confirming: url) : url
                if let target {
                    part.addAttributes([.link: target, .foregroundColor: accent, .underlineStyle: 1], range: run.range)
                }
            }
        }
        return part
    }

    /// One paragraph per item, written as `MessageMarkup.listText(indented: true)`. Markers end at the right edge of a
    /// gutter as wide as the level's widest marker, so 9. and 10. line up; wrapped lines align with the item's text.
    private static func list(
        _ items: [MessageMarkup.ListItem], font: NSFont, ink: NSColor, styled: (MessageMarkup.Inline) -> NSAttributedString
    ) -> NSAttributedString {
        func width(_ string: String) -> CGFloat {
            ChatTextLayout.width(NSAttributedString(string: string, attributes: [.font: font]))
        }
        let markers = items.map { String($0.marker.prefix.dropLast()) }
        let ends = listMarkerEnds(
            gutters: (0...3).map { level in
                items.indices.filter { items[$0].level == level }.map { width(markers[$0]) }.max() ?? width("•")
            }, gap: markerGap)
        let space = width(" ")
        let result = NSMutableAttributedString()
        for (index, item) in items.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
            let level = min(max(item.level, 0), 3)
            let lead = String(repeating: "  ", count: item.level) + markers[index]
            let paragraph = NSMutableParagraphStyle()
            paragraph.firstLineHeadIndent = max(0, ends[level] - width(lead))
            paragraph.headIndent = ends[level] + markerGap
            let line = NSMutableAttributedString(string: lead + " ", attributes: [.font: font, .foregroundColor: ink])
            // The space stays in copied text; its kerning moves the item text to the gutter's edge.
            line.addAttribute(.kern, value: markerGap - space, range: NSRange(location: line.length - 1, length: 1))
            line.append(styled(item.content))
            line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
            result.append(line)
        }
        return result
    }

    /// Where each level's markers end: a level's text starts `gap` after its markers, and the next level's gutter there.
    nonisolated static func listMarkerEnds(gutters: [CGFloat], gap: CGFloat) -> [CGFloat] {
        var start: CGFloat = 0
        return gutters.map { gutter in
            defer { start += gutter + gap }
            return start + gutter
        }
    }

    private static func codeText(_ code: String, font: NSFont, ink: NSColor) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular),
            .foregroundColor: ink, .backgroundColor: ink.withAlphaComponent(0.07),
        ]
        if let url = MessageTextAction.url(copying: code) { attributes[.link] = url }
        return NSAttributedString(string: code, attributes: attributes)
    }
}
