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
    /// Packs in the user's order (newly added ones first, unnamed ones after them alphabetically), each sorted by
    /// original file name.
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
    /// Per pack part (`partKey`): the revision installed and the chat it was added from, so only that chat offers updates.
    static let revisionsKey = "stickerPackRevisions"
    /// Where the selected profile's recents are stored; the bare key until a profile is selected.
    @ObservationIgnored private var recentKey = StickerLibrary.recentKey
    static let recentLimit = 20
    /// The pack that draws single-emoji messages, device-wide like the packs; nil when off.
    static let animatedEmojiPackKey = "animatedEmojiPack"
    /// Emoji key to sticker file name, stored so the first history frame already has it.
    static let animatedEmojiIndexKey = "animatedEmojiIndex"
    /// A pack with one sticker per emoji covers hundreds; ordinary packs tag a few dozen.
    nonisolated static let animatedEmojiMinimum = 100
    private(set) var animatedEmojiPack: String?
    private(set) var animatedEmoji: [String: String]
    /// Bumped when `animatedEmoji` changes, so the history can compare one number.
    private(set) var animatedEmojiRevision = 0

    init(directory: URL, defaults: UserDefaults = .standard, bundledDirectory: URL? = nil) {
        self.directory = directory
        self.defaults = defaults
        self.bundledDirectory = bundledDirectory
        recent = defaults.stringArray(forKey: recentKey) ?? []
        animatedEmojiPack = defaults.string(forKey: Self.animatedEmojiPackKey)
        animatedEmoji = defaults.dictionary(forKey: Self.animatedEmojiIndexKey)?.compactMapValues { $0 as? String } ?? [:]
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

    /// Whether a pack has enough animated stickers tagged with distinct emoji to stand in for them.
    nonisolated static func isAnimatedEmojiPack(_ pack: StickerPack) -> Bool {
        animatedEmojiIndex(pack).count >= animatedEmojiMinimum
    }

    /// The animated sticker drawn for a message that is exactly one emoji; skin tones aside.
    func animatedEmojiPath(for text: String) -> String? {
        guard !animatedEmoji.isEmpty else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 1, BubbleContentKind.isLargeEmoji(trimmed), let name = animatedEmoji[Self.emojiKey(trimmed)]
        else { return nil }
        let path = directory.appending(path: name).path
        // A sticker that can't be drawn keeps the plain emoji instead of an empty square.
        return LottieSticker.isRefused(path) ? nil : path
    }

    func setAnimatedEmojiPack(_ name: String?) {
        animatedEmojiPack = name
        defaults.set(name, forKey: Self.animatedEmojiPackKey)
        updateAnimatedEmoji()
    }

    /// A pack missing from a scan keeps the setting and its index, so a failed read doesn't turn it off; deleting the
    /// pack clears it (`forgetAnimatedEmoji`).
    private func updateAnimatedEmoji() {
        let index: [String: String]
        if let name = animatedEmojiPack {
            guard let pack = packs.first(where: { $0.name == name }) else { return }
            index = Self.animatedEmojiIndex(pack)
        } else {
            index = [:]
        }
        storeAnimatedEmoji(index)
    }

    private func forgetAnimatedEmoji(ofPack name: String) {
        if animatedEmojiPack == name, !packs.contains(where: { $0.name == name }) { setAnimatedEmojiPack(nil) }
    }

    private func storeAnimatedEmoji(_ index: [String: String]) {
        guard index != animatedEmoji else { return }
        animatedEmoji = index
        animatedEmojiRevision += 1
        defaults.set(index, forKey: Self.animatedEmojiIndexKey)
    }

    /// Each emoji's first Lottie sticker by file name.
    nonisolated static func animatedEmojiIndex(_ pack: StickerPack) -> [String: String] {
        var index: [String: String] = [:]
        for sticker in pack.stickers where sticker.fileName.lowercased().hasSuffix(".\(lottieExtension)") {
            // Free-text tags ("1", spaces) would otherwise turn ordinary characters into stickers.
            for emoji in sticker.emoji where DiguesAvatarPalette.isEmojiCharacter(emoji) && index[emojiKey(String(emoji))] == nil
            {
                index[emojiKey(String(emoji))] = sticker.fileName
            }
        }
        return index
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

    /// Moves `names` to the front of the stored pack order, keeping existing packs after them.
    private func prependToOrder(_ names: [String]) {
        guard !names.isEmpty else { return }
        let incoming = Set(names)
        defaults.set(names + storedOrder.filter { !incoming.contains($0) }, forKey: Self.orderKey)
    }

    private func forgetOrder(ofPack name: String) {
        let current = storedOrder
        let kept = current.filter { $0 != name }
        if kept.count != current.count { defaults.set(kept, forKey: Self.orderKey) }
    }

    /// Packs in `order`; the ones it doesn't name keep their place after them.
    nonisolated static func ordered(_ packs: [StickerPack], by order: [String]) -> [StickerPack] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        // Unnamed packs rank after every named one, in their current order, so no two keys tie.
        func key(_ item: (offset: Int, element: StickerPack)) -> Int { rank[item.element.name] ?? order.count + item.offset }
        return packs.enumerated().sorted { key($0) < key($1) }.map(\.element)
    }

    func path(_ sticker: Sticker) -> String { directory.appending(path: sticker.fileName).path }

    /// Decodes the still stickers the panel shows first (recents, then the first packs), one at a time.
    func warmPanel(limit: Int = 32) async {
        let first = (recentStickers + packs.flatMap(\.stickers)).prefix(limit)
        for sticker in first where !sticker.fileName.lowercased().hasSuffix(".\(Self.lottieExtension)") {
            let path = path(sticker)
            guard !Task.isCancelled else { return }
            if BubbleImageCache.cached(path) == nil { _ = await BubbleImageCache.load(path, isVideo: false) }
        }
    }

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
            updateAnimatedEmoji()
        }
    }

    /// Copies a sticker file from a chat into `pack`. Returns false when the pack already holds it.
    func add(file: String, to pack: String) async throws -> Bool {
        let result = try await Self.copy(file, into: directory, pack: pack)
        if result.added && result.isNewPack { prependToOrder([pack]) }
        await reload().value
        return result.added
    }

    /// The pack that holds a copy of this file, compared by size and then bytes; nil when none does.
    func pack(holding file: String) async -> StickerPack? {
        let candidates = packs.flatMap(\.stickers).map { (pack: $0.pack, path: path($0)) }
        guard let name = await Self.pack(holding: file, among: candidates) else { return nil }
        return packs.first { $0.name == name }
    }

    @concurrent private static func pack(holding file: String, among candidates: [(pack: String, path: String)]) async
        -> String?
    {
        let manager = FileManager.default
        func size(_ path: String) -> Int? { (try? manager.attributesOfItem(atPath: path))?[.size] as? Int }
        guard let wanted = size(file) else { return nil }
        return candidates.first { size($0.path) == wanted && manager.contentsEqual(atPath: file, andPath: $0.path) }?.pack
    }

    func remove(_ sticker: Sticker) async {
        await Self.delete(directory.appending(path: sticker.fileName))
        await reload().value
        if !packs.contains(where: { $0.name == sticker.pack }) {
            forgetSources(ofPack: sticker.pack)
            forgetOrder(ofPack: sticker.pack)
        }
        forgetAnimatedEmoji(ofPack: sticker.pack)
    }

    /// Deletes every sticker of a pack, which removes the pack.
    func remove(_ pack: StickerPack) async {
        forgetSources(ofPack: pack.name)
        for sticker in pack.stickers { await Self.delete(directory.appending(path: sticker.fileName)) }
        await reload().value
        if !packs.contains(where: { $0.name == pack.name }) { forgetOrder(ofPack: pack.name) }
        forgetAnimatedEmoji(ofPack: pack.name)
    }

    /// Renames a pack. A sticker the destination already holds is the same file (names are content hashes), so the
    /// source copy is dropped and the packs merge, as in Parla.
    func rename(_ pack: StickerPack, to name: String) async {
        guard name != pack.name else { return }
        let destinationExists = packs.contains { $0.name == name }
        var seen: Set<String> = []
        let mapped =
            storedOrder
            .filter { destinationExists || $0 != name }
            .map { $0 == pack.name ? name : $0 }
            .filter { seen.insert($0).inserted }
        defaults.set(mapped, forKey: Self.orderKey)
        // shortcut: recents are file names, so renamed stickers leave Recently Used; map them if that gets noticed.
        for sticker in pack.stickers {
            await Self.move(sticker, to: [name, sticker.emoji, sticker.displayName], in: directory)
        }
        // After the moves: a pack whose move failed keeps its name and can still be updated.
        await reload().value
        if !packs.contains(where: { $0.name == pack.name }) {
            forgetSources(ofPack: pack.name)
            if animatedEmojiPack == pack.name { setAnimatedEmojiPack(name) }
        }
    }

    /// The emoji the sticker stands for; empty clears it.
    func setEmoji(_ emoji: String, for sticker: Sticker) async {
        await Self.move(sticker, to: [sticker.pack, emoji, sticker.displayName], in: directory)
        await reload().value
    }

    /// Imports image files and folders picked in Files, such as Parla's extracted sticker download. Files named in
    /// Parla's format keep their pack and emoji; others go into `pack`. Returns how many were added.
    func importFiles(_ urls: [URL], into pack: String) async -> Int {
        let result = await Self.importFiles(urls, into: pack, directory: directory)
        prependToOrder(result.newPacks)
        await reload().value
        return result.added
    }

    /// Writes stickers named `<pack>__<emoji>__<name>`; one the pack already holds under its name is kept as it is, or
    /// with `replacing`, gets the new bytes under its existing file name. Returns how many are in the library now,
    /// counting those it already held.
    func install(_ files: [(name: String, data: Data)], replacing: Bool = false) async -> Int {
        let result = await Self.install(files, replacing: replacing, directory: directory)
        prependToOrder(result.newPacks)
        await reload().value
        return result.present
    }

    /// Whether every `<pack>__<emoji>__<name>` sticker in `names` is here, matched as `install` matches them.
    func holdsAll(of names: [String]) async -> Bool { await Self.holdsAll(of: names, directory: directory) }

    @concurrent private static func holdsAll(of names: [String], directory: URL) async -> Bool {
        let stickers = names.compactMap(Sticker.init(fileName:))
        guard !stickers.isEmpty else { return false }
        let existing = keys(in: directory)
        return stickers.allSatisfy { existing[key($0)] != nil }
    }

    /// Each sticker's key and the file name it has here.
    private nonisolated static func keys(in directory: URL) -> [String: String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Dictionary(
            names.compactMap(Sticker.init(fileName:)).map { (key($0), $0.fileName) }, uniquingKeysWith: { a, _ in a })
    }

    /// The emoji is left out: the same sticker filed under another emoji is the same sticker.
    private nonisolated static func key(_ sticker: Sticker) -> String { "\(sticker.pack)/\(sticker.displayName)" }

    /// A pack part's identity: its pack and its first sticker's name, so the parts of a split pack stay apart.
    nonisolated static func partKey(firstSticker fileName: String) -> String? { Sticker(fileName: fileName).map(key) }

    struct PackSource: Equatable, Sendable {
        let revision: Int
        let accountId: Int
        let chatId: Int
    }

    private var sources: [String: [String: Int]] {
        // One malformed entry is dropped, not every record with it.
        (defaults.dictionary(forKey: Self.revisionsKey) ?? [:]).compactMapValues { $0 as? [String: Int] }
    }

    /// The revision of a pack part and where it was added from; nil for a part added before revisions were kept.
    func source(ofPart part: String) -> PackSource? {
        guard let entry = sources[part], let revision = entry["rev"], let accountId = entry["account"],
            let chatId = entry["chat"]
        else { return nil }
        return PackSource(revision: revision, accountId: accountId, chatId: chatId)
    }

    func setSource(_ source: PackSource, ofPart part: String) {
        var all = sources
        all[part] = ["rev": source.revision, "account": source.accountId, "chat": source.chatId]
        defaults.set(all, forKey: Self.revisionsKey)
    }

    /// Pack names hold no `/`, so the prefix matches only this pack's parts.
    private func forgetSources(ofPack name: String) {
        let all = sources
        let kept = all.filter { !$0.key.hasPrefix("\(name)/") }
        if kept.count != all.count { defaults.set(kept, forKey: Self.revisionsKey) }
    }

    @concurrent private static func install(_ files: [(name: String, data: Data)], replacing: Bool, directory: URL) async
        -> (present: Int, newPacks: [String])
    {
        let manager = FileManager.default
        var existing = keys(in: directory)
        let existingPacks = Set(existing.values.compactMap { Sticker(fileName: $0)?.pack })
        var newPacks: Set<String> = []
        var present = 0
        for file in files {
            guard let sticker = Sticker(fileName: file.name) else { continue }
            if let name = existing[key(sticker)] {
                // The file name stays, so recents still point at it.
                // shortcut: an update keeps the installed emoji, rename when emoji fixes matter
                if replacing {
                    do { try file.data.write(to: directory.appending(path: name), options: .atomic) } catch { continue }
                }
                present += 1
                continue
            }
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                try file.data.write(to: directory.appending(path: file.name), options: .withoutOverwriting)
                existing[key(sticker)] = file.name
                if !existingPacks.contains(sticker.pack) { newPacks.insert(sticker.pack) }
                present += 1
            } catch {
                // Skip this sticker; the rest still install.
            }
        }
        return (present, newPacks.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    nonisolated static let lottieExtension = StickerSummary.lottieExtension
    nonisolated static let imageExtensions: Set<String> = ["gif", "webp", "png", "jpg", "jpeg", "heic", lottieExtension]

    @concurrent private static func importFiles(_ urls: [URL], into pack: String, directory: URL) async -> (
        added: Int, newPacks: [String]
    ) {
        let files = FileManager.default
        let existingPacks = Set(
            ((try? files.contentsOfDirectory(atPath: directory.path)) ?? []).compactMap { Sticker(fileName: $0)?.pack })
        var newPacks: Set<String> = []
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
                let parsed = Sticker(fileName: name)
                let target = parsed?.fileName ?? [pack, "", name].joined(separator: Sticker.separator)
                let destination = directory.appending(path: target)
                guard !files.fileExists(atPath: destination.path) else { continue }
                do {
                    try files.createDirectory(at: directory, withIntermediateDirectories: true)
                    try files.copyItem(at: file, to: destination)
                    added += 1
                    let targetPack = parsed?.pack ?? pack
                    if !existingPacks.contains(targetPack) { newPacks.insert(targetPack) }
                } catch {
                    // Skip this file; the rest still import.
                }
            }
        }
        return (added, newPacks.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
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

    @concurrent private static func copy(_ file: String, into directory: URL, pack: String) async throws -> (
        added: Bool, isNewPack: Bool
    ) {
        let displayName = URL(fileURLWithPath: file).lastPathComponent
        let files = FileManager.default
        let existing = (try? files.contentsOfDirectory(atPath: directory.path)) ?? []
        let existingStickers = existing.compactMap(Sticker.init(fileName:))
        if existingStickers.contains(where: { $0.pack == pack && $0.displayName == displayName }) {
            return (false, false)
        }
        let isNewPack = !existingStickers.contains { $0.pack == pack }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = [pack, "", displayName].joined(separator: Sticker.separator)
        try files.copyItem(atPath: file, toPath: directory.appending(path: name).path)
        return (true, isNewPack)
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
