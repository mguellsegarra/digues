import Chatmail
import Foundation
import ImageIO
import Observation
import UIKit

/// A sticker catalog webxdc (`catalog.xdc` with `packs.json` and up to 5 preview stickers per entry).
struct StickerCatalog: Equatable, Sendable {
    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let count: Int
        let bytes: Int
        let rev: Int
        let preview: [String]
        let emojis: [String]

        /// Pack name as stored in `StickerLibrary` (`"Animated Emoji 2 of 4"` → `"Animated Emoji"`).
        nonisolated var packTitle: String {
            let stripped = Self.stripPartSuffix(title)
            return StickerPackInstall.packName(stripped) ?? stripped
        }

        nonisolated var isSplitPart: Bool { Self.stripPartSuffix(title) != title }
        nonisolated var isFeatured: Bool { preview.count > 1 }

        /// Matches by pack title (accent- and case-insensitive) or by any emoji in the pack.
        nonisolated func matches(query: String) -> Bool {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return true }
            if title.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return true }
            let normalizedQuery = Self.normalizeEmoji(trimmed)
            guard !normalizedQuery.isEmpty else { return false }
            return emojis.contains { Self.normalizeEmoji($0).contains(normalizedQuery) }
        }

        private nonisolated static func stripPartSuffix(_ title: String) -> String {
            guard let range = title.range(of: #" \d+ of \d+$"#, options: .regularExpression) else { return title }
            return String(title[..<range.lowerBound])
        }

        private nonisolated static func normalizeEmoji(_ text: String) -> String {
            String(
                String.UnicodeScalarView(
                    text.unicodeScalars.filter { $0.value != 0xFE0F && !(0x1F3FB...0x1F3FF).contains($0.value) }))
        }
    }

    let entries: [Entry]
}

/// One webxdc status update received on a sticker catalog message.
struct StickerCatalogUpdate: Decodable, Sendable {
    struct Payload: Decodable, Sendable {
        let have: [String: Int]?
        let queued: [String]?
        let sent: [String]?
        let failed: [String]?
        let later: [String]?
        let reason: String?
        let replaced: Bool?
        let rank: [String]?
    }

    let serial: Int
    let payload: Payload?
}

/// Reads and caches validated sticker catalogs (`catalog.xdc`) so the native catalog sheet opens without a web view.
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
        let bytes: Int?
        let rev: Int?
        let preview: [String]
        let emojis: [String]?
    }

    nonisolated static let manifestPath = "packs.json"
    nonisolated static let maxManifestBytes = 2 << 20
    nonisolated static let maxEntries = 2000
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
            let title = String(item.title.unicodeScalars.filter { !StickerPackInstall.isControl($0) })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !title.isEmpty, item.count > 0, seenIds.insert(id).inserted else { continue }
            let previews = item.preview.prefix(maxPreviewsPerEntry).filter { path in
                guard let size = archive.entries[path]?.size else { return false }
                let ext = (path as NSString).pathExtension.lowercased()
                return StickerLibrary.imageExtensions.contains(ext) && size <= StickerPackInstall.limit(for: path)
            }
            guard !previews.isEmpty else { continue }
            entries.append(
                StickerCatalog.Entry(
                    id: id, title: title, count: item.count, bytes: max(0, item.bytes ?? 0), rev: max(0, item.rev ?? 0),
                    preview: previews, emojis: item.emojis ?? []))
        }
        return entries.isEmpty ? nil : StickerCatalog(entries: entries)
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
        struct Body: Encodable {
            struct Payload: Encodable { let get: String }
            let payload: Payload
        }
        guard let data = try? JSONEncoder().encode(Body(payload: .init(get: packId))) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Encodes `{"payload":{"check":true}}` to ask the bot for a newer catalog on open (silent when current).
    nonisolated static func checkUpdateJSON() -> String {
        #"{"payload":{"check":true}}"#
    }

    /// Decodes the JSON array returned by `get_webxdc_status_updates`.
    nonisolated static func decodeUpdates(_ json: String) -> [StickerCatalogUpdate] {
        guard let data = json.data(using: .utf8),
            let updates = try? JSONDecoder().decode([StickerCatalogUpdate].self, from: data)
        else { return [] }
        return updates
    }
}
