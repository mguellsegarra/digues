import Chatmail
import Foundation
import ImageIO
import Observation
import UIKit

/// A sticker catalog webxdc (`*.catalog.xdc`): v2 carries the full `index.json` with covers for every pack and 5-strips
/// for the top rows; v1 carries `packs.json` and optional `shelf.json`.
struct StickerCatalog: Equatable, Sendable {
    /// Optional initial state carried in `shelf.json` so `/search <q>` or `/lucky` opens already filtered or shuffled.
    enum InitialView: Equatable, Sendable {
        case top
        case lucky
        case search(String)
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let count: Int
        let rev: Int
        let cover: String
        let preview: [String]
        let foldedTitle: String
        let foldedId: String
        let normalizedEmojis: [String]

        init(
            id: String, title: String, count: Int, rev: Int,
            cover: String? = nil, preview: [String], emojis: [String] = []
        ) {
            self.id = id
            self.title = title
            self.count = count
            self.rev = rev
            self.cover = cover ?? preview.first ?? ""
            self.preview = preview
            self.foldedTitle = StickerCatalog.fold(title)
            self.foldedId = StickerCatalog.fold(id)
            self.normalizedEmojis = emojis.map(StickerCatalog.stripVariationSelector)
        }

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
    let topCount: Int
    let suggest: [String]
    let initialView: InitialView
    /// The bot's whole index (v2): only that one is worth searching in.
    let isFullIndex: Bool

    init(
        entries: [Entry],
        topCount: Int? = nil,
        suggest: [String] = [],
        initialView: InitialView = .top,
        isFullIndex: Bool = false
    ) {
        self.entries = entries
        self.topCount = max(0, min(topCount ?? entries.count, entries.count))
        self.suggest = suggest
        self.initialView = initialView
        self.isFullIndex = isFullIndex
    }

    nonisolated var topEntries: [Entry] { Array(entries.prefix(topCount)) }
    nonisolated var restEntries: [Entry] { Array(entries.dropFirst(topCount)) }

    /// What the search field shows on open: the initial query when opened from `/search`, otherwise nothing.
    nonisolated var searchText: String {
        if case .search(let query) = initialView { query } else { "" }
    }

    /// NFKD, strip combining marks U+0300–U+036F, lowercase, collapse whitespace, trim.
    nonisolated static func fold(_ text: String) -> String {
        let stripped = String(
            text.decomposedStringWithCompatibilityMapping.unicodeScalars.filter {
                !(0x0300...0x036F).contains($0.value)
            }
        )
        return stripped.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    nonisolated static func stripVariationSelector(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0.value != 0xFE0F })
    }

    /// Local filter (port of bot `searchPacks`): matches folded title/id, all query words in title, or emoji. Keeps Top order.
    nonisolated func search(_ query: String) -> [Entry] {
        let foldedQuery = Self.fold(query)
        let emojiQuery = Self.stripVariationSelector(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !foldedQuery.isEmpty || !emojiQuery.isEmpty else { return entries }
        let words = foldedQuery.split(separator: " ")
        return entries.filter { entry in
            if !foldedQuery.isEmpty {
                if entry.foldedTitle.contains(foldedQuery) || entry.foldedId.contains(foldedQuery) {
                    return true
                }
                if words.count > 1, words.allSatisfy({ entry.foldedTitle.contains($0) }) {
                    return true
                }
            }
            if !emojiQuery.isEmpty, entry.normalizedEmojis.contains(where: { $0.range(of: emojiQuery, options: .literal) != nil })
            {
                return true
            }
            return false
        }
    }

    nonisolated static func shuffled(_ entries: [Entry]) -> [Entry] {
        var rng = SystemRandomNumberGenerator()
        return shuffled(entries, using: &rng)
    }

    nonisolated static func shuffled(_ entries: [Entry], using generator: inout some RandomNumberGenerator) -> [Entry] {
        guard entries.count > 1 else { return entries }
        var result = entries.shuffled(using: &generator)
        if result == entries { result.swapAt(0, result.count - 1) }
        return result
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
    }

    let serial: Int
    let payload: Payload?
}

/// Reads and caches validated sticker catalogs (`*.catalog.xdc`) so the native sheet opens without a web view.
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

    private struct RawIndex: Decodable {
        let v: Int
        let packs: [RawV2Entry]
        let top: Int?
        let suggest: [String]?
    }

    private struct RawV2Entry: Decodable {
        let id: String
        let title: String
        let count: Int
        let rev: Int?
        let cover: String?
        let preview: [String]?
        let emojis: [String]?
    }

    private struct RawEntry: Decodable {
        let id: String
        let title: String
        let count: Int
        let rev: Int?
        let preview: [String]
        let emojis: [String]?
    }

    private struct RawShelf: Decodable {
        let view: String?
        let kind: String?
        let query: String?
    }

    nonisolated static let indexPath = "index.json"
    nonisolated static let manifestPath = "packs.json"
    nonisolated static let shelfPath = "shelf.json"
    nonisolated static let maxShelfBytes = 4096
    nonisolated static let maxManifestBytes = 2 << 20
    nonisolated static let maxEntries = 2000
    // A split pack's count is the sum of its parts (the largest has 594); the loading sheet reserves one cell each.
    nonisolated static let maxStickersPerEntry = 1000
    nonisolated static let maxArchiveEntries = 4096
    nonisolated static let maxPreviewsPerEntry = 5
    nonisolated static let maxSuggestions = 8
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
        if let v2 = parseV2(in: archive) { return v2 }
        return parseV1(in: archive)
    }

    private nonisolated static func parseV2(in archive: StickerPackArchive) -> StickerCatalog? {
        guard let data = archive.read(indexPath, limit: maxManifestBytes),
            let raw = try? JSONDecoder().decode(RawIndex.self, from: data),
            raw.v == 2, !raw.packs.isEmpty, raw.packs.count <= maxEntries
        else { return nil }

        var entries: [StickerCatalog.Entry] = []
        var seenIds: Set<String> = []
        for item in raw.packs {
            let id = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = clean(item.title)
            guard !id.isEmpty, !title.isEmpty, item.count > 0, seenIds.insert(id).inserted else { continue }
            let validPreviews = (item.preview ?? []).prefix(maxPreviewsPerEntry).filter {
                isValidPreviewPath($0, in: archive)
            }
            let cover =
                if let candidate = item.cover, isValidPreviewPath(candidate, in: archive) {
                    candidate
                } else {
                    validPreviews.first
                }
            guard let cover else { continue }
            let previews = validPreviews.isEmpty ? [cover] : validPreviews
            let emojis = (item.emojis ?? []).map(clean).filter { !$0.isEmpty }
            entries.append(
                StickerCatalog.Entry(
                    id: id, title: title, count: min(item.count, maxStickersPerEntry), rev: max(0, item.rev ?? 0),
                    cover: cover, preview: previews, emojis: emojis))
        }
        guard !entries.isEmpty else { return nil }

        var suggest: [String] = []
        var seenSuggest: Set<String> = []
        for chip in raw.suggest ?? [] {
            let cleaned = clean(chip)
            guard !cleaned.isEmpty, seenSuggest.insert(cleaned).inserted else { continue }
            suggest.append(cleaned)
            if suggest.count == maxSuggestions { break }
        }
        // Top rows show a strip: stop at the first entry that lost its strip (a dropped or broken item).
        let topCount = entries.prefix(max(0, raw.top ?? 5)).prefix { $0.preview.count > 1 }.count
        return StickerCatalog(
            entries: entries, topCount: topCount, suggest: suggest, initialView: initialView(in: archive),
            isFullIndex: true)
    }

    private nonisolated static func parseV1(in archive: StickerPackArchive) -> StickerCatalog? {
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
            let previews = item.preview.prefix(maxPreviewsPerEntry).filter { isValidPreviewPath($0, in: archive) }
            guard let cover = previews.first else { continue }
            let emojis = (item.emojis ?? []).map(clean).filter { !$0.isEmpty }
            entries.append(
                StickerCatalog.Entry(
                    id: id, title: title, count: min(item.count, maxStickersPerEntry), rev: max(0, item.rev ?? 0),
                    cover: cover, preview: previews, emojis: emojis))
        }
        return entries.isEmpty
            ? nil
            : StickerCatalog(entries: entries, topCount: entries.count, suggest: [], initialView: initialView(in: archive))
    }

    private nonisolated static func isValidPreviewPath(_ path: String, in archive: StickerPackArchive) -> Bool {
        guard let size = archive.entries[path]?.size else { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        return StickerLibrary.imageExtensions.contains(ext) && size <= StickerPackInstall.limit(for: path)
    }

    /// The optional initial view from `shelf.json`; missing or malformed falls back to `.top`.
    nonisolated static func initialView(in archive: StickerPackArchive) -> StickerCatalog.InitialView {
        guard let data = archive.read(shelfPath, limit: maxShelfBytes),
            let raw = try? JSONDecoder().decode(RawShelf.self, from: data)
        else { return .top }
        let mode = raw.view ?? raw.kind
        let query = raw.query.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        switch mode {
        case "search":
            return query.map(StickerCatalog.InitialView.search) ?? .top
        case "lucky":
            return .lucky
        default:
            return .top
        }
    }

    nonisolated static func clean(_ text: String) -> String {
        String(text.unicodeScalars.filter { !StickerPackInstall.isControl($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Reads the single cover sticker of one compact catalog row from the archive.
    @concurrent nonisolated static func loadCover(for entry: StickerCatalog.Entry, file: String) async
        -> StickerPackInstall.Preview?
    {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped),
            let archive = StickerPackArchive(data, maxEntries: maxArchiveEntries)
        else { return nil }
        return preview(at: entry.cover, in: archive)
    }

    /// Reads the up-to-5 preview stickers of one rich catalog row from the archive.
    @concurrent nonisolated static func loadPreviews(for entry: StickerCatalog.Entry, file: String) async
        -> [StickerPackInstall.Preview]
    {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped),
            let archive = StickerPackArchive(data, maxEntries: maxArchiveEntries)
        else { return [] }
        return previews(for: entry, in: archive)
    }

    /// Loads previews for a batch of rich entries in one archive map (the initial Top rows).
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
            if let item = preview(at: path, in: archive) { list.append(item) }
        }
        return list
    }

    private nonisolated static func preview(at path: String, in archive: StickerPackArchive) -> StickerPackInstall.Preview? {
        guard let bytes = archive.read(path, limit: StickerPackInstall.limit(for: path)) else { return nil }
        if StickerPackInstall.isLottie(path) {
            return StickerPackInstall.Preview(id: path, emoji: "", content: .lottie(bytes))
        }
        guard StickerPackInstall.accepts(bytes, name: path),
            let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: previewPixelSize,
                ] as CFDictionary)
        else { return nil }
        return StickerPackInstall.Preview(id: path, emoji: "", content: .image(UIImage(cgImage: cgImage)))
    }

    /// Encodes `{"payload":{"get":"<id>"}}` for `send_webxdc_status_update`.
    nonisolated static func getUpdateJSON(packId: String) -> String? {
        guard let data = try? JSONEncoder().encode(["payload": ["get": packId]]) else { return nil }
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
