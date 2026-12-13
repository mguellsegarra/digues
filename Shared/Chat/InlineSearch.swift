import Foundation

/// `@gif query` or `@pic query` at the start of the composer text: the query runs as you type and a tapped result is
/// sent in place of the text.
struct InlineQuery: Equatable, Sendable {
    enum Kind: String, Sendable, CaseIterable {
        case gif, pic

        var title: LocalizedStringResource {
            switch self {
            case .gif: "GIF Search"
            case .pic: "Image Search"
            }
        }
    }

    let kind: Kind
    let query: String

    /// "@", the name, then a space; everything after the first space is the query, as typed.
    nonisolated static func parse(_ text: String) -> InlineQuery? {
        guard text.hasPrefix("@"), let space = text.firstIndex(of: " "),
            let kind = Kind(rawValue: text[text.index(after: text.startIndex)..<space].lowercased())
        else { return nil }
        return InlineQuery(kind: kind, query: String(text[text.index(after: space)...]))
    }

    /// `@`, `@g`, `@gi`, `@gif` with no space yet: the searches whose name starts with what is typed.
    nonisolated static func suggestions(for text: String) -> [Kind] {
        guard text.hasPrefix("@"), !text.contains(where: \.isWhitespace) else { return [] }
        let typed = text.dropFirst().lowercased()
        return Kind.allCases.filter { $0.rawValue.hasPrefix(typed) }
    }
}

/// What `@` offers: an inline search, or a group member to mention; `/` offers a bot's commands.
enum ComposerSuggestion: Hashable, Identifiable {
    case search(InlineQuery.Kind)
    case member(MentionRoster.Member)
    case command(BotCommand)

    var id: String {
        switch self {
        case .search(let kind): "search-\(kind.rawValue)"
        case .member(let member): "member-\(member.id)"
        case .command(let command): "command-\(command.name.lowercased())"
        }
    }
}

struct InlineResult: Identifiable, Hashable, Sendable {
    let id: String
    /// Small rendition shown in the strip.
    let preview: URL
    /// The file that is sent.
    let file: URL
    /// Preview aspect; zero when the provider doesn't say.
    let size: CGSize
    /// A tiny JPEG shown blurred until the preview loads (KLIPY only).
    var placeholder: Data? = nil
}

struct InlinePage: Sendable {
    let results: [InlineResult]
    /// The page to ask for next, nil at the end.
    let next: Int?
}

/// GIFs come from KLIPY or GIPHY: a key typed in Stickers and Emoji settings wins over the built-in ones (Digues.xcconfig), KLIPY
/// before GIPHY. Pictures come from Openverse, which needs no key. Requests go straight from the device, as the providers require.
enum InlineSearch {
    enum Provider: Equatable {
        case klipy(String), giphy(String), openverse
    }

    nonisolated static func provider(for kind: InlineQuery.Kind) -> Provider? {
        switch kind {
        case .pic: return .openverse
        case .gif:
            func key(_ value: Any?) -> String? {
                (value as? String)?.trimmingCharacters(in: .whitespaces).nilIfEmpty
            }
            if let klipy = key(PrivacyPreferences.klipyKey()) { return .klipy(klipy) }
            if let giphy = key(PrivacyPreferences.giphyKey()) { return .giphy(giphy) }
            if let klipy = key(Bundle.main.object(forInfoDictionaryKey: "KlipyAPIKey")) { return .klipy(klipy) }
            if let giphy = key(Bundle.main.object(forInfoDictionaryKey: "GiphyAPIKey")) { return .giphy(giphy) }
            return nil
        }
    }

    /// Shown after `@gif ` while the query is empty, like a bot's placeholder. KLIPY requires its own wording.
    static func placeholder(for kind: InlineQuery.Kind) -> String {
        switch provider(for: kind) {
        case .klipy: String(localized: "Search KLIPY")
        case .giphy: String(localized: "Search GIPHY")
        case .openverse: String(localized: "Search Openverse")
        case nil: String(localized: "Add a GIF search key in Settings → Stickers and Emoji")
        }
    }

    /// No cookies, cache or credentials, as for link previews.
    private nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private static let pageSize = 24
    /// Largest file sent; bigger results fail instead of filling the outbox.
    nonisolated static let fileLimit = 15 * 1024 * 1024

    /// GIPHY pages by offset, the others by page number.
    nonisolated static func firstPage(for kind: InlineQuery.Kind) -> Int {
        if case .giphy = provider(for: kind) { 0 } else { 1 }
    }

    /// One page of results. An empty GIF query lists trending GIFs; an empty picture query lists nothing.
    @concurrent nonisolated static func search(_ query: InlineQuery, page: Int) async throws -> InlinePage {
        let text = query.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let provider = provider(for: query.kind) else { return InlinePage(results: [], next: nil) }
        switch provider {
        case .klipy(let key): return try await klipy(key: key, query: text, page: page)
        case .giphy(let key): return try await giphy(key: key, query: text, page: page)
        case .openverse:
            if text.isEmpty { return InlinePage(results: [], next: nil) }
            return try await openverse(query: text, page: page)
        }
    }

    /// Downloads what a result sends, at most `fileLimit` bytes; the caller deletes the file.
    @concurrent nonisolated static func download(_ result: InlineResult) async throws -> URL {
        let (data, http) = try await fetch(result.file, limit: fileLimit)
        guard http.mimeType?.lowercased().hasPrefix("image/") == true else { throw URLError(.badServerResponse) }
        let ext = http.mimeType?.split(separator: "/").last.map(String.init) ?? result.file.pathExtension
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
        try data.write(to: url)
        return url
    }

    /// Bytes of a preview, for the strip.
    @concurrent nonisolated static func previewData(_ url: URL) async throws -> Data {
        try await fetch(url, limit: 4 * 1024 * 1024).0
    }

    /// A 2xx body of at most `limit` bytes; a larger one stops downloading as soon as it passes the limit.
    /// Result URLs come from the provider: like link previews, only public https hosts, redirects included.
    private nonisolated static func fetch(_ url: URL, limit: Int) async throws -> (Data, HTTPURLResponse) {
        guard LinkPreviewStore.isFetchable(url), LinkPreviewStore.resolvesPublicly(url) else { throw URLError(.badURL) }
        let (bytes, response) = try await session.bytes(from: url, delegate: PublicRedirects())
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        guard http.expectedContentLength <= limit else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        data.reserveCapacity(max(0, Int(http.expectedContentLength)))
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw URLError(.dataLengthExceedsMaximum) }
        }
        return (data, http)
    }

    // MARK: Providers

    private nonisolated static func get(_ base: String, _ items: [URLQueryItem]) async throws -> Data {
        guard var components = URLComponents(string: base) else { throw URLError(.badURL) }
        components.queryItems = items
        guard let url = components.url else { throw URLError(.badURL) }
        return try await fetch(url, limit: 2 * 1024 * 1024).0
    }

    private nonisolated static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private nonisolated static var region: String? { Locale.current.region?.identifier.lowercased() }

    private struct Rendition: Decodable {
        let url: URL?
        let width: Double?
        let height: Double?
    }

    private struct KlipyResponse: Decodable {
        struct Page: Decodable {
            let data: [Item]
            let hasNext: Bool?
        }
        struct Item: Decodable {
            let id: Int?
            let slug: String?
            let file: [String: [String: Rendition]]?
            let blurPreview: String?
        }
        let data: Page?
    }

    nonisolated static func klipy(key: String, query: String, page: Int) async throws -> InlinePage {
        let path = query.isEmpty ? "trending" : "search"
        var items = [
            URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "per_page", value: String(pageSize)),
            URLQueryItem(name: "content_filter", value: "medium"), URLQueryItem(name: "format_filter", value: "gif"),
        ]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let region { items.append(URLQueryItem(name: "locale", value: region)) }
        let data = try await get("https://api.klipy.com/api/v1/\(pathSegment(key))/gifs/\(path)", items)
        return parseKlipy(data, page: page)
    }

    /// The key as one path segment: `/`, `?`, `#` and dots are encoded, so it can't reach another path.
    nonisolated static func pathSegment(_ key: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_~")
        return key.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    nonisolated static func parseKlipy(_ data: Data, page: Int) -> InlinePage {
        guard let response = try? decoder.decode(KlipyResponse.self, from: data), let body = response.data else {
            return InlinePage(results: [], next: nil)
        }
        // Ads (when enabled in the partner panel) have no `file` and are skipped.
        let results: [InlineResult] = body.data.compactMap { item in
            guard let id = item.slug ?? item.id.map(String.init),
                let preview = item.file?["sm"]?["gif"] ?? item.file?["md"]?["gif"], let previewURL = preview.url,
                let file = (item.file?["md"]?["gif"] ?? item.file?["hd"]?["gif"])?.url
            else { return nil }
            // `data:image/jpeg;base64,…`
            let placeholder = item.blurPreview?.split(separator: ",", maxSplits: 1).last.flatMap {
                Data(base64Encoded: String($0))
            }
            return InlineResult(
                id: id, preview: previewURL, file: file,
                size: CGSize(width: preview.width ?? 0, height: preview.height ?? 0), placeholder: placeholder)
        }
        return InlinePage(results: results, next: body.hasNext == true ? page + 1 : nil)
    }

    private struct GiphyResponse: Decodable {
        struct Item: Decodable {
            struct Images: Decodable {
                let fixedHeight: GiphyRendition?
                let downsizedMedium: GiphyRendition?
            }
            let id: String
            let images: Images
        }
        struct GiphyRendition: Decodable {
            let url: URL?
            let width: String?
            let height: String?
        }
        struct Pagination: Decodable {
            let totalCount: Int?
            let count: Int?
            let offset: Int?
        }
        let data: [Item]
        let pagination: Pagination?
    }

    /// GIPHY pages by offset; `page` is the offset here.
    nonisolated static func giphy(key: String, query: String, page offset: Int) async throws -> InlinePage {
        var items = [
            URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "limit", value: String(pageSize)),
            URLQueryItem(name: "offset", value: String(offset)), URLQueryItem(name: "rating", value: "pg-13"),
            URLQueryItem(name: "bundle", value: "messaging_non_clips"),
        ]
        if !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: String(query.prefix(50))))
            if let language = Locale.current.language.languageCode?.identifier {
                items.append(URLQueryItem(name: "lang", value: language))
            }
        }
        let data = try await get("https://api.giphy.com/v1/gifs/\(query.isEmpty ? "trending" : "search")", items)
        return parseGiphy(data, offset: offset)
    }

    nonisolated static func parseGiphy(_ data: Data, offset: Int) -> InlinePage {
        guard let response = try? decoder.decode(GiphyResponse.self, from: data) else {
            return InlinePage(results: [], next: nil)
        }
        let results: [InlineResult] = response.data.compactMap { item in
            guard let preview = item.images.fixedHeight, let previewURL = preview.url,
                let file = item.images.downsizedMedium?.url ?? preview.url
            else { return nil }
            return InlineResult(
                id: item.id, preview: previewURL, file: file,
                size: CGSize(
                    width: preview.width.flatMap(Double.init) ?? 0, height: preview.height.flatMap(Double.init) ?? 0))
        }
        let end = (response.pagination?.offset ?? offset) + (response.pagination?.count ?? response.data.count)
        let more = !response.data.isEmpty && end < (response.pagination?.totalCount ?? 0) && end < 5000
        return InlinePage(results: results, next: more ? end : nil)
    }

    private struct OpenverseResponse: Decodable {
        struct Item: Decodable {
            let id: String
            let thumbnail: URL?
            let width: Double?
            let height: Double?
        }
        let results: [Item]
        let pageCount: Int?
    }

    nonisolated static func openverse(query: String, page: Int) async throws -> InlinePage {
        let data = try await get(
            "https://api.openverse.org/v1/images/",
            [
                URLQueryItem(name: "q", value: query), URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "page_size", value: "20"),
            ])
        return parseOpenverse(data, page: page)
    }

    nonisolated static func parseOpenverse(_ data: Data, page: Int) -> InlinePage {
        guard let response = try? decoder.decode(OpenverseResponse.self, from: data) else {
            return InlinePage(results: [], next: nil)
        }
        let results: [InlineResult] = response.results.compactMap { item in
            // Through Openverse's own proxy, full size when sent: the site hosting the original never sees this device.
            guard let preview = item.thumbnail, preview.host() == "api.openverse.org",
                let file = URL(string: preview.absoluteString + "?full_size=true")
            else { return nil }
            return InlineResult(
                id: item.id, preview: preview, file: file, size: CGSize(width: item.width ?? 0, height: item.height ?? 0))
        }
        return InlinePage(results: results, next: page < (response.pageCount ?? 0) ? page + 1 : nil)
    }
}

extension String {
    fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}
