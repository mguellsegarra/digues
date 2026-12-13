import Chatmail
import Foundation
import ImageIO
import Observation
import UIKit

/// A sticker shelf webxdc (`<title>.catalog.xdc` with `packs.json`, up to 5 preview stickers per entry and an optional
/// `shelf.json`). Older all-packs catalogs have no `shelf.json`.
struct StickerCatalog: Equatable, Sendable {
    /// Where this shelf sits in the bot's list (`shelf.json`).
    struct Shelf: Equatable, Sendable {
        enum Kind: String, Sendable { case top, search, lucky }

        /// Nil for a kind this build does not know: the packs, range and More still work, without a title.
        let kind: Kind?
        let query: String?
        let from: Int?
        let to: Int?
        let total: Int?
        let hasMore: Bool
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let count: Int
        let rev: Int
        let preview: [String]

        /// Pack name as stored in `StickerLibrary` (`"Animated Emoji 2 of 4"` → `"Animated Emoji"`).
        nonisolated var packTitle: String {
            let stripped = Self.stripPartSuffix(title)
            return StickerPackInstall.packName(stripped) ?? stripped
        }

        private nonisolated static func stripPartSuffix(_ title: String) -> String {
            guard let range = title.range(of: #" \d+ of \d+$"#, options: .regularExpression) else { return title }
            return String(title[..<range.lowerBound])
        }

        /// A pack the bot sends for this entry: the pack itself or any part of a split pack.
        nonisolated func matches(_ pack: StickerPackInstall.Pack) -> Bool {
            StickerPackInstall.matches(pack, ref: ref, packTitle: packTitle)
        }

        nonisolated var ref: StickerPackRef { StickerPackRef(pack: id, part: id, number: nil, botInvite: nil) }
    }

    let entries: [Entry]
    var shelf: Shelf?

    /// What the search field shows for this shelf: its query when it is a search, otherwise nothing.
    nonisolated var searchText: String {
        shelf?.kind == .search ? shelf?.query ?? "" : ""
    }
}

/// A shelf command the sheet sends to the bot as a webxdc status update on the shelf message.
enum StickerShelfCommand: Equatable, Sendable {
    case top, lucky, more
    case search(String)
}

/// The shelf command waiting for the bot, one at a time. The bot answers only the last command of a batch, with a new
/// shelf in the chat or a `{notice}` on the current one.
struct StickerShelfRequests: Equatable {
    private(set) var isPending = false
    private(set) var generation = 0
    /// Newest message seen in the chat; a shelf up to `pendingAfter` was sent before the pending command.
    private var newestSeen: Int
    private var pendingAfter = 0

    init(newestSeen: Int = 0) {
        self.newestSeen = newestSeen
    }

    mutating func saw(messageId: Int) {
        newestSeen = max(newestSeen, messageId)
    }

    /// Records a sent command and returns its generation (for its timeout); nil while another one is pending.
    mutating func send() -> Int? {
        guard !isPending else { return nil }
        isPending = true
        generation += 1
        pendingAfter = newestSeen
        return generation
    }

    /// Whether a new shelf from the bot replaces the one on screen: it ends the wait unless it predates the command.
    mutating func shelfArrived(messageId: Int) -> Bool {
        defer { saw(messageId: messageId) }
        guard isPending else { return true }
        guard messageId > pendingAfter else { return false }
        isPending = false
        return true
    }

    /// A `{notice}` on the current shelf ends the wait; true when one was pending.
    mutating func noticeArrived() -> Bool {
        defer { isPending = false }
        return isPending
    }

    /// Gives up on the pending command when `generation` is still the newest (timeout or send failure).
    mutating func giveUp(_ generation: Int) -> Bool {
        guard generation == self.generation, isPending else { return false }
        isPending = false
        return true
    }
}

/// One webxdc status update received on a sticker catalog message.
struct StickerCatalogUpdate: Decodable, Sendable {
    struct Payload: Decodable, Sendable {
        let queued: [String]?
        let sent: [String]?
        let failed: [String]?
        let later: [String]?
        let reason: String?
        let notice: String?
    }

    let serial: Int
    let payload: Payload?
}

/// Reads and caches validated sticker shelves (`*.catalog.xdc`) so the native sheet opens without a web view.
@MainActor @Observable final class StickerCatalogStore {
    static let shared = StickerCatalogStore()

    struct Key: Hashable { let accountId: Int, messageId: Int }

    enum State: Equatable {
        case ready(StickerCatalog)
        case failed

        var catalog: StickerCatalog? {
            if case .ready(let catalog) = self { catalog } else { nil }
        }
    }

    private struct RawEntry: Decodable {
        let id: String
        let title: String
        let count: Int
        let rev: Int?
        let preview: [String]
    }

    private struct RawShelf: Decodable {
        let kind: String?
        let query: String?
        let from: Int?
        let to: Int?
        let total: Int?
        let hasMore: Bool?
    }

    nonisolated static let manifestPath = "packs.json"
    nonisolated static let shelfPath = "shelf.json"
    nonisolated static let maxShelfBytes = 4096
    nonisolated static let maxQueryLength = 64
    nonisolated static let maxManifestBytes = 2 << 20
    nonisolated static let maxEntries = 2000
    nonisolated static let maxStickersPerEntry = 200
    nonisolated static let maxArchiveEntries = 4096
    nonisolated static let maxPreviewsPerEntry = 5
    nonisolated private static let previewPixelSize = 180

    private(set) var states: [Key: State] = [:]
    @ObservationIgnored private var loading: Set<Key> = []

    /// Fast first-frame check before inspecting the archive.
    nonisolated static func isCandidate(fileName: String?, infoName: String? = nil) -> Bool {
        if let name = fileName?.lowercased(), name == "catalog.xdc" || name.hasSuffix(".catalog.xdc") { return true }
        return infoName == "Sticker Catalog"
    }

    func state(accountId: Int, messageId: Int) -> State? {
        states[Key(accountId: accountId, messageId: messageId)]
    }

    func load(accountId: Int, messageId: Int, file: String?) async {
        let key = Key(accountId: accountId, messageId: messageId)
        guard states[key] == nil, let file, loading.insert(key).inserted else { return }
        defer { loading.remove(key) }
        let catalog = await Self.catalog(file: file)
        guard !Task.isCancelled else { return }
        states[key] = catalog.map(State.ready) ?? .failed
    }

    @concurrent nonisolated static func catalog(file: String) async -> StickerCatalog? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped),
            let archive = StickerPackArchive(data, maxEntries: maxArchiveEntries)
        else { return nil }
        return parse(in: archive)
    }

    nonisolated static func parse(in archive: StickerPackArchive) -> StickerCatalog? {
        guard let manifestData = archive.read(manifestPath, limit: maxManifestBytes),
            let raw = try? JSONDecoder().decode([RawEntry].self, from: manifestData),
            !raw.isEmpty, raw.count <= maxEntries
        else { return nil }

        var entries: [StickerCatalog.Entry] = []
        var seenIds: Set<String> = []
        for item in raw {
            let id = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = clean(item.title)
            guard !id.isEmpty, !title.isEmpty, item.count > 0, seenIds.insert(id).inserted else { continue }
            let previews = item.preview.prefix(maxPreviewsPerEntry).filter { path in
                guard let size = archive.entries[path]?.size else { return false }
                let ext = (path as NSString).pathExtension.lowercased()
                return StickerLibrary.imageExtensions.contains(ext) && size <= StickerPackInstall.limit(for: path)
            }
            guard !previews.isEmpty else { continue }
            entries.append(
                StickerCatalog.Entry(
                    id: id, title: title, count: min(item.count, maxStickersPerEntry), rev: max(0, item.rev ?? 0),
                    preview: previews))
        }
        return entries.isEmpty ? nil : StickerCatalog(entries: entries, shelf: shelf(in: archive))
    }

    /// The optional `shelf.json`; a missing or malformed one leaves the packs usable without a header.
    nonisolated static func shelf(in archive: StickerPackArchive) -> StickerCatalog.Shelf? {
        guard let data = archive.read(shelfPath, limit: maxShelfBytes),
            let raw = try? JSONDecoder().decode(RawShelf.self, from: data)
        else { return nil }
        let query = raw.query.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        // A range is shown only when it is consistent: 1 ≤ from ≤ to ≤ total.
        let range: (Int, Int, Int?)? =
            if let from = raw.from, let to = raw.to, from >= 1, to >= from, (raw.total ?? to) >= to {
                (from, to, raw.total)
            } else { nil }
        return StickerCatalog.Shelf(
            kind: raw.kind.flatMap(StickerCatalog.Shelf.Kind.init(rawValue:)), query: query, from: range?.0, to: range?.1,
            total: range?.2,
            hasMore: raw.hasMore ?? false)
    }

    nonisolated static func clean(_ text: String) -> String {
        String(text.unicodeScalars.filter { !StickerPackInstall.isControl($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Reads the up-to-5 preview stickers of one catalog row from the archive.
    @concurrent nonisolated static func loadPreviews(for entry: StickerCatalog.Entry, file: String) async
        -> [StickerPackInstall.Preview]
    {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped),
            let archive = StickerPackArchive(data, maxEntries: maxArchiveEntries)
        else { return [] }
        return previews(for: entry, in: archive)
    }

    /// Loads previews for a batch of entries in one archive map (e.g. the initial visible rows).
    @concurrent nonisolated static func loadPreviews(for entries: [StickerCatalog.Entry], file: String) async
        -> [String: [StickerPackInstall.Preview]]
    {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped),
            let archive = StickerPackArchive(data, maxEntries: maxArchiveEntries)
        else { return [:] }
        var result: [String: [StickerPackInstall.Preview]] = [:]
        for entry in entries {
            guard !Task.isCancelled else { return result }
            result[entry.id] = previews(for: entry, in: archive)
        }
        return result
    }

    private nonisolated static func previews(for entry: StickerCatalog.Entry, in archive: StickerPackArchive)
        -> [StickerPackInstall.Preview]
    {
        var list: [StickerPackInstall.Preview] = []
        for path in entry.preview.prefix(maxPreviewsPerEntry) {
            guard !Task.isCancelled else { return list }
            guard let bytes = archive.read(path, limit: StickerPackInstall.limit(for: path)) else { continue }
            if StickerPackInstall.isLottie(path) {
                list.append(StickerPackInstall.Preview(id: path, emoji: "", content: .lottie(bytes)))
                continue
            }
            guard StickerPackInstall.accepts(bytes, name: path),
                let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                let cgImage = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: previewPixelSize,
                    ] as CFDictionary)
            else { continue }
            list.append(StickerPackInstall.Preview(id: path, emoji: "", content: .image(UIImage(cgImage: cgImage))))
        }
        return list
    }

    /// Encodes `{"payload":{"get":"<id>"}}` for `send_webxdc_status_update`.
    nonisolated static func getUpdateJSON(packId: String) -> String? {
        updateJSON(["get": packId])
    }

    /// Encodes `{"payload":{"go":"top"|"lucky"|"more"}}` or `{"payload":{"q":"<text>"}}`; nil for an empty search.
    nonisolated static func updateJSON(for command: StickerShelfCommand) -> String? {
        switch command {
        case .top: return updateJSON(["go": "top"])
        case .lucky: return updateJSON(["go": "lucky"])
        case .more: return updateJSON(["go": "more"])
        case .search(let text):
            var query = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxQueryLength))
            // The bot takes updates under 200 bytes; long multi-byte text is shortened further.
            while query.utf8.count > 160 { query.removeLast() }
            guard !query.isEmpty else { return nil }
            return updateJSON(["q": query])
        }
    }

    private nonisolated static func updateJSON(_ payload: [String: String]) -> String? {
        guard let data = try? JSONEncoder().encode(["payload": payload]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Decodes the JSON array returned by `get_webxdc_status_updates`.
    nonisolated static func decodeUpdates(_ json: String) -> [StickerCatalogUpdate] {
        guard let data = json.data(using: .utf8),
            let updates = try? JSONDecoder().decode([StickerCatalogUpdate].self, from: data)
        else { return [] }
        return updates
    }
}
