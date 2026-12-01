import Foundation

/// One file in the sticker folder. As in Parla, the name is `<pack>__<emoji>__<original name>`: the pack and its emoji
/// live in the file name, and a pack exists while at least one file carries its prefix.
struct Sticker: Hashable, Sendable, Identifiable {
    let fileName: String
    let pack: String
    /// Empty when none was set.
    let emoji: String
    /// The original file name; for a sticker kept from a chat, core's content hash, so a second copy is detected.
    let displayName: String
    var id: String { fileName }

    static let separator = "__"

    /// nil for files that aren't stickers.
    init?(fileName: String) {
        let parts = fileName.split(separator: Self.separator, maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, !parts[2].isEmpty else { return nil }
        self.fileName = fileName
        pack = String(parts[0])
        emoji = String(parts[1])
        displayName = String(parts[2])
    }

    /// The pack name made safe for the file name (no path separators, no `__`); nil when nothing is left.
    static func sanitizedPack(_ name: String) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing("/", with: "-").replacing("\\", with: "-").replacing("_", with: "-")
        return clean.isEmpty || clean == "." || clean == ".." ? nil : clean
    }
}

struct StickerPack: Hashable, Sendable, Identifiable {
    let name: String
    let stickers: [Sticker]
    var id: String { name }
}

/// The stickers on this device, in Parla's flat folder format. Not per profile: a sticker is a file, not an id.
@MainActor @Observable final class StickerLibrary {
    static let shared = StickerLibrary(
        directory: URL.applicationSupportDirectory.appending(path: "Stickers", directoryHint: .isDirectory))

    let directory: URL
    /// Packs in alphabetical order, each sorted by original file name.
    private(set) var packs: [StickerPack] = []
    @ObservationIgnored private let reloads = Coalescer()

    init(directory: URL) { self.directory = directory }

    func path(_ sticker: Sticker) -> String { directory.appending(path: sticker.fileName).path }

    @discardableResult
    func reload() -> Task<Void, Never> {
        reloads.run { [weak self] in
            guard let self else { return }
            packs = await Self.scan(directory)
        }
    }

    /// Copies a sticker file from a chat into `pack`. Returns false when the pack already holds it.
    func add(file: String, to pack: String) async throws -> Bool {
        let added = try await Self.copy(file, into: directory, pack: pack)
        await reload().value
        return added
    }

    func remove(_ sticker: Sticker) async {
        await Self.delete(directory.appending(path: sticker.fileName))
        await reload().value
    }

    /// Deletes every sticker of a pack, which removes the pack.
    func remove(_ pack: StickerPack) async {
        for sticker in pack.stickers { await Self.delete(directory.appending(path: sticker.fileName)) }
        await reload().value
    }

    /// Renames a pack. A sticker the destination already holds is the same file (names are content hashes), so the
    /// source copy is dropped and the packs merge, as in Parla.
    func rename(_ pack: StickerPack, to name: String) async {
        guard name != pack.name else { return }
        for sticker in pack.stickers {
            await Self.move(sticker, to: [name, sticker.emoji, sticker.displayName], in: directory)
        }
        await reload().value
    }

    /// The emoji the sticker stands for; empty clears it.
    func setEmoji(_ emoji: String, for sticker: Sticker) async {
        await Self.move(sticker, to: [sticker.pack, emoji, sticker.displayName], in: directory)
        await reload().value
    }

    /// Imports image files and folders picked in Files, such as Parla's extracted sticker download. Files named in
    /// Parla's format keep their pack and emoji; others go into `pack`. Returns how many were added.
    func importFiles(_ urls: [URL], into pack: String) async -> Int {
        let added = await Self.importFiles(urls, into: pack, directory: directory)
        await reload().value
        return added
    }

    nonisolated static let imageExtensions: Set<String> = ["gif", "webp", "png", "jpg", "jpeg", "heic"]

    @concurrent private static func importFiles(_ urls: [URL], into pack: String, directory: URL) async -> Int {
        let files = FileManager.default
        var added = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let found =
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                ? (files.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []) : [url]
            for file in found where imageExtensions.contains(file.pathExtension.lowercased()) {
                let name = file.lastPathComponent
                let target = Sticker(fileName: name)?.fileName ?? [pack, "", name].joined(separator: Sticker.separator)
                let destination = directory.appending(path: target)
                guard !files.fileExists(atPath: destination.path) else { continue }
                do {
                    try files.createDirectory(at: directory, withIntermediateDirectories: true)
                    try files.copyItem(at: file, to: destination)
                    added += 1
                } catch {
                    Log.warning("Sticker not imported: \(error)")
                }
            }
        }
        return added
    }

    @concurrent private static func move(_ sticker: Sticker, to parts: [String], in directory: URL) async {
        let source = directory.appending(path: sticker.fileName)
        let destination = directory.appending(path: parts.joined(separator: Sticker.separator))
        guard source != destination else { return }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: source)
            } else {
                try FileManager.default.moveItem(at: source, to: destination)
            }
        } catch {
            Log.warning("Sticker not renamed: \(error)")
        }
    }

    @concurrent private static func scan(_ directory: URL) async -> [StickerPack] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            return []  // no sticker kept yet
        }
        let stickers = names.compactMap(Sticker.init(fileName:)).sorted { $0.displayName < $1.displayName }
        return Dictionary(grouping: stickers, by: \.pack)
            .map { StickerPack(name: $0.key, stickers: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @concurrent private static func copy(_ file: String, into directory: URL, pack: String) async throws -> Bool {
        let displayName = URL(fileURLWithPath: file).lastPathComponent
        let files = FileManager.default
        let existing = (try? files.contentsOfDirectory(atPath: directory.path)) ?? []
        if existing.contains(where: {
            guard let sticker = Sticker(fileName: $0) else { return false }
            return sticker.pack == pack && sticker.displayName == displayName
        }) {
            return false
        }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = [pack, "", displayName].joined(separator: Sticker.separator)
        try files.copyItem(atPath: file, toPath: directory.appending(path: name).path)
        return true
    }

    @concurrent private static func delete(_ url: URL) async {
        do { try FileManager.default.removeItem(at: url) } catch { Log.warning("Sticker not removed: \(error)") }
    }
}
