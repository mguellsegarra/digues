import AppKit

enum ChatTextTarget {
    case link(URL)
    case reveal
}

@MainActor
enum ChatMessageText {
    nonisolated static let spoiler = NSAttributedString.Key("DiguesSpoiler")

    static func format(_ text: String, font: NSFont, ink: NSColor, accent: NSColor, revealed: Bool, query: String, selected: Bool)
        -> NSAttributedString
    {
        let result = NSMutableAttributedString()
        for block in MessageMarkup.format(text).blocks {
            if result.length > 0 { result.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
            switch block {
            case .paragraph(let inline), .quote(let inline):
                let part = NSMutableAttributedString(string: inline.text, attributes: [.font: font, .foregroundColor: ink])
                if case .quote = block {
                    result.append(NSAttributedString(string: "▏", attributes: [.font: font, .foregroundColor: accent]))
                }
                for run in inline.runs {
                    let style = run.style
                    let code = style.contains(.code)
                    let bold = style.contains(.bold) || !style.isDisjoint(with: .headings)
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
                result.append(part)
            case .code(_, let code, _):
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular),
                    .foregroundColor: ink, .backgroundColor: ink.withAlphaComponent(0.07),
                ]
                if let url = MessageTextAction.url(copying: code) { attributes[.link] = url }
                result.append(NSAttributedString(string: code, attributes: attributes))
            }
        }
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
        return result
    }
}
