import CoreText
import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UIKit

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

    /// The link under `point` in plain or formatted message text laid out at `width` with the bubble body font.
    static func link(
        at point: CGPoint, in text: String, width: CGFloat,
        fontSize: CGFloat = DiguesTypography.defaultBaseSize
    ) -> URL? {
        link(
            at: point, in: MessageTextStyle.measure(MessageMarkup.inline(text), base: fontSize), width: width,
            lineSpacing: DiguesTypography.messageLineSpacing(for: .systemFont(ofSize: fontSize)))
    }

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

// MARK: - Link previews

/// The webpage block's content, read from the page's Open Graph tags on the device and kept on disk.
struct LinkPreview: Codable, Equatable, Sendable {
    let url: URL
    let site: String
    let title: String?
    var description: String? = nil
    let imageFile: String?
    let imageWidth: CGFloat
    let imageHeight: CGFloat

    var image: UIImage? {
        imageFile.flatMap {
            UIImage.downsampled(contentsOfFile: LinkPreviewStore.directory.appendingPathComponent($0).path, maxPixelSize: 900)
        }
    }
}

/// The preview fields a page declares in its `<head>`.
struct PageMetadata: Equatable, Sendable {
    var site: String?
    var title: String?
    var description: String?
    var image: URL?

    /// og: tags first, then twitter: tags, then `<title>` and `<meta name="description">`. Relative image URLs
    /// resolve against `base`; only http(s) images are kept.
    static func parse(html: String, base: URL) -> PageMetadata {
        var tags: [String: String] = [:]
        for match in html.matches(of: /<meta\b[^>]*>/.ignoresCase()) {
            var attributes: [String: String] = [:]
            for pair in match.output.matches(of: /([A-Za-z_:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/) {
                attributes[pair.output.1.lowercased()] = String(pair.output.2 ?? pair.output.3 ?? pair.output.4 ?? "")
            }
            guard let name = (attributes["property"] ?? attributes["name"])?.lowercased(),
                let content = attributes["content"].map(decodeEntities), tags[name] == nil
            else { continue }
            tags[name] = content
        }
        func first(_ names: String...) -> String? {
            names.lazy.compactMap { tags[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        }
        let pageTitle = html.firstMatch(of: /<title\b[^>]*>([\s\S]*?)<\/title>/.ignoresCase())
            .map { decodeEntities(String($0.output.1)).trimmingCharacters(in: .whitespacesAndNewlines) }
        let image = first("og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src")
            .flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
        return PageMetadata(
            site: first("og:site_name"),
            title: first("og:title", "twitter:title") ?? pageTitle.flatMap { $0.isEmpty ? nil : $0 },
            description: first("og:description", "twitter:description", "description"),
            image: image.flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil })
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "hellip": "…",
        "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "middot": "·", "copy": "©",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(/&(#[xX][0-9A-Fa-f]{1,6}|#[0-9]{1,7}|[A-Za-z]{2,8});/) { match in
            let body = match.output.1
            if body.hasPrefix("#") {
                let hex = body.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
                let value = UInt32(body.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.output.0)
            }
            return namedEntities[String(body)] ?? String(match.output.0)
        }
    }
}

@MainActor
enum LinkPreviewStore {
    nonisolated static let enabledKey = "linkPreviewsEnabled"
    /// Builds the preview of a typed link and sends its image with the text, so the receiver never fetches it; on by default.
    nonisolated static let sendEnabledKey = "linkPreviewsSentWithMessage"
    private static let hiddenKey = "hiddenLinkPreviews"
    private static let hiddenLimit = 500

    /// Messages sent with their preview removed, as "account:message", oldest first.
    static func isHidden(accountId: Int, messageId: Int, in defaults: UserDefaults) -> Bool {
        defaults.stringArray(forKey: hiddenKey)?.contains("\(accountId):\(messageId)") == true
    }

    static func setHidden(_ hide: Bool, accountId: Int, messageId: Int, in defaults: UserDefaults) {
        let entry = "\(accountId):\(messageId)"
        var hidden = defaults.stringArray(forKey: hiddenKey) ?? []
        hidden.removeAll { $0 == entry }
        // shortcut: keeps the newest 500; older messages get their preview back, raise the limit if that shows.
        if hide { hidden = Array((hidden + [entry]).suffix(hiddenLimit)) }
        defaults.set(hidden, forKey: hiddenKey)
    }
    /// New folder name: entries made by the old LinkPresentation loader have no description.
    nonisolated static let directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LinkPreviewsOG", isDirectory: true)

    /// Bytes of a page read for its `<head>`, and the largest preview image accepted.
    nonisolated static let pageLimit = 256 * 1024
    nonisolated static let imageLimit = 5 * 1024 * 1024

    private static var memory: [String: LinkPreview] = [:]
    private static let memoryLimit = 200
    /// URLs without a usable preview this session, so a dead link isn't fetched again on every cell reuse.
    private static var failed: Set<String> = []
    private static var inFlight: [String: Task<LinkPreview?, Never>] = [:]

    /// No cookies, cache or credentials: a preview request carries nothing that identifies the user.
    private nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        // A common preview-crawler UA: sites answer it with a short page whose
        // `<head>` holds the og: tags (with a browser UA, YouTube puts them ~850 KB in).
        config.httpAdditionalHeaders = ["User-Agent": "WhatsApp/2", "Accept-Language": "en"]
        return URLSession(configuration: config)
    }()

    /// Previews of received and shown messages.
    nonisolated static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// Read at every network step: no fetch may start or go on once the user turns both kinds of previews off.
    nonisolated static var canFetch: Bool {
        isEnabled || UserDefaults.standard.object(forKey: sendEnabledKey) as? Bool ?? true
    }

    /// Stops every running fetch (Privacy settings calls it when previews are turned off).
    static func cancelAll() {
        for task in inFlight.values { task.cancel() }
    }

    nonisolated static func key(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func cached(_ url: URL) -> LinkPreview? {
        let key = key(for: url)
        if let hit = memory[key] { return hit }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(key + ".json")),
            let preview = try? JSONDecoder().decode(LinkPreview.self, from: data)
        else { return nil }
        remember(preview, key: key)
        return preview
    }

    private static func remember(_ preview: LinkPreview, key: String) {
        // shortcut: drops an arbitrary entry when full; the JSON on disk brings it back.
        if memory.count >= memoryLimit, memory[key] == nil, let other = memory.keys.first { memory[other] = nil }
        memory[key] = preview
    }

    static func load(_ url: URL) async -> LinkPreview? {
        if let hit = cached(url) { return hit }
        let key = key(for: url)
        guard canFetch, isWeb(url), !failed.contains(key) else { return nil }
        if let running = inFlight[key] { return await running.value }
        let task = Task<LinkPreview?, Never> { await build(url, key: key) }
        inFlight[key] = task
        let preview = await task.value
        inFlight[key] = nil
        if let preview {
            remember(preview, key: key)
        } else if !task.isCancelled {
            failed.insert(key)
        }
        return preview
    }

    /// Fetching, parsing, image encoding and disk writes, off the main actor.
    @concurrent private nonisolated static func build(_ url: URL, key: String) async -> LinkPreview? {
        guard let (page, finalURL) = await fetch(url, limit: pageLimit, accepting: { $0.contains("html") }),
            canFetch, !Task.isCancelled
        else { return nil }
        // shortcut: decodes UTF-8, else Latin-1; pages in other declared charsets may show mojibake.
        let html = String(data: page, encoding: .utf8) ?? String(data: page, encoding: .isoLatin1) ?? ""
        let metadata = PageMetadata.parse(html: html, base: finalURL)
        var imageFile: String?
        var size = CGSize.zero
        if let imageURL = metadata.image, canFetch,
            let (data, _) = await fetch(imageURL, limit: imageLimit, accepting: { $0.hasPrefix("image/") }, whole: true),
            canFetch, !Task.isCancelled, let image = downsampled(data), let jpeg = image.jpegData(compressionQuality: 0.8)
        {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if (try? jpeg.write(to: directory.appendingPathComponent(key + ".jpg"))) != nil {
                imageFile = key + ".jpg"
                size = image.size
            }
        }
        guard metadata.title != nil || metadata.description != nil || imageFile != nil else { return nil }
        var host = finalURL.host() ?? url.absoluteString
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let preview = LinkPreview(
            url: url, site: metadata.site ?? host, title: metadata.title,
            description: metadata.description, imageFile: imageFile,
            imageWidth: size.width, imageHeight: size.height)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Atomic: `cached` may read the file from the main actor while it is written.
        try? JSONEncoder().encode(preview).write(to: directory.appendingPathComponent(key + ".json"), options: .atomic)
        return preview
    }

    private nonisolated static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased()) }

    /// GETs at most `limit` bytes. A page stops at `</head>`; with `whole`, a body over the limit is dropped.
    private nonisolated static func fetch(
        _ url: URL, limit: Int, accepting: (String) -> Bool,
        whole: Bool = false
    ) async -> (Data, URL)? {
        guard canFetch, isWeb(url) else { return nil }
        let task = session.dataTask(with: url)
        let body = PreviewBody()
        task.delegate = body
        // Every early exit stops the download.
        defer { task.cancel() }
        /// The response's final URL, if the response is one to read.
        func accepted() -> URL? {
            guard let http = task.response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                let finalURL = http.url, isWeb(finalURL), accepting(http.mimeType?.lowercased() ?? ""),
                !whole || http.expectedContentLength <= limit
            else { return nil }
            return finalURL
        }
        task.resume()
        do {
            var data = Data()
            for try await chunk in body.chunks {
                guard accepted() != nil else { return nil }
                let scanned = data.count
                data.append(chunk)
                // The tags are in the head; stop there instead of downloading the page.
                if !whole, let end = (scanned..<data.count).first(where: { closesHead(data, at: $0) }), end < limit {
                    data.removeSubrange((end + 1)...)
                    break
                }
                if data.count >= limit {
                    if whole { return nil }
                    data.removeSubrange(limit...)
                    break
                }
            }
            guard canFetch, !Task.isCancelled, let finalURL = accepted() else { return nil }
            return (data, finalURL)
        } catch {
            return nil
        }
    }

    /// Whether `</head>`, in any case, ends at `index`.
    private nonisolated static func closesHead(_ data: Data, at index: Int) -> Bool {
        index >= 6 && data[index] == UInt8(ascii: ">")
            && data[(index - 6)...index].elementsEqual("</head>".utf8, by: { $0 | 0x20 == $1 | 0x20 })
    }

    /// Decodes at most 1000 px on the long side, so a huge image can't blow up memory.
    private nonisolated static func downsampled(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1000,
                ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A data task's body as chunks (`URLSession.AsyncBytes` only hands out single bytes).
private final class PreviewBody: NSObject, URLSessionDataDelegate {
    let chunks: AsyncThrowingStream<Data, any Error>
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation

    override init() {
        (chunks, continuation) = AsyncThrowingStream.makeStream()
        super.init()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        continuation.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        continuation.finish(throwing: error)
    }
}

/// Link preview block: the inline block background, 9pt / 6pt content insets, site name (accent) and title in
/// 14pt semibold, the description in 14pt regular, a wide image above the text or a 54pt thumbnail beside it.
struct LinkPreviewBlock: View {
    let preview: LinkPreview
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.openURL) private var openURL

    private var accent: Color { isOutgoing ? theme.bubbles.outgoingAccentText : theme.bubbles.incomingAccentText }
    private var text: Color { isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText }
    /// Wide og:images go under the text; small ones (icons, square logos) go beside it.
    private var isLargeImage: Bool { preview.imageWidth >= 200 && preview.imageWidth >= preview.imageHeight * 0.9 }

    var body: some View {
        // Text 3pt from the top and bottom; a small image 6pt in (66pt minimum height); a large image under the
        // text, 6pt from it and from the bottom.
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(preview.site).font(DiguesTypography.replyAuthor).foregroundStyle(accent).lineLimit(2)
                    if let title = preview.title {
                        Text(title).font(DiguesTypography.replyAuthor).foregroundStyle(text).lineLimit(5)
                    }
                    if let description = preview.description {
                        Text(description).font(DiguesTypography.replySnippet).foregroundStyle(text).lineLimit(12)
                    }
                }
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !isLargeImage, let image = preview.image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(.vertical, 6)
                }
            }
            if isLargeImage, let image = preview.image {
                Color.clear
                    .aspectRatio(max(1, preview.imageWidth / max(1, preview.imageHeight)), contentMode: .fit)
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(.top, 3)
                    .padding(.bottom, 6)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 6)
        .background(InlineBlockBackground(color: accent))
        .contentShape(Rectangle())
        .onTapGesture { openURL(preview.url) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
    }
}
