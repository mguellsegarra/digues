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

/// The stickers on this device, in Parla's flat folder format. The packs and their order are not per profile:
/// a sticker is a file, not an id. What was sent recently is.
@MainActor @Observable final class StickerLibrary {
    static let shared = StickerLibrary(
        directory: URL.applicationSupportDirectory.appending(path: "Stickers", directoryHint: .isDirectory),
        bundledDirectory: Bundle.main.resourceURL)

    let directory: URL
    /// Packs in the user's order (new ones last, alphabetically), each sorted by original file name.
    private(set) var packs: [StickerPack] = []
    /// Sent from the panel, newest first; at most `recentLimit`. Published when the panel opens, not on each send.
    private(set) var recent: [String]
    @ObservationIgnored private let reloads = Coalescer()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let bundledDirectory: URL?

    static let orderKey = "stickerPackOrder"
    static let recentKey = "recentStickers"
    /// Bundled pack names already copied into `directory`, so removing or renaming a pack stays respected.
    static let seededPacksKey = "stickerSeededPacks"
    /// Bundled sticker file names already copied into `directory`, so pack updates add new stickers without restoring deleted ones.
    static let seededFilesKey = "stickerSeededFiles"
    /// Where the selected profile's recents are stored; the bare key until a profile is selected.
    @ObservationIgnored private var recentKey = StickerLibrary.recentKey
    static let recentLimit = 20

    init(directory: URL, defaults: UserDefaults = .standard, bundledDirectory: URL? = nil) {
        self.directory = directory
        self.defaults = defaults
        self.bundledDirectory = bundledDirectory
        recent = defaults.stringArray(forKey: recentKey) ?? []
    }

    static func recentKey(_ accountId: Int) -> String { "\(recentKey).\(accountId)" }

    /// Recents follow the profile on screen.
    func select(accountId: Int) {
        recentKey = Self.recentKey(accountId)
        // Recents from before profiles had their own go to the first profile that opens.
        if let shared = defaults.stringArray(forKey: Self.recentKey) {
            if defaults.object(forKey: recentKey) == nil { defaults.set(shared, forKey: recentKey) }
            defaults.removeObject(forKey: Self.recentKey)
        }
        recent = defaults.stringArray(forKey: recentKey) ?? []
    }

    /// Recently sent stickers that are still in the library.
    var recentStickers: [Sticker] {
        let all = Dictionary(packs.flatMap(\.stickers).map { ($0.fileName, $0) }, uniquingKeysWith: { a, _ in a })
        return recent.compactMap { all[$0] }
    }

    /// Stickers tagged with `text` when it is a single emoji, in pack order; skin tones and presentation selectors aside.
    func stickers(matching text: String) -> [Sticker] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 1, BubbleContentKind.isLargeEmoji(trimmed) else { return [] }
        let key = Self.emojiKey(trimmed)
        return packs.flatMap(\.stickers).filter { sticker in sticker.emoji.contains { Self.emojiKey(String($0)) == key } }
    }

    nonisolated private static func emojiKey(_ emoji: String) -> String {
        String(
            String.UnicodeScalarView(
                emoji.unicodeScalars.filter { $0.value != 0xFE0F && !(0x1F3FB...0x1F3FF).contains($0.value) }))
    }

    private var storedOrder: [String] { defaults.stringArray(forKey: Self.orderKey) ?? [] }

    /// Remembers a sent sticker. It shows the next time the panel opens (`applyStoredOrder`), so the grid never moves
    /// under the finger. The pack order stays the one set in Settings.
    func noteSent(_ sticker: Sticker) {
        let stored = defaults.stringArray(forKey: recentKey) ?? []
        let recent = [sticker.fileName] + stored.filter { $0 != sticker.fileName }
        defaults.set(Array(recent.prefix(Self.recentLimit)), forKey: recentKey)
    }

    /// Publishes what `noteSent` stored; synchronous, so the panel's first frame already has it.
    func applyStoredOrder() {
        let stored = defaults.stringArray(forKey: recentKey) ?? []
        if recent != stored { recent = stored }
        let ordered = Self.ordered(packs, by: storedOrder)
        if ordered != packs { packs = ordered }
    }

    func clearRecent() {
        recent = []
        defaults.removeObject(forKey: recentKey)
    }

    /// Settings' drag to reorder.
    func movePacks(fromOffsets source: IndexSet, toOffset destination: Int) {
        var names = packs.map(\.name)
        names.move(fromOffsets: source, toOffset: destination)
        setOrder(names)
    }

    private func setOrder(_ names: [String]) {
        defaults.set(names, forKey: Self.orderKey)
        packs = Self.ordered(packs, by: names)
    }

    /// Packs in `order`; the ones it doesn't name keep their place after them.
    nonisolated static func ordered(_ packs: [StickerPack], by order: [String]) -> [StickerPack] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        // Unnamed packs rank after every named one, in their current order, so no two keys tie.
        func key(_ item: (offset: Int, element: StickerPack)) -> Int { rank[item.element.name] ?? order.count + item.offset }
        return packs.enumerated().sorted { key($0) < key($1) }.map(\.element)
    }

    func path(_ sticker: Sticker) -> String { directory.appending(path: sticker.fileName).path }

    @discardableResult
    func reload() -> Task<Void, Never> {
        reloads.run { [weak self] in
            guard let self else { return }
            if let bundledDirectory {
                let alreadySeededPacks = Set(defaults.stringArray(forKey: Self.seededPacksKey) ?? [])
                let alreadySeededFiles = Set(defaults.stringArray(forKey: Self.seededFilesKey) ?? [])
                let result = await Self.seedBundled(
                    from: bundledDirectory, into: directory, seededPacks: alreadySeededPacks,
                    seededFiles: alreadySeededFiles)
                if !result.packs.isEmpty {
                    defaults.set(Array(alreadySeededPacks.union(result.packs)).sorted(), forKey: Self.seededPacksKey)
                }
                if !result.files.isEmpty {
                    defaults.set(Array(alreadySeededFiles.union(result.files)).sorted(), forKey: Self.seededFilesKey)
                }
            }
            let scanned = await Self.scan(directory)
            recent = defaults.stringArray(forKey: recentKey) ?? []
            packs = Self.ordered(scanned, by: storedOrder)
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
        defaults.set(storedOrder.map { $0 == pack.name ? name : $0 }, forKey: Self.orderKey)
        // shortcut: recents are file names, so renamed stickers leave Recently Used; map them if that gets noticed.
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

    nonisolated static let lottieExtension = "tgs"
    #if os(iOS)
        nonisolated static let imageExtensions: Set<String> = ["gif", "webp", "png", "jpg", "jpeg", "heic", lottieExtension]
    #else
        nonisolated static let imageExtensions: Set<String> = ["gif", "webp", "png", "jpg", "jpeg", "heic"]
    #endif

    @concurrent private static func importFiles(_ urls: [URL], into pack: String, directory: URL) async -> Int {
        let files = FileManager.default
        var added = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let found =
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                ? (files.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])?
                    .compactMap { $0 as? URL } ?? []) : [url]
            for file in found where imageExtensions.contains(file.pathExtension.lowercased()) && isPlainFile(file) {
                let name = file.lastPathComponent
                let target = Sticker(fileName: name)?.fileName ?? [pack, "", name].joined(separator: Sticker.separator)
                let destination = directory.appending(path: target)
                guard !files.fileExists(atPath: destination.path) else { continue }
                do {
                    try files.createDirectory(at: directory, withIntermediateDirectories: true)
                    try files.copyItem(at: file, to: destination)
                    added += 1
                } catch {
                    // Skip this file; the rest still import.
                }
            }
        }
        return added
    }

    /// A link in a downloaded pack could point at any file of the app, which a sent sticker would then carry.
    nonisolated private static func isPlainFile(_ file: URL) -> Bool {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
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
            // The pack keeps its old name.
        }
    }

    @concurrent private static func scan(_ directory: URL) async -> [StickerPack] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            return []  // no sticker kept yet
        }
        // A link imported before the check existed is never shown, so it can't be sent.
        let stickers = names.filter { isPlainFile(directory.appending(path: $0)) }.compactMap(Sticker.init(fileName:))
            .sorted { $0.displayName < $1.displayName }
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

    @concurrent private static func seedBundled(
        from bundledDirectory: URL, into directory: URL, seededPacks: Set<String>, seededFiles: Set<String>
    ) async -> (packs: Set<String>, files: Set<String>) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: bundledDirectory.path) else { return ([], []) }
        let existingNames = (try? files.contentsOfDirectory(atPath: directory.path)) ?? []
        let existingPacks = Set(existingNames.compactMap { Sticker(fileName: $0)?.pack })
        let grouped = Dictionary(
            grouping: names.compactMap { name -> (URL, Sticker)? in
                let source = bundledDirectory.appending(path: name)
                guard imageExtensions.contains(source.pathExtension.lowercased()), isPlainFile(source),
                    let sticker = Sticker(fileName: name)
                else { return nil }
                return (source, sticker)
            },
            by: { $0.1.pack })
        guard !grouped.isEmpty else { return ([], []) }
        var completedPacks: Set<String> = []
        var copiedFiles: Set<String> = []
        for (pack, items) in grouped {
            // Skip a previously seeded pack that the user removed or renamed; still top up one they kept.
            if seededPacks.contains(pack) && !existingPacks.contains(pack) { continue }
            var allCopied = true
            for (source, sticker) in items {
                let destination = directory.appending(path: sticker.fileName)
                if seededFiles.contains(sticker.fileName) {
                    refreshArtwork(at: destination, from: source)
                    continue
                }
                if files.fileExists(atPath: destination.path) {
                    copiedFiles.insert(sticker.fileName)
                    continue
                }
                do {
                    try files.createDirectory(at: directory, withIntermediateDirectories: true)
                    try files.copyItem(at: source, to: destination)
                    copiedFiles.insert(sticker.fileName)
                } catch {
                    allCopied = false  // retry on the next reload
                }
            }
            if allCopied && !seededPacks.contains(pack) { completedPacks.insert(pack) }
        }
        return (completedPacks, copiedFiles)
    }

    /// Swaps a kept bundled sticker for the artwork shipped with this build; a removed one stays removed.
    nonisolated private static func refreshArtwork(at destination: URL, from source: URL) {
        let files = FileManager.default
        func size(_ url: URL) -> Int? { (try? files.attributesOfItem(atPath: url.path))?[.size] as? Int }
        guard let current = size(destination), current != size(source) else { return }
        let staged = destination.deletingLastPathComponent().appending(path: ".\(UUID().uuidString)")
        do {
            try files.copyItem(at: source, to: staged)
            _ = try files.replaceItemAt(destination, withItemAt: staged)
        } catch {
            try? files.removeItem(at: staged)  // the user keeps the previous artwork; retried on the next reload
        }
    }

    @concurrent private static func delete(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }
}
