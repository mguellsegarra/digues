import ImageIO
import Observation
import UIKit

/// The webxdc app catalogue in xdcget's export format: one JSON list, with the icons and apps beside it.
@MainActor @Observable final class AppCatalogue {
    static let shared = AppCatalogue(cacheDirectory: .cachesDirectory)

    /// Digues's mirror of the xdcget catalogue (app-catalogue/), in the same format as the export it copies.
    nonisolated static let base = URL(string: "https://apps.digues.me/")

    /// Fetches a URL with at most that many bytes through core, so the profile's proxy applies.
    typealias Fetch = @Sendable (URL, Int) async throws -> Data
    nonisolated static let maxListBytes = 2_000_000
    nonisolated static let maxAppBytes = 30_000_000
    private nonisolated static let maxIconBytes = 1_000_000

    struct App: Decodable, Identifiable, Hashable, Sendable {
        let appId: String
        let name: String
        let description: String?
        let category: String?
        let date: String?
        let size: Int64?
        let iconRelname: String?
        let cacheRelname: String

        var id: String { appId }
        var isGame: Bool { category == "game" }
        /// The description's first line is its tagline.
        var summary: String { description?.split(separator: "\n").first.map(String.init) ?? "" }
        var details: String {
            (description?.split(separator: "\n").dropFirst().joined(separator: " ") ?? "")
                .trimmingCharacters(in: .whitespaces)
        }
        var iconURL: URL? { iconRelname.flatMap(AppCatalogue.url(for:)) }
        var fileURL: URL? { AppCatalogue.url(for: cacheRelname) }
    }

    /// Nil until the cache or the network answers.
    private(set) var apps: [App]?
    private(set) var failed = false
    /// Bumped when an icon arrives; the icons live in a cache memory pressure can empty.
    private var iconGeneration = 0
    @ObservationIgnored private let icons = NSCache<NSURL, UIImage>()
    /// Icons in flight, and failed ones until the catalogue next loads.
    @ObservationIgnored private var iconRequests: Set<URL> = []
    @ObservationIgnored private var fetched = false
    @ObservationIgnored private let reload = Coalescer()
    @ObservationIgnored private let cacheFile: URL

    init(cacheDirectory: URL) {
        cacheFile = cacheDirectory.appending(path: "app-catalogue.json")
    }

    /// Shows the last good copy at once, then refreshes it once per launch (or after a failure).
    func load(using fetch: @escaping Fetch) async {
        await reload.run { [self] in
            if apps == nil { apps = await Self.read(cacheFile) }
            guard !fetched else { return }
            failed = false
            guard let fresh = await Self.fetch(to: cacheFile, using: fetch) else {
                // The cached list stays; only an empty screen offers a retry.
                failed = true
                return
            }
            fetched = true
            apps = fresh
            iconRequests.removeAll()
        }.value
    }

    /// An icon that can't be fetched or decoded (SVG) keeps the letter placeholder.
    func icon(for url: URL) -> UIImage? {
        _ = iconGeneration
        return icons.object(forKey: url as NSURL)
    }

    /// Fetches `url` unless it is cached; a failure is retried after the catalogue next loads.
    func loadIcon(_ url: URL, using fetch: Fetch) async {
        guard icons.object(forKey: url as NSURL) == nil, iconRequests.insert(url).inserted else { return }
        guard let data = try? await fetch(url, Self.maxIconBytes) else {
            // A row scrolled away tries again when it comes back.
            if Task.isCancelled { iconRequests.remove(url) }
            return
        }
        guard let icon = await Self.decodeIcon(data) else { return }
        iconRequests.remove(url)
        icons.setObject(icon, forKey: url as NSURL)
        iconGeneration += 1
    }

    /// Decoded at 216 px, the largest icon (72 pt) at 3x.
    @concurrent private static func decodeIcon(_ data: Data) async -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 216,
                ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    /// A relative name inside the catalogue, never a path out of it.
    nonisolated static func url(for relname: String) -> URL? {
        guard !relname.isEmpty, !relname.contains("/"), !relname.contains(".."), let base else { return nil }
        return base.appending(path: relname)
    }

    /// Newest first; entries this version can't read are skipped, not fatal.
    nonisolated static func decode(_ data: Data) -> [App]? {
        struct Entry: Decodable {
            let app: App?
            init(from decoder: any Decoder) throws { app = try? App(from: decoder) }
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let entries = try? decoder.decode([Entry].self, from: data) else { return nil }
        return entries.compactMap(\.app).sorted { ($0.date ?? "") > ($1.date ?? "") }
    }

    @concurrent private static func read(_ file: URL) async -> [App]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return decode(data)
    }

    @concurrent private static func fetch(to file: URL, using fetch: Fetch) async -> [App]? {
        guard let url = url(for: "xdcget-lock.json"), let data = try? await fetch(url, maxListBytes),
            let apps = decode(data), !apps.isEmpty
        else { return nil }
        // shortcut: a failed cache write only costs the offline copy, until the next launch writes it.
        try? data.write(to: file, options: .atomic)
        return apps
    }
}
