import Chatmail
import Compression
import Foundation
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Adds a sticker pack webxdc (`<title>.stickers.xdc` with a `stickers.json`) to the sticker library.
/// The pack can come from any contact, so every entry is checked before it is written. Entries are read from the
/// message's zip here, not through the core, which inflates an entry with no limit on its size.
@MainActor @Observable final class StickerPackInstall {
    static let shared = StickerPackInstall()

    enum State: Equatable {
        case ready(Pack)
        case adding(Pack)
        case added(Pack)
        /// Held at an older revision, added from this chat.
        case update(Pack)
        case updating(Pack)
        /// Nothing was written; the button tries again.
        case addFailed(Pack)
        case failed

        /// The checked pack, for the bubble's title and count.
        var pack: Pack? {
            switch self {
            case .ready(let pack), .adding(let pack), .added(let pack), .update(let pack), .updating(let pack),
                .addFailed(let pack):
                pack
            case .failed: nil
            }
        }

        var canAdd: Bool {
            switch self {
            case .ready, .update, .addFailed: true
            case .adding, .added, .updating, .failed: false
            }
        }
    }

    struct Key: Hashable { let accountId: Int, messageId: Int }

    /// The pack's name and the entries that passed the checks, deduplicated by name.
    struct Pack: Equatable, Sendable {
        let name: String
        let stickers: [Item]
        /// Path of the animated sticker the bubble shows in place of the icon.
        var cover: String?
        /// The manifest's `rev`; a pack without one is the first revision.
        var revision = 1
        /// The manifest's `id`: the sender's id for this part, when present.
        var id: String?

        /// The library's key for this part of the pack. A sender keeps a part's first sticker across revisions;
        /// a revision that changes it is a new part, added rather than offered as an update.
        nonisolated var partKey: String? { stickers.first.flatMap { StickerLibrary.partKey(firstSticker: $0.fileName) } }
    }

    struct Item: Equatable, Sendable {
        /// Path inside the webxdc.
        let path: String
        /// Library file name `<pack>__<emoji>__<name>`.
        let fileName: String
    }

    /// One sticker for the preview sheet. Animations stay packed until their cell appears, so a big pack costs only
    /// what is on screen; one that fails the checks then shows an empty cell.
    struct Preview: Identifiable, Sendable {
        enum Content: Sendable {
            case lottie(Data)
            case image(PlatformImage)
        }
        /// The library file name, unique in the pack.
        let id: String
        let emoji: String
        let content: Content
    }

    struct Manifest: Decodable, Sendable {
        let v: Int
        let title: String
        let files: [Entry]
        let cover: String?
        /// A malformed `rev` counts as missing instead of refusing the whole pack.
        let rev: Int?
        /// Optional part id set by the sender.
        let id: String?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            v = try container.decode(Int.self, forKey: .v)
            title = try container.decode(String.self, forKey: .title)
            files = try container.decode([Entry].self, forKey: .files)
            cover = try container.decodeIfPresent(String.self, forKey: .cover)
            rev = (try? container.decodeIfPresent(Int.self, forKey: .rev)).flatMap { $0 }
            id = (try? container.decodeIfPresent(String.self, forKey: .id)).flatMap { $0 }
        }

        private enum CodingKeys: String, CodingKey { case v, title, files, cover, rev, id }
    }

    struct Entry: Decodable, Sendable {
        /// Path inside the webxdc.
        let f: String
        let e: String?
        /// Original file name.
        let n: String
    }

    nonisolated static let manifestPath = "stickers.json"
    nonisolated static let maxManifestBytes = 256 << 10
    nonisolated static let maxFiles = 200
    nonisolated static let maxTotalBytes = 24 << 20
    nonisolated static let maxImageBytes = 512 << 10
    nonisolated static let maxImageSide = 2048
    nonisolated static let maxTitleLength = 64
    /// The library file name `<pack>__<emoji>__<name>` must fit the file system's 255 bytes.
    nonisolated static let maxTitleBytes = 128
    nonisolated static let maxNameBytes = 64
    nonisolated static let maxEmojiBytes = 32

    nonisolated static let previewPixelSize = 320

    private var states: [Key: State] = [:]
    /// Deduplicates concurrent loads of the same bubble (e.g. preload + row `.task`).
    private var inFlightLoads: [Key: (id: UUID, task: Task<Void, Never>)] = [:]
    /// Each loaded message's chat, so a part added from another bubble can turn this one into an update.
    private var chats: [Key: Int] = [:]
    /// The last pack opened in the sheet, so reopening it is instant; one pack's frames at a time.
    private var previews: (key: Key, stickers: [Preview])?
    /// The pack the sheet couldn't read, so it says so instead of staying empty.
    private var unreadable: Key?

    nonisolated static func isPack(_ fileName: String?) -> Bool {
        fileName?.lowercased().hasSuffix(".stickers.xdc") == true
    }

    func state(accountId: Int, messageId: Int) -> State? { states[Key(accountId: accountId, messageId: messageId)] }

    /// The cover's key in Lottie's shared cache, which evicts it like any sticker; the bubble then shows the icon.
    nonisolated static func coverKey(accountId: Int, messageId: Int) -> String { "pack-cover-\(accountId)-\(messageId)" }

    /// Checks the pack once, for the button's count; a pack the library already holds shows as added, or as an update
    /// when this chat sent a newer revision of the part added from it. A file that can't be read leaves no state, so
    /// the next appearance tries again.
    func load(accountId: Int, chatId: Int, messageId: Int, file: String?, library: StickerLibrary) async {
        let key = Key(accountId: accountId, messageId: messageId)
        if let existing = inFlightLoads[key] {
            await existing.task.value
            return
        }
        // A pack removed from the library since it was added can be added again.
        if let state = states[key], Self.isHeld(state), let pack = state.pack,
            !(await library.holdsAll(of: pack.stickers.map(\.fileName))), states[key] == state
        {
            states[key] = .ready(pack)
        }
        // Re-warm an evicted cover animation or poster frame even when the pack state is already known.
        if let existingPack = states[key]?.pack {
            if let path = existingPack.cover, let file {
                let cover = Self.coverKey(accountId: accountId, messageId: messageId)
                if LottieSticker.cached(cover) == nil || LottieSticker.posterFrame(cover) == nil {
                    await Self.cacheCover(path, file: file, key: cover)
                }
            }
            return
        }
        guard states[key] == nil, let file else { return }
        // Re-check after any suspension above before registering a new load.
        if let existing = inFlightLoads[key] {
            await existing.task.value
            return
        }
        chats[key] = chatId
        let token = UUID()
        let task = Task { [weak self] in
            defer {
                if self?.inFlightLoads[key]?.id == token { self?.inFlightLoads[key] = nil }
            }
            do {
                let pack = try await Self.pack(file: file)
                if let path = pack?.cover {
                    await Self.cacheCover(path, file: file, key: Self.coverKey(accountId: accountId, messageId: messageId))
                }
                // A record written while this read was in flight counts as held too.
                let held =
                    if let pack {
                        await library.holdsAll(of: pack.stickers.map(\.fileName))
                            || pack.partKey.flatMap(library.source(ofPart:)) != nil
                    } else { false }
                guard let self, states[key] == nil else { return }
                states[key] =
                    pack.map { held ? Self.heldState($0, accountId: accountId, chatId: chatId, library: library) : .ready($0) }
                    ?? .failed
            } catch {
                // The button stays dimmed; the next appearance reads the file again.
            }
        }
        inFlightLoads[key] = (token, task)
        await task.value
    }

    /// Never a downgrade, and only the chat the part came from offers its updates.
    private static func heldState(_ pack: Pack, accountId: Int, chatId: Int?, library: StickerLibrary) -> State {
        let source = pack.partKey.flatMap(library.source(ofPart:))
        let newer = source.map { $0.accountId == accountId && $0.chatId == chatId && pack.revision > $0.revision } == true
        return newer ? .update(pack) : .added(pack)
    }

    /// The button's title for a state.
    static func title(for state: State?) -> LocalizedStringKey {
        switch state {
        case .ready(let pack): "Add \(pack.stickers.count) Stickers"
        case .adding: "Adding…"
        case .added: "Stickers Added"
        case .update(let pack): "Update \(pack.stickers.count) Stickers"
        case .updating: "Updating…"
        case .addFailed: "Try Again"
        case .failed: "Can't Add Stickers"
        case nil: "Add Stickers"
        }
    }

    enum Outcome: Equatable, Sendable {
        case added(Pack)
        case updated(Pack)
        case failed
    }

    @discardableResult
    func install(accountId: Int, chatId: Int, messageId: Int, file: String?, into library: StickerLibrary)
        -> Task<Outcome, Never>?
    {
        let key = Key(accountId: accountId, messageId: messageId)
        guard let file, let state = states[key], state.canAdd, let pack = state.pack else { return nil }
        // One write per part at a time, so two bubbles of it can't interleave files or records.
        let busy = states.values.contains { other in
            switch other {
            case .adding(let sibling), .updating(let sibling): sibling.partKey == pack.partKey
            default: false
            }
        }
        guard !busy else { return nil }
        let replacing = if case .update = state { true } else { false }
        states[key] = replacing ? .updating(pack) : .adding(pack)
        return Task {
            let result = await Self.install(pack, file: file, into: library, replacing: replacing)
            let complete = result.accepted > 0 && result.present == result.accepted
            if replacing {
                // Pictures and animations read before the update would keep showing the old bytes.
                let prefix = library.directory.appending(path: pack.name + Sticker.separator).path
                LottieSticker.forget(pathsStartingWith: prefix)
                BubbleImageCache.forget(pathsStartingWith: prefix)
            }
            // An add that found the part already recorded wrote nothing new, so the record stays.
            let recorded = pack.partKey.flatMap(library.source(ofPart:)) != nil
            // shortcut: a pack removed while its update runs comes back in part and is recorded; check holdsAll if seen.
            if complete, replacing || !recorded, let part = pack.partKey {
                library.setSource(.init(revision: pack.revision, accountId: accountId, chatId: chatId), ofPart: part)
                // Other bubbles of this part: held now, and an update where this chat sent a newer revision.
                for (other, state) in states where other != key {
                    switch state {
                    case .ready(let sibling), .added(let sibling), .update(let sibling), .addFailed(let sibling):
                        guard sibling.partKey == part else { continue }
                        states[other] = Self.heldState(
                            sibling, accountId: other.accountId, chatId: chats[other], library: library)
                    default: continue
                    }
                }
            }
            // Nothing that passes the checks can never be added; a partial write can be retried.
            if complete, !replacing, recorded {
                let next = Self.heldState(pack, accountId: accountId, chatId: chatId, library: library)
                states[key] = next
                if case .added = next { return .added(pack) }
                return .failed
            }
            // shortcut: a failed update goes back to Update without a message; add an error line if updates fail in practice.
            states[key] =
                complete ? .added(pack) : replacing ? .update(pack) : result.accepted == 0 ? .failed : .addFailed(pack)
            guard complete else { return .failed }
            return replacing ? .updated(pack) : .added(pack)
        }
    }

    /// Whether `id` is `pack` itself or a split-part id `<pack>-<i>-<n>`.
    private nonisolated static func isPartId(_ id: String, ofPack pack: String) -> Bool {
        if id == pack { return true }
        let prefix = "\(pack)-"
        guard id.hasPrefix(prefix) else { return false }
        let parts = id.dropFirst(prefix.count).split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 2
            && parts.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }
    }

    /// Whether a checked pack matches a sticker's `meta.stickerPack` reference or pack title.
    nonisolated static func matches(_ pack: Pack, ref: StickerPackRef?, packTitle: String?) -> Bool {
        if let ref {
            if let id = pack.id {
                if id == ref.part { return true }
                if isPartId(id, ofPack: ref.pack) {
                    guard let number = ref.number else { return true }
                    return pack.stickers.contains { sticker in
                        Sticker(fileName: sticker.fileName)?.displayName.hasPrefix("\(number).") == true
                    }
                }
                return false
            }
            // Older packs built without `id`: match by title, and by sticker number when split.
            if let packTitle, pack.name == packTitle {
                guard let number = ref.number else { return true }
                return pack.stickers.contains { sticker in
                    Sticker(fileName: sticker.fileName)?.displayName.hasPrefix("\(number).") == true
                }
            }
            return false
        }
        guard let packTitle else { return false }
        return pack.name == packTitle
    }

    /// Finds the newest downloaded `.stickers.xdc` in `accountId` (or one `chatId`) that matches `ref` or `packTitle`.
    static func findPackMessage(
        accountId: Int, chatId: Int? = nil, ref: StickerPackRef?, packTitle: String?, client: any CoreClient
    ) async -> ChatMessage? {
        guard ref != nil || packTitle != nil else { return nil }
        let params: [any Encodable & Sendable] = [accountId, chatId, "Webxdc", nil as String?, nil as String?]
        guard let ids = try? await client.request("get_chat_media", params, as: [Int].self), !ids.isEmpty else {
            return nil
        }
        let newest = Array(ids.suffix(200).reversed())
        guard let found = try? await client.getMessages(accountId: accountId, messageIds: newest) else { return nil }
        var seenFiles = Set<String>()
        for id in newest {
            guard !Task.isCancelled else { return nil }
            guard case .message(let message) = found[id],
                isPack(message.fileName),
                let file = message.file,
                (message.downloadState ?? "Done") == "Done",
                seenFiles.insert(file).inserted
            else { continue }
            if let pack = try? await Self.pack(file: file), matches(pack, ref: ref, packTitle: packTitle) {
                return message
            }
        }
        return nil
    }

    /// A pack removed from the library can be added again from its message.
    func removed(packNamed name: String) {
        for (key, state) in states {
            if Self.isHeld(state), let pack = state.pack, pack.name == name { states[key] = .ready(pack) }
        }
    }

    private static func isHeld(_ state: State) -> Bool {
        switch state {
        case .added, .update: true
        default: false
        }
    }

    func previews(accountId: Int, messageId: Int) -> [Preview]? {
        let key = Key(accountId: accountId, messageId: messageId)
        return previews?.key == key ? previews?.stickers : nil
    }

    func isUnreadable(accountId: Int, messageId: Int) -> Bool { unreadable == Key(accountId: accountId, messageId: messageId) }

    /// Reads the checked pack's stickers for the sheet, from the message's zip; nothing is written. A file that
    /// can't be read stores no stickers, so the next opening reads it again.
    func loadPreviews(accountId: Int, messageId: Int, pack: Pack, file: String?) async {
        let key = Key(accountId: accountId, messageId: messageId)
        guard previews?.key != key else { return }
        let stickers = if let file { await Self.previews(pack, file: file) } else { nil as [Preview]? }
        guard !Task.isCancelled else { return }
        guard let stickers, !stickers.isEmpty else {
            unreadable = key
            return
        }
        unreadable = nil
        previews = (key, stickers)
    }

    /// Drops the sheet's stickers when it closes; another pack's sheet may already have loaded its own.
    func clearPreviews(accountId: Int, messageId: Int) {
        let key = Key(accountId: accountId, messageId: messageId)
        if previews?.key == key { previews = nil }
        if unreadable == key { unreadable = nil }
    }

    /// The pack's stickers; images that fail the install checks are left out. Nil when the file can't be read or the
    /// task is cancelled.
    @concurrent nonisolated static func previews(_ pack: Pack, file: String) async -> [Preview]? {
        guard let archive = archive(file: file) else { return nil }
        var previews: [Preview] = []
        for item in pack.stickers {
            guard !Task.isCancelled else { return nil }
            guard let data = archive.read(item.path, limit: limit(for: item.fileName)) else { continue }
            let emoji = Sticker(fileName: item.fileName)?.emoji ?? ""
            if isLottie(item.fileName) {
                previews.append(Preview(id: item.fileName, emoji: emoji, content: .lottie(data)))
                continue
            }
            guard accepts(data, name: item.fileName), let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: previewPixelSize,
                    ] as CFDictionary)
            else { continue }
            #if os(iOS)
                let picture = UIImage(cgImage: image)
            #else
                let picture = NSImage(cgImage: image, size: .zero)
            #endif
            previews.append(Preview(id: item.fileName, emoji: emoji, content: .image(picture)))
        }
        return previews
    }

    /// Parses the pack's animated cover into Lottie's cache, checked like any sticker.
    @concurrent nonisolated static func cacheCover(_ path: String, file: String, key: String) async {
        guard let entry = archive(file: file)?.read(path, limit: LottieSticker.maxFileBytes),
            let animation = await LottieSticker.animation(key, packed: entry)
        else { return }
        // Match `.grid` renderer side (160) so the poster-to-live swap has no sharpness jump.
        await LottieSticker.preparePoster(for: key, animation: animation, side: 160)
    }

    /// The message's zip, mapped rather than read.
    nonisolated static func archive(file: String) -> StickerPackArchive? {
        (try? Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped)).flatMap { StickerPackArchive($0) }
    }

    /// The pack described by the file's `stickers.json`, or nil when the pack is refused. Throws when the file
    /// can't be read.
    @concurrent nonisolated static func pack(file: String) async throws -> Pack? {
        let data = try Data(contentsOf: URL(fileURLWithPath: file), options: .alwaysMapped)
        guard let archive = StickerPackArchive(data) else { return nil }
        return pack(in: archive)
    }

    nonisolated static func pack(in archive: StickerPackArchive) -> Pack? {
        guard let manifestData = archive.read(manifestPath, limit: maxManifestBytes),
            let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData), manifest.v == 1,
            manifest.files.count <= maxFiles, let name = packName(manifest.title)
        else { return nil }
        var stickers: [Item] = []
        var names: Set<String> = []
        var total = 0
        for entry in manifest.files {
            guard let fileName = fileName(for: entry, pack: name), names.insert(entry.n).inserted else { continue }
            // A pack that points at a missing or oversized entry is refused whole.
            guard let size = archive.entries[entry.f]?.size, size <= limit(for: entry.n) else { return nil }
            total += size
            stickers.append(Item(path: entry.f, fileName: fileName))
        }
        guard !stickers.isEmpty, total <= maxTotalBytes else { return nil }
        // The cover must be one of the checked animated stickers; anything else keeps the static icon.
        let cover = stickers.first { $0.path == manifest.cover && isLottie($0.fileName) }?.path
        return Pack(name: name, stickers: stickers, cover: cover, revision: max(1, manifest.rev ?? 1), id: manifest.id)
    }

    /// How many of the pack's stickers passed the checks, and how many of those are now in the library, counting those
    /// it already held.
    @concurrent nonisolated static func install(_ pack: Pack, file: String, into library: StickerLibrary, replacing: Bool = false)
        async -> (present: Int, accepted: Int)
    {
        guard let archive = archive(file: file) else { return (0, 0) }
        // The library name ends with the entry's own name, so it carries the extension the checks use.
        let accepted = pack.stickers.compactMap { item -> (name: String, data: Data)? in
            guard let data = archive.read(item.path, limit: limit(for: item.fileName)), accepts(data, name: item.fileName)
            else { return nil }
            return (item.fileName, data)
        }
        guard !accepted.isEmpty else { return (0, 0) }
        return (await library.install(accepted, replacing: replacing), accepted.count)
    }

    /// One sticker of the pack, checked as an install would, in a temporary folder of its own under its library name, so it
    /// can be sent before the pack is added. Nil when it fails the checks or can't be written.
    @concurrent nonisolated static func sticker(_ item: Item, file: String) async -> URL? {
        guard let data = archive(file: file)?.read(item.path, limit: limit(for: item.fileName)),
            accepts(data, name: item.fileName)
        else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: item.fileName))
        } catch {
            // Nothing was sent; the user is left with the sheet as it was.
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return folder.appending(path: item.fileName)
    }

    nonisolated static func limit(for name: String) -> Int {
        isLottie(name) ? LottieSticker.maxFileBytes : maxImageBytes
    }

    nonisolated static func isLottie(_ name: String) -> Bool {
        (name as NSString).pathExtension.lowercased() == StickerLibrary.lottieExtension
    }

    /// The title without control or formatting characters (bidi overrides), shortened, made safe for a file name.
    nonisolated static func packName(_ title: String) -> String? {
        let clean = String(title.unicodeScalars.filter { !isControl($0) })
        var short = String(clean.prefix(maxTitleLength))
        while short.utf8.count > maxTitleBytes { short.removeLast() }
        return Sticker.sanitizedPack(short)
    }

    /// Control and formatting characters, such as bidi overrides.
    nonisolated static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        [.control, .format].contains(scalar.properties.generalCategory)
    }

    /// The library file name `<pack>__<emoji>__<name>`, or nil when the entry's name is refused.
    nonisolated static func fileName(for entry: Entry, pack: String) -> String? {
        let name = entry.n
        guard !entry.f.isEmpty, !name.isEmpty, name.utf8.count <= maxNameBytes, !name.hasPrefix("."),
            !name.contains("/"), !name.contains("\\"), !name.contains(Sticker.separator),
            !name.unicodeScalars.contains(where: isControl),
            StickerLibrary.imageExtensions.contains((name as NSString).pathExtension.lowercased())
        else { return nil }
        // One emoji at most; it is part of the file name, so path separators can't be in it (as in StickerPackView).
        let emoji =
            (entry.e ?? "").first { character in
                !character.isWhitespace && !["/", "_", "\\"].contains(character)
                    && character.unicodeScalars.first.map(isControl) == false
            }.map(String.init) ?? ""
        return [pack, emoji.utf8.count <= maxEmojiBytes ? emoji : "", name].joined(separator: Sticker.separator)
    }

    /// The same checks a received sticker gets: Lottie files must unpack to a plain animation that fits, and images
    /// must be what their extension says.
    nonisolated static func accepts(_ data: Data, name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard isLottie(name) else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
                let expected = UTType(filenameExtension: ext), type.conforms(to: expected),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int
            else { return false }
            return (1...maxImageSide).contains(width) && (1...maxImageSide).contains(height)
        }
        return LottieSticker.parse(data) != nil
    }
}

/// The entries of a zip, read from its central directory, and their bytes inflated up to a limit.
/// Refuses zip64, encrypted entries, methods other than stored and deflate, duplicate names and anything malformed.
struct StickerPackArchive: Sendable {
    struct Entry: Sendable {
        let method: Int
        let compressedSize: Int
        let size: Int
        let headerOffset: Int
    }

    nonisolated static let maxEntries = 512

    let data: Data
    let entries: [String: Entry]

    nonisolated init?(_ data: Data, maxEntries: Int = Self.maxEntries) {
        let eocdSize = 22
        guard data.count >= eocdSize else { return nil }
        // The end record sits at the end, after a comment of up to 64 KB.
        let lowest = max(0, data.count - eocdSize - 0xFFFF)
        guard
            let end = stride(from: data.count - eocdSize, through: lowest, by: -1).first(where: {
                Self.u32(data, $0) == 0x0605_4b50
            }),
            Self.u16(data, end + 4) == 0, Self.u16(data, end + 6) == 0
        else { return nil }
        let count = Self.u16(data, end + 10)
        let directorySize = Self.u32(data, end + 12)
        let directoryOffset = Self.u32(data, end + 16)
        // 0xFFFF and 0xFFFFFFFF mean the real values are in a zip64 record.
        guard count != 0xFFFF, count == Self.u16(data, end + 8), count <= maxEntries,
            directoryOffset != 0xFFFF_FFFF, directoryOffset + directorySize <= end
        else { return nil }
        var entries: [String: Entry] = [:]
        var offset = directoryOffset
        for _ in 0..<count {
            guard offset + 46 <= end, Self.u32(data, offset) == 0x0201_4b50 else { return nil }
            let flags = Self.u16(data, offset + 8)
            let method = Self.u16(data, offset + 10)
            let compressedSize = Self.u32(data, offset + 20)
            let size = Self.u32(data, offset + 24)
            let nameLength = Self.u16(data, offset + 28)
            let next = offset + 46 + nameLength + Self.u16(data, offset + 30) + Self.u16(data, offset + 32)
            let headerOffset = Self.u32(data, offset + 42)
            guard flags & 1 == 0, method == 0 || method == 8, compressedSize != 0xFFFF_FFFF, size != 0xFFFF_FFFF,
                headerOffset != 0xFFFF_FFFF, headerOffset + compressedSize <= directoryOffset, next <= end,
                let name = String(
                    bytes: data[data.startIndex + offset + 46..<data.startIndex + offset + 46 + nameLength],
                    encoding: .utf8),
                entries[name] == nil
            else { return nil }
            entries[name] = Entry(method: method, compressedSize: compressedSize, size: size, headerOffset: headerOffset)
            offset = next
        }
        self.data = data
        self.entries = entries
    }

    /// The entry's bytes; nil when it is missing, larger than `limit`, or doesn't unpack to the size the directory
    /// gives. A leading slash is refused.
    nonisolated func read(_ path: String, limit: Int) -> Data? {
        // The same exact key `pack(in:)` checked, so the size it summed is the size read here.
        guard let entry = entries[path], entry.size <= limit, Self.u32(data, entry.headerOffset) == 0x0403_4b50 else {
            return nil
        }
        let start = entry.headerOffset + 30 + Self.u16(data, entry.headerOffset + 26) + Self.u16(data, entry.headerOffset + 28)
        guard start + entry.compressedSize <= data.count else { return nil }
        let compressed = data[data.startIndex + start..<data.startIndex + start + entry.compressedSize]
        guard entry.method == 8 else { return entry.compressedSize == entry.size ? Data(compressed) : nil }
        guard entry.size > 0 else { return nil }
        // One spare byte: a stream longer than the directory says fills it and is refused rather than cut.
        var output = [UInt8](repeating: 0, count: entry.size + 1)
        let written = compressed.withUnsafeBytes { source in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(&output, entry.size + 1, base, source.count, nil, COMPRESSION_ZLIB)
        }
        return written == entry.size ? Data(output[..<entry.size]) : nil
    }

    /// Little-endian integers; 0 past the end, which every caller then refuses.
    private nonisolated static func u16(_ data: Data, _ offset: Int) -> Int {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        let i = data.startIndex + offset
        return Int(data[i]) | Int(data[i + 1]) << 8
    }

    private nonisolated static func u32(_ data: Data, _ offset: Int) -> Int {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        let i = data.startIndex + offset
        return Int(data[i]) | Int(data[i + 1]) << 8 | Int(data[i + 2]) << 16 | Int(data[i + 3]) << 24
    }
}
