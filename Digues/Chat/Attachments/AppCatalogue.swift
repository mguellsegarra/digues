import ImageIO
import Observation
import UIKit

/// The webxdc app catalogue in xdcget's export format: one JSON list, with the icons and apps beside it.
@MainActor @Observable final class AppCatalogue {
    static let shared = AppCatalogue(cacheDirectory: .cachesDirectory)

    /// Where the catalogue comes from; chosen in Settings → General → App Catalog.
    enum Source: String, CaseIterable, Sendable { case digues, official, store, custom }

    /// Digues's mirror of the xdcget catalogue (app-catalogue/), in the same format as the export it copies.
    nonisolated static let diguesBase = URL(string: "https://apps.digues.me/")
    nonisolated static let officialBase = URL(string: "https://apps.testrun.org/")
    nonisolated static let storeBase = URL(string: "https://experintellia.github.io/potential-octo-parakeet/")
    private nonisolated static let sourceKey = "appCatalogueSource"
    private nonisolated static let addressKey = "appCatalogueAddress"

    /// The chosen catalogue; a custom one without a saved address falls back to Digues's.
    nonisolated static var base: URL? {
        let defaults = UserDefaults.standard
        switch Source(rawValue: defaults.string(forKey: sourceKey) ?? "") {
        case .official: return officialBase
        case .store: return storeBase
        case .custom: return defaults.url(forKey: addressKey) ?? diguesBase
        case .digues, nil: return diguesBase
        }
    }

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
        var iconURL: URL? { iconRelname.flatMap { AppCatalogue.url(for: $0) } }
        var fileURL: URL? { AppCatalogue.url(for: cacheRelname) }
    }

    /// Nil until the cache or the network answers.
    private(set) var apps: [App]?
    private(set) var failed = false
    private(set) var source = Source(rawValue: UserDefaults.standard.string(forKey: sourceKey) ?? "") ?? .digues
    private(set) var customAddress = UserDefaults.standard.url(forKey: addressKey)
    /// Bumped when the source changes, so a list still loading from the old one is dropped.
    @ObservationIgnored private var generation = 0
    /// Bumped when an icon arrives; the icons live in a cache memory pressure can empty.
    private var iconGeneration = 0
    @ObservationIgnored private let icons = NSCache<NSURL, UIImage>()
    /// Icons in flight, and failed ones until the catalogue next loads.
    @ObservationIgnored private var iconRequests: Set<URL> = []
    @ObservationIgnored private var fetched = false
    @ObservationIgnored private let reload = Coalescer()
    @ObservationIgnored private let cacheDirectory: URL

    init(cacheDirectory: URL) {
        self.cacheDirectory = cacheDirectory
    }

    /// One cached copy per catalogue address, so switching never shows another catalogue's list.
    /// shortcut: copies of catalogues no longer used stay in Caches, until the system clears them.
    private func cacheFile(for base: URL) -> URL {
        let name = base.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "catalogue"
        return cacheDirectory.appending(path: "app-catalogue-\(name).json")
    }

    /// Switches the catalogue; the App tab loads the new one when it next opens.
    func use(_ next: Source, address: URL? = nil) {
        let defaults = UserDefaults.standard
        defaults.set(next.rawValue, forKey: Self.sourceKey)
        if let address { defaults.set(address, forKey: Self.addressKey) }
        source = next
        customAddress = defaults.url(forKey: Self.addressKey)
        generation += 1
        apps = nil
        failed = false
        fetched = false
        iconRequests.removeAll()
        icons.removeAllObjects()
    }

    /// Shows the last good copy at once, then refreshes it once per launch (or after a failure).
    func load(using fetch: @escaping Fetch) async {
        await reload.run { [self] in
            guard let base = Self.base else { return }
            let current = generation
            let cacheFile = cacheFile(for: base)
            if apps == nil {
                let cached = await Self.read(cacheFile)
                guard current == generation else { return }
                apps = cached
            }
            guard !fetched else { return }
            failed = false
            let fresh = await Self.fetch(from: base, to: cacheFile, using: fetch)
            guard current == generation else { return }
            guard let fresh else {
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
    nonisolated static func url(for relname: String, in base: URL? = base) -> URL? {
        guard !relname.isEmpty, !relname.contains("/"), !relname.contains(".."), let base else { return nil }
        return base.appending(path: relname)
    }

    /// The catalogue address the user typed, as a base URL: https only, without the list's file name, query or fragment.
    nonisolated static func address(from text: String) -> URL? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        parts.query = nil
        parts.fragment = nil
        var path = parts.path
        if path.hasSuffix("/" + listName) { path.removeLast(listName.count) }
        if !path.hasSuffix("/") { path += "/" }
        parts.path = path
        guard let url = parts.url, LinkPreviewStore.isFetchable(url) else { return nil }
        return url
    }

    enum CheckError: Error { case unreachable, notACatalogue }

    /// Fetches the list at `base` to make sure it is a catalogue before it is saved; nil when it is one.
    @concurrent static func check(_ base: URL, using fetch: Fetch) async -> CheckError? {
        guard let url = url(for: listName, in: base), let data = try? await fetch(url, maxListBytes) else { return .unreachable }
        return decode(data)?.isEmpty == false ? nil : .notACatalogue
    }

    private nonisolated static let listName = "xdcget-lock.json"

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

    @concurrent private static func fetch(from base: URL, to file: URL, using fetch: Fetch) async -> [App]? {
        guard let url = url(for: listName, in: base), let data = try? await fetch(url, maxListBytes),
            let apps = decode(data), !apps.isEmpty
        else { return nil }
        // shortcut: a failed cache write only costs the offline copy, until the next launch writes it.
        try? data.write(to: file, options: .atomic)
        return apps
    }
}
