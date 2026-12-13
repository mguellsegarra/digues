import CoreText
import Foundation

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

/// Links, e-mail addresses and phone numbers in message text, as text entities.
enum MessageLinks {
    private nonisolated static let detector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
            | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)

    struct Match: Equatable, Sendable {
        let range: NSRange
        let url: URL
    }

    /// A bare host name like `mulassa.cat`, with an optional path; the system detector only knows a few TLDs.
    private nonisolated static let bareDomain = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_@./:-])(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]{0,61}[\p{L}\p{N}])?\.)+([a-z]{2,12})"#
            + #"(?:/(?:[^\s<>"]*[^\s<>".,;:!?)\]'])?)?(?!\.?[\p{L}\p{N}_@-])"#,
        options: .caseInsensitive)

    /// Two-letter country codes plus common generic TLDs, so `file.txt` or `v1.2` stay plain text.
    private nonisolated static let bareDomainTLDs: Set<String> = [
        "com", "org", "net", "edu", "gov", "info", "biz", "pro", "app", "dev", "chat", "cat", "eus", "gal",
        "social", "online", "site", "xyz", "blog", "shop", "page", "email", "tech", "cloud", "art", "studio",
    ]
    /// Country codes that are more often file extensions in chat.
    private nonisolated static let fileExtensionTLDs: Set<String> = ["py", "sh", "rs", "md", "js", "ts", "go", "cs", "pl", "so"]

    nonisolated static func matches(in text: String) -> [Match] {
        guard let detector, !text.isEmpty else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        var found: [Match] = detector.matches(in: text, range: whole).compactMap { result in
            if let url = result.url { return Match(range: result.range, url: url) }
            if let phone = result.phoneNumber,
                let url = URL(string: "tel:" + phone.filter { $0.isNumber || $0 == "+" })
            {
                return Match(range: result.range, url: url)
            }
            return nil
        }
        let source = text as NSString
        for result in bareDomain?.matches(in: text, range: whole) ?? [] {
            let tld = source.substring(with: result.range(at: 1)).lowercased()
            guard tld.count == 2 ? !fileExtensionTLDs.contains(tld) : bareDomainTLDs.contains(tld),
                !found.contains(where: { NSIntersectionRange($0.range, result.range).length > 0 }),
                let url = URL(string: "https://" + source.substring(with: result.range))
            else { continue }
            found.append(Match(range: result.range, url: url))
        }
        return found.sorted { $0.range.location < $1.range.location }
    }

    /// The only schemes Digues hands on outside its own deep links; anything else (javascript:, file:, other
    /// apps' schemes) is dropped.
    static func isAllowedExternal(_ url: URL) -> Bool {
        ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased())
    }

    /// Plain text (a bio) with its links tappable in a SwiftUI `Text`.
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for match in matches(in: text) where isAllowedExternal(match.url) {
            guard let range = Range(match.range, in: text), let linked = Range(range, in: result) else { continue }
            result[linked].link = match.url
        }
        return result
    }

    /// Web links in text, for the peer-info links pane.
    static func webURLs(in text: String) -> [URL] {
        matches(in: text).map(\.url).filter { ["http", "https"].contains($0.scheme?.lowercased()) }
    }

    /// The first web link, the one the preview is built for; links inside code don't count.
    static func firstWebURL(in text: String) -> URL? {
        MessageMarkup.format(text).links.first { ["http", "https"].contains($0.scheme?.lowercased()) }
    }

    /// A bot command (`/open …`) must go out as plain text: bots ignore messages that carry a picture.
    static func isBotCommand(_ text: String) -> Bool { text.drop(while: \.isWhitespace).first == "/" }

    /// The `.link` under `point` in `text` as drawn: SwiftUI's lines stacked with its extra `lineSpacing`.
    static func link(at point: CGPoint, in text: NSAttributedString, width: CGFloat, lineSpacing: CGFloat) -> URL? {
        var top: CGFloat = 0
        var start = 0
        for line in TextLines.lines(text, width: width + 1) {
            defer { start += CTLineGetStringRange(line).length }
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let height = ascent + descent + leading
            defer { top += height + lineSpacing }
            guard point.y >= top, point.y < top + height else { continue }
            var position = CTLineGetStringIndexForPosition(line, CGPoint(x: point.x, y: 0))
            // The index is the caret nearest the point; step back when the point is on the left half of a glyph.
            if position > 0, CTLineGetOffsetForStringIndex(line, position, nil) > point.x { position -= 1 }
            guard position >= 0, start + position < text.length else { return nil }
            return text.attribute(.link, at: start + position, effectiveRange: nil) as? URL
        }
        return nil
    }
}

/// Lines as SwiftUI `Text` breaks them: TextKit with the standard strategy carries a word down rather than leave one
/// alone on the last line, which CoreText alone doesn't do.
enum TextLines {
    nonisolated static func lines(_ text: NSAttributedString, width: CGFloat) -> [CTLine] {
        guard text.length > 0, width > 0 else { return [] }
        let styled = NSMutableAttributedString(attributedString: text)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakStrategy = .standard
        styled.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: styled.length))
        let storage = NSTextStorage(attributedString: styled)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: 100_000))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        var ranges: [NSRange] = []
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, glyphs, _ in
            ranges.append(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        }
        // One line each, with the text's own attributes, so its metrics and string indices are those of the text.
        return ranges.map { CTLineCreateWithAttributedString(text.attributedSubstring(from: $0)) }
    }
}
