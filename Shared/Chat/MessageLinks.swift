import CoreText
import Foundation

/// Links, e-mail addresses and phone numbers in message text, as text entities.
enum MessageLinks {
    private static let detector = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
            | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)

    struct Match: Equatable {
        let range: NSRange
        let url: URL
    }

    /// A bare host name like `mulassa.cat`, with an optional path; the system detector only knows a few TLDs.
    private static let bareDomain = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_@./:-])(?:[\p{L}\p{N}](?:[\p{L}\p{N}-]{0,61}[\p{L}\p{N}])?\.)+([a-z]{2,12})"#
            + #"(?:/(?:[^\s<>"]*[^\s<>".,;:!?)\]'])?)?(?!\.?[\p{L}\p{N}_@-])"#,
        options: .caseInsensitive)

    /// Two-letter country codes plus common generic TLDs, so `file.txt` or `v1.2` stay plain text.
    private static let bareDomainTLDs: Set<String> = [
        "com", "org", "net", "edu", "gov", "info", "biz", "pro", "app", "dev", "chat", "cat", "eus", "gal",
        "social", "online", "site", "xyz", "blog", "shop", "page", "email", "tech", "cloud", "art", "studio",
    ]
    /// Country codes that are more often file extensions in chat.
    private static let fileExtensionTLDs: Set<String> = ["py", "sh", "rs", "md", "js", "ts", "go", "cs", "pl", "so"]

    static func matches(in text: String) -> [Match] {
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

    /// `/commands` in a bot chat's text: a slash at a word start, then a letter and up to 31 letters, digits or `_`.
    static func botCommands(in text: String) -> [NSRange] {
        commandPattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    private nonisolated static let commandPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_/])/[A-Za-z][A-Za-z0-9_]{0,31}(?![\p{L}\p{N}_/@.])"#)

    /// A bot command (`/open …`) must go out as plain text: bots ignore messages that carry a picture.
    static func isBotCommand(_ text: String) -> Bool { text.drop(while: \.isWhitespace).first == "/" }

    /// The `.link` under `point` in `text` as drawn: CoreText lines stacked with SwiftUI's extra `lineSpacing`.
    static func link(at point: CGPoint, in text: NSAttributedString, width: CGFloat, lineSpacing: CGFloat) -> URL? {
        guard width > 0, text.length > 0 else { return nil }
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(
            setter, CFRange(),
            CGPath(
                rect: CGRect(x: 0, y: 0, width: width + 1, height: 100_000),
                transform: nil), nil)
        var top: CGFloat = 0
        for line in CTFrameGetLines(frame) as? [CTLine] ?? [] {
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let height = ascent + descent + leading
            defer { top += height + lineSpacing }
            guard point.y >= top, point.y < top + height else { continue }
            let range = CTLineGetStringRange(line)
            var position = CTLineGetStringIndexForPosition(line, CGPoint(x: point.x, y: 0))
            // The index is the caret nearest the point; step back when the point is on the left half of a glyph.
            if position > range.location, CTLineGetOffsetForStringIndex(line, position, nil) > point.x { position -= 1 }
            guard position >= 0, position < text.length else { return nil }
            return text.attribute(.link, at: position, effectiveRange: nil) as? URL
        }
        return nil
    }
}
