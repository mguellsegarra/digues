import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The webpage block's content, read from the page's Open Graph tags on the device and kept on disk.
struct LinkPreview: Codable, Equatable, Sendable {
    let url: URL
    let site: String
    let title: String?
    var description: String? = nil
    let imageFile: String?
    let imageWidth: CGFloat
    let imageHeight: CGFloat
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

    /// Drops the entries of a removed profile.
    static func forget(accountId: Int, in defaults: UserDefaults) {
        guard let hidden = defaults.stringArray(forKey: hiddenKey) else { return }
        defaults.set(hidden.filter { !$0.hasPrefix("\(accountId):") }, forKey: hiddenKey)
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
        setPreviewHeaders(config)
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

    static func warm(_ url: URL) -> LinkPreview? { memory[key(for: url)] }
    static func isWarm(_ url: URL) -> Bool { warm(url) != nil }

    static func cached(_ url: URL) -> LinkPreview? {
        let key = key(for: url)
        if let hit = memory[key] { return hit }
        guard let preview = readCached(key) else { return nil }
        remember(preview, key: key)
        return preview
    }

    private nonisolated static func readCached(_ key: String) -> LinkPreview? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(key + ".json")),
            let preview = try? JSONDecoder().decode(LinkPreview.self, from: data)
        else { return nil }
        return preview
    }

    private static func remember(_ preview: LinkPreview, key: String) {
        // shortcut: drops an arbitrary entry when full; the JSON on disk brings it back.
        if memory.count >= memoryLimit, memory[key] == nil, let other = memory.keys.first { memory[other] = nil }
        memory[key] = preview
    }

    static func load(_ url: URL) async -> LinkPreview? {
        let key = key(for: url)
        if let hit = memory[key] { return hit }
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
        if let hit = readCached(key) { return hit }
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
            canFetch, !Task.isCancelled, let image = downsampled(data), let jpeg = jpegData(image)
        {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if (try? jpeg.write(to: directory.appendingPathComponent(key + ".jpg"))) != nil {
                imageFile = key + ".jpg"
                size = CGSize(width: image.width, height: image.height)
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
    private nonisolated static func jpegData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private nonisolated static func downsampled(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1000,
                ] as CFDictionary)
        else { return nil }
        return image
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
