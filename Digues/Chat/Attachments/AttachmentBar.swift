import Compression
import Foundation
import ImageIO
import Observation
import UIKit

/// The apps in the attachment sheet's tab bar, chosen in Settings → Personalization → Attachment Bar: up to three, the poll
/// by default. Each app keeps its own copy of its file, so it works offline and after its catalogue drops it.
@MainActor @Observable final class AttachmentBar {
    static let shared = AttachmentBar(
        directory: .applicationSupportDirectory.appending(path: "attachment-apps", directoryHint: .isDirectory),
        defaults: .standard)
    nonisolated static let maxEntries = 3

    struct Entry: Codable, Identifiable, Hashable, Sendable {
        enum Icon: Codable, Hashable, Sendable { case app, symbol(String), emoji(String) }

        let id: UUID
        let appId: String
        let name: String
        let summary: String
        /// The stored file inside the entry's folder; nil for the poll, which finds its file when it sends.
        let fileName: String?
        var icon: Icon

        var isPoll: Bool { appId == PollSchema.appId }
        /// "Poll" in the app's language for the built-in poll, the app's own name otherwise.
        var displayName: String { isPoll ? String(localized: "Poll") : name }

        // The poll keeps one id, so its tab stays the same entry across launches.
        static let poll = Entry(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)), appId: PollSchema.appId, name: "", summary: "",
            fileName: nil, icon: .app)
    }

    private(set) var entries: [Entry]
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let defaults: UserDefaults
    private nonisolated static let key = "attachmentBarApps"

    /// Reads synchronously, so the sheet's first frame already has its final tabs.
    init(directory: URL, defaults: UserDefaults) {
        self.directory = directory
        self.defaults = defaults
        // Entries this version can't read are skipped, not the whole list.
        struct Saved: Decodable {
            let entry: Entry?
            init(from decoder: any Decoder) throws { entry = try? Entry(from: decoder) }
        }
        guard let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([Saved].self, from: data)
        else {
            entries = [.poll]
            return
        }
        // An entry whose file is gone (a restore without it) is dropped rather than shown broken.
        entries = saved.compactMap(\.entry).filter { entry in
            entry.fileName.map { FileManager.default.fileExists(atPath: Self.file(entry, $0, in: directory).path) }
                ?? entry.isPoll
        }
    }

    var isDefault: Bool { entries == [.poll] }

    func contains(appId: String) -> Bool { entries.contains { $0.appId == appId } }

    func fileURL(_ entry: Entry) -> URL? { entry.fileName.map { Self.file(entry, $0, in: directory) } }

    /// The app's own icon, decoded from disk once and cached by path.
    func iconImage(_ entry: Entry) -> UIImage? {
        guard entry.fileName != nil else { return nil }
        let path = directory.appending(path: entry.id.uuidString).appending(path: Self.iconName).path
        return UIImage.downsampled(contentsOfFile: path, maxPixelSize: 216)
    }

    enum AddError: Error { case full, duplicate, missingTarget }

    /// Stores the app's file and icon, then lists it, at the end or in the place of `replacing`; nothing changes if a
    /// write fails. Returns the new entry's id.
    @discardableResult func add(
        appId: String, name: String, summary: String, fileName: String, file: Data, icon: Data?, replacing: UUID? = nil
    ) async throws -> UUID {
        try check(appId: appId, replacing: replacing)
        guard appId != PollSchema.appId else {
            // The poll sends through its native form, which finds its own file.
            place(.poll, replacing: replacing)
            return Entry.poll.id
        }
        let stored = Self.safeName(fileName)
        // A new id and folder each time, so the app it replaces stays whole until the new one is listed.
        let entry = Entry(id: UUID(), appId: appId, name: name, summary: summary, fileName: stored, icon: .app)
        let folder = directory.appending(path: entry.id.uuidString)
        try await Self.write(file, named: stored, icon: icon, to: folder)
        do {
            // Backing out, or another change to the list during the write, leaves the bar as it was.
            try Task.checkCancellation()
            try check(appId: appId, replacing: replacing)
        } catch {
            await Self.delete(folder)
            throw error
        }
        place(entry, replacing: replacing)
        return entry.id
    }

    private func check(appId: String, replacing: UUID?) throws {
        if let replacing {
            guard entries.contains(where: { $0.id == replacing }) else { throw AddError.missingTarget }
        } else {
            guard entries.count < Self.maxEntries else { throw AddError.full }
        }
        guard !entries.contains(where: { $0.appId == appId && $0.id != replacing }) else { throw AddError.duplicate }
    }

    private func place(_ entry: Entry, replacing: UUID?) {
        if let replacing {
            guard let index = entries.firstIndex(where: { $0.id == replacing }) else { return }
            let old = entries[index]
            entries[index] = entry
            deleteFolders(of: [old])
        } else {
            entries.append(entry)
        }
        save()
    }

    func remove(atOffsets offsets: IndexSet) {
        let removed = offsets.map { entries[$0] }
        entries.remove(atOffsets: offsets)
        save()
        deleteFolders(of: removed)
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func setIcon(_ icon: Entry.Icon, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].icon = icon
        save()
    }

    func reset() {
        let removed = entries
        entries = [.poll]
        save()
        deleteFolders(of: removed)
    }

    private func deleteFolders(of removed: [Entry]) {
        let folders = removed.filter { $0.fileName != nil }.map { directory.appending(path: $0.id.uuidString) }
        Task { for folder in folders { await Self.delete(folder) } }
    }

    private func save() {
        // shortcut: an encode failure keeps the last saved list, which can't happen with these plain fields.
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }

    private nonisolated static func file(_ entry: Entry, _ name: String, in directory: URL) -> URL {
        directory.appending(path: entry.id.uuidString).appending(path: name)
    }

    /// The icon beside the app; a dot name no app file can take (see `safeName`).
    private nonisolated static let iconName = ".icon.png"

    /// A file name that stays inside the entry's folder and keeps the name recipients see.
    nonisolated static func safeName(_ name: String) -> String {
        let last = (name as NSString).lastPathComponent
        return last.isEmpty || last.hasPrefix(".") || last == "/" ? "app.xdc" : last
    }

    @concurrent private static func write(_ file: Data, named name: String, icon: Data?, to folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try file.write(to: folder.appending(path: name), options: .atomic)
            if let thumbnail = icon.flatMap(thumbnail) {
                try thumbnail.write(to: folder.appending(path: iconName), options: .atomic)
            }
        } catch {
            // Nothing half-written stays behind; the caller lists nothing.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// A 216 px PNG of an icon from outside: the largest it shows (72 pt at 3x), decoded once here rather than in
    /// every frame. Nil for anything that isn't an image or claims more than 4096 px a side.
    nonisolated static func thumbnail(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            (1...4096).contains(width), (1...4096).contains(height),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 216,
                ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image).pngData()
    }

    @concurrent private static func delete(_ folder: URL) async {
        // A folder that can't be deleted only costs its disk space; the list no longer names it.
        try? FileManager.default.removeItem(at: folder)
    }

    /// A private copy for the send, which deletes what it is given; the stored file must stay.
    @concurrent static func outgoing(_ file: URL) async throws -> OutgoingAttachment {
        let target = try AttachmentExport.privateURL(filename: file.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: file, to: target)
        } catch {
            // The empty private folder goes too; the stored file is untouched.
            try? FileManager.default.removeItem(at: target.deletingLastPathComponent())
            throw error
        }
        return OutgoingAttachment(url: target, viewtype: "Webxdc", filename: file.lastPathComponent)
    }
}

/// Reads an app's name and icon out of its `.xdc` file, a zip archive the user picked; nil for anything else.
enum XdcArchive {
    struct Info: Equatable {
        let name: String
        let icon: Data?
    }

    private static let maxManifestBytes = 64_000
    private static let maxIconBytes = 1_000_000

    nonisolated static func read(_ data: Data) -> Info? {
        let bytes = [UInt8](data)
        guard let entries = centralDirectory(bytes), entries["index.html"] != nil else { return nil }
        let manifest = entries["manifest.toml"].flatMap { extract(bytes, $0, limit: maxManifestBytes) }
        let name = manifest.flatMap { manifestName(String(decoding: $0, as: UTF8.self)) } ?? ""
        let icon = (entries["icon.png"] ?? entries["icon.jpg"]).flatMap { extract(bytes, $0, limit: maxIconBytes) }
        return Info(name: name, icon: icon)
    }

    /// The top-level `name = "..."` of a manifest, before any table.
    nonisolated static func manifestName(_ toml: String) -> String? {
        for line in toml.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("[") { return nil }
            guard text.hasPrefix("name"), let equals = text.firstIndex(of: "=") else { continue }
            guard text[..<equals].trimmingCharacters(in: .whitespaces) == "name" else { continue }
            let value = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            guard value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote else {
                return nil
            }
            let name = value.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : String(name.prefix(64))
        }
        return nil
    }

    private struct Entry {
        let method: Int
        let compressed: Int
        let size: Int
        let localOffset: Int
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ i: Int) -> Int { u16(b, i) | u16(b, i + 2) << 16 }

    private static let wanted: Set<String> = ["index.html", "manifest.toml", "icon.png", "icon.jpg"]

    /// The few top-level files read here, by name, from the end-of-central-directory record.
    private static func centralDirectory(_ b: [UInt8]) -> [String: Entry]? {
        guard b.count >= 22 else { return nil }
        var end = b.count - 22
        let stop = max(0, b.count - 22 - 65_535)
        // The record ends the file: its comment length must reach exactly to the end.
        while end >= stop, u32(b, end) != 0x0605_4b50 || u16(b, end + 20) != b.count - end - 22 { end -= 1 }
        guard end >= stop else { return nil }
        let count = u16(b, end + 10)
        var at = u32(b, end + 16)
        var entries: [String: Entry] = [:]
        for _ in 0..<count {
            guard at + 46 <= b.count, u32(b, at) == 0x0201_4b50 else { return nil }
            let nameLength = u16(b, at + 28)
            let skip = u16(b, at + 30) + u16(b, at + 32)
            guard at + 46 + nameLength <= b.count else { return nil }
            let name = String(decoding: b[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            if wanted.contains(name) {
                entries[name] = Entry(
                    method: u16(b, at + 10), compressed: u32(b, at + 20), size: u32(b, at + 24),
                    localOffset: u32(b, at + 42))
            }
            at += 46 + nameLength + skip
        }
        return entries
    }

    private static func extract(_ b: [UInt8], _ entry: Entry, limit: Int) -> Data? {
        let at = entry.localOffset
        guard entry.size > 0, entry.size <= limit, at + 30 <= b.count, u32(b, at) == 0x0403_4b50 else { return nil }
        let start = at + 30 + u16(b, at + 26) + u16(b, at + 28)
        guard start + entry.compressed <= b.count else { return nil }
        let packed = b[start..<(start + entry.compressed)]
        switch entry.method {
        case 0:
            return packed.count == entry.size ? Data(packed) : nil
        case 8:
            // One spare byte: a stream longer than it claims fills it and is refused rather than cut.
            var output = [UInt8](repeating: 0, count: entry.size + 1)
            let written = packed.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return 0 }
                return compression_decode_buffer(&output, entry.size + 1, base, source.count, nil, COMPRESSION_ZLIB)
            }
            return written == entry.size ? Data(output[..<entry.size]) : nil
        default:
            return nil
        }
    }
}

/// Geometry of the attachment sheet's tab bar. Up to six tabs share a fixed capsule; from seven it scrolls,
/// with 72 pt buttons every 62 pt and a 35 pt margin around the tab it brings into view.
enum AttachmentTabBarLayout {
    nonisolated static let buttonWidth: CGFloat = 72
    nonisolated static let pitch: CGFloat = 62
    nonisolated static let revealMargin: CGFloat = 35

    nonisolated static func scrolls(count: Int) -> Bool { count >= 7 }

    /// The capsule's width while it doesn't scroll.
    nonisolated static func staticWidth(count: Int) -> CGFloat {
        CGFloat(count) * (count >= 6 ? 58 : (count == 5 ? 68 : 80))
    }

    nonisolated static func contentWidth(count: Int) -> CGFloat {
        count > 0 ? buttonWidth + CGFloat(count - 1) * pitch : 0
    }

    /// Where to scroll so the tab at `index` shows with its margin; nil when it already does.
    nonisolated static func scrollTarget(index: Int, count: Int, offset: CGFloat, viewport: CGFloat) -> CGFloat? {
        let left = CGFloat(index) * pitch
        let maxOffset = max(0, contentWidth(count: count) - viewport)
        let lowest = min(maxOffset, max(0, left + buttonWidth + revealMargin - viewport))
        let highest = max(0, min(maxOffset, left - revealMargin))
        if offset > highest { return highest }
        if offset < lowest { return lowest }
        return nil
    }
}
