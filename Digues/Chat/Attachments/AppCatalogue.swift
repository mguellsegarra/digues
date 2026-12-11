import Foundation
import Observation

/// The webxdc app catalogue in xdcget's export format: one JSON list, with the icons and apps beside it.
@MainActor @Observable final class AppCatalogue {
    static let shared = AppCatalogue(cacheDirectory: .cachesDirectory)

    /// Digues's mirror of the xdcget catalogue (app-catalogue/), in the same format as the export it copies.
    nonisolated static let base = URL(string: "https://apps.digues.me/")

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
    @ObservationIgnored private var fetched = false
    @ObservationIgnored private let reload = Coalescer()
    @ObservationIgnored private let cacheFile: URL

    init(cacheDirectory: URL) {
        cacheFile = cacheDirectory.appending(path: "app-catalogue.json")
    }

    /// Shows the last good copy at once, then refreshes it once per launch (or after a failure).
    func load() async {
        await reload.run { [self] in
            if apps == nil { apps = await Self.read(cacheFile) }
            guard !fetched else { return }
            failed = false
            guard let fresh = await Self.fetch(to: cacheFile) else {
                // The cached list stays; only an empty screen offers a retry.
                failed = true
                return
            }
            fetched = true
            apps = fresh
        }.value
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

    @concurrent private static func fetch(to file: URL) async -> [App]? {
        guard let url = url(for: "xdcget-lock.json"),
            let (data, response) = try? await URLSession.shared.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let apps = decode(data), !apps.isEmpty
        else { return nil }
        // shortcut: a failed cache write only costs the offline copy, until the next launch writes it.
        try? data.write(to: file, options: .atomic)
        return apps
    }
}
