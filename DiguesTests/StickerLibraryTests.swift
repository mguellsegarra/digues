import Foundation
import Testing

@testable import Digues

@MainActor
struct StickerLibraryTests {
    @Test(arguments: [
        ("Cats__😺__a1b2.gif", "Cats", "😺", "a1b2.gif"),
        ("Cats____a1b2.gif", "Cats", "", "a1b2.gif"),
        ("Cats__😺__name__with__separators.webp", "Cats", "😺", "name__with__separators.webp"),
    ])
    func decodesParlaFileNames(_ name: String, _ pack: String, _ emoji: String, _ display: String) throws {
        let sticker = try #require(Sticker(fileName: name))
        #expect(sticker.pack == pack)
        #expect(sticker.emoji == emoji)
        #expect(sticker.displayName == display)
    }

    @Test(arguments: ["photo.jpg", "__😺__a.gif", "Cats__😺__", ".DS_Store"])
    func ignoresOtherFiles(_ name: String) {
        #expect(Sticker(fileName: name) == nil)
    }

    @Test func packNamesCantBreakTheEncoding() {
        #expect(Sticker.sanitizedPack("  my_pack/one ") == "my-pack-one")
        #expect(Sticker.sanitizedPack("..") == nil)
        #expect(Sticker.sanitizedPack("   ") == nil)
    }

    @Test(arguments: [
        ("👍", ["a.webp", "c.webp"]),
        ("👍🏽", ["a.webp", "c.webp"]),
        (" ❤️ ", ["b.webp"]),
        ("😺", []),
        ("👍👍", []),
        ("ok", []),
        ("1", []),
    ])
    func suggestsStickersTaggedWithTheTypedEmoji(_ text: String, _ expected: [String]) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Cats__👍__a.webp", "Cats__❤️__b.webp", "Dogs__👍🏽__c.webp", "Dogs____d.webp", "Dogs__1__e.webp"] {
            try Data([1]).write(to: root.appending(path: name))
        }
        let library = StickerLibrary(directory: root, defaults: try Self.defaults())
        await library.reload().value
        #expect(library.stickers(matching: text).map(\.displayName) == expected)
    }

    @Test func addsAReceivedStickerOncePerPackAndRemovesIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let received = root.appending(path: "ce9401.webp")
        try Data([1, 2, 3]).write(to: received)
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())

        #expect(try await library.add(file: received.path, to: "Cats"))
        #expect(try await library.add(file: received.path, to: "Cats") == false)
        #expect(try await library.add(file: received.path, to: "Dogs"))
        #expect(library.packs.map(\.name) == ["Dogs", "Cats"])
        let sticker = try #require(library.packs.first { $0.name == "Cats" }?.stickers.first)
        #expect(sticker.fileName == "Cats____ce9401.webp")
        #expect(FileManager.default.fileExists(atPath: received.path))

        await library.remove(sticker)
        #expect(library.packs.map(\.name) == ["Dogs"])
    }

    @Test func findsThePackHoldingTheSameBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let kept = root.appending(path: "a.webp")
        let sameSize = root.appending(path: "b.webp")
        let other = root.appending(path: "c.webp")
        try Data([1, 2, 3]).write(to: kept)
        try Data([1, 2, 4]).write(to: sameSize)
        try Data([9]).write(to: other)
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())
        _ = try await library.add(file: other.path, to: "Dogs")
        _ = try await library.add(file: kept.path, to: "Cats")

        #expect(await library.pack(holding: kept.path)?.name == "Cats")
        #expect(await library.pack(holding: sameSize.path) == nil)
    }

    @Test func importsParlaNamesAndLooseFilesThenRenamesAndSetsEmoji() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let download = root.appending(path: "stickers")
        try FileManager.default.createDirectory(at: download, withIntermediateDirectories: true)
        for name in ["Cats__😺__a.gif", "loose.png", "notes.txt"] {
            try Data([1]).write(to: download.appending(path: name))
        }
        // A pack must not smuggle in a link to one of the app's own files.
        let secret = root.appending(path: "secret.plist")
        try Data([1]).write(to: secret)
        try FileManager.default.createSymbolicLink(at: download.appending(path: "Cats__😺__trap.png"), withDestinationURL: secret)
        let library = StickerLibrary(directory: root.appending(path: "Library"), defaults: try Self.defaults())

        #expect(await library.importFiles([download], into: "Imported") == 2)
        #expect(await library.importFiles([download], into: "Imported") == 0)
        #expect(library.packs.map(\.name) == ["Cats", "Imported"])

        let cats = try #require(library.packs.first)
        await library.rename(cats, to: "Imported")
        #expect(library.packs.map(\.name) == ["Imported"])
        let sticker = try #require(library.packs.first?.stickers.first { $0.displayName == "a.gif" })
        #expect(sticker.emoji == "😺")

        await library.setEmoji("🐱", for: sticker)
        #expect(library.packs.first?.stickers.contains { $0.fileName == "Imported__🐱__a.gif" } == true)
    }

    @Test func eachPartOfAPackKeepsItsOwnRevisionUntilThePackGoes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        let suite = "StickerLibraryTests-\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Cats__😺__a.webp", "Cats____z.webp", "Dogs____a.webp"] {
            try Data([1]).write(to: root.appending(path: name))
        }
        let library = StickerLibrary(directory: root, defaults: try #require(UserDefaults(suiteName: suite)))
        await library.reload().value
        let first = try #require(StickerLibrary.partKey(firstSticker: "Cats__😺__a.webp"))
        let second = try #require(StickerLibrary.partKey(firstSticker: "Cats____z.webp"))
        let dogs = try #require(StickerLibrary.partKey(firstSticker: "Dogs____a.webp"))
        // The emoji isn't part of the key.
        #expect(StickerLibrary.partKey(firstSticker: "Cats____a.webp") == first)
        library.setSource(.init(revision: 2, accountId: 1, chatId: 5), ofPart: first)
        library.setSource(.init(revision: 4, accountId: 1, chatId: 5), ofPart: second)
        library.setSource(.init(revision: 1, accountId: 1, chatId: 5), ofPart: dogs)
        #expect(library.source(ofPart: first)?.revision == 2)
        #expect(library.source(ofPart: second)?.revision == 4)

        await library.rename(try #require(library.packs.first { $0.name == "Dogs" }), to: "Pups")
        #expect(library.source(ofPart: dogs) == nil)
        await library.remove(try #require(library.packs.first { $0.name == "Cats" }))
        #expect(library.source(ofPart: first) == nil)
        #expect(library.source(ofPart: second) == nil)
    }

    @Test func animatedEmojiComesFromTheChosenPackAndSurvivesARenameAndARelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // 👍 plus 99 faces: one short of the minimum without the thumb, which also has a second, later sticker.
        let faces = (0x1F600..<0x1F700).compactMap(Unicode.Scalar.init).filter(\.properties.isEmojiPresentation).prefix(99)
            .map { String(Character($0)) }
        for (i, emoji) in (["👍"] + faces).enumerated() {
            try Data([1]).write(to: root.appending(path: "Anim__\(emoji)__\(String(format: "%03d", i)).tgs"))
        }
        try Data([1]).write(to: root.appending(path: "Anim__👍__999.tgs"))
        // A free-text tag neither counts towards the minimum nor turns "1" into a sticker.
        try Data([1]).write(to: root.appending(path: "Anim__1__tag.tgs"))
        try Data([1]).write(to: root.appending(path: "Cats__😀__a.webp"))
        let defaults = try Self.defaults()
        let library = StickerLibrary(directory: root, defaults: defaults)
        await library.reload().value
        #expect(library.packs.filter(StickerLibrary.isAnimatedEmojiPack).map(\.name) == ["Anim"])
        #expect(library.animatedEmojiPath(for: "👍") == nil)

        library.setAnimatedEmojiPack("Anim")
        #expect(library.animatedEmojiPath(for: " 👍🏽 ") == root.appending(path: "Anim__👍__000.tgs").path)
        #expect(library.animatedEmojiPath(for: "👍👍") == nil)
        #expect(library.animatedEmojiPath(for: "ok") == nil)
        #expect(library.animatedEmojiPath(for: "1") == nil)

        let pack = try #require(library.packs.first { $0.name == "Anim" })
        await library.rename(pack, to: "Moving")
        #expect(library.animatedEmojiPack == "Moving")
        let relaunched = StickerLibrary(directory: root, defaults: defaults)
        #expect(relaunched.animatedEmojiPath(for: "👍") == root.appending(path: "Moving__👍__000.tgs").path)

        // A scan that can't read the folder keeps the index; deleting the pack clears it.
        let aside = root.deletingLastPathComponent().appending(path: "\(root.lastPathComponent)-aside")
        try FileManager.default.moveItem(at: root, to: aside)
        await library.reload().value
        #expect(library.animatedEmoji.count == 100)
        try FileManager.default.moveItem(at: aside, to: root)
        await library.reload().value
        let moved = try #require(library.packs.first { $0.name == "Moving" })
        await library.remove(moved)
        #expect(library.animatedEmoji.isEmpty)
        #expect(library.animatedEmojiPack == nil)
        #expect(library.animatedEmojiPath(for: "👍") == nil)
    }

    /// A fresh store per test, so hosted tests never read or write the app's own pack order and recents.
    private static func defaults() throws -> UserDefaults {
        let name = "StickerLibraryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func packOrderFollowsDragsAndSendingNeverReordersIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: "Stickers")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["Ants____a.png", "Bees____b.png", "Cats__😺__c.png"] {
            try Data([1]).write(to: directory.appending(path: name))
        }
        let defaults = try Self.defaults()
        let library = StickerLibrary(directory: directory, defaults: defaults)
        await library.reload().value
        #expect(library.packs.map(\.name) == ["Ants", "Bees", "Cats"])

        library.movePacks(fromOffsets: [0], toOffset: 3)
        #expect(library.packs.map(\.name) == ["Bees", "Cats", "Ants"])

        let cat = try #require(library.packs[1].stickers.first)
        library.noteSent(cat)
        #expect(library.packs.map(\.name) == ["Bees", "Cats", "Ants"])
        #expect(library.recentStickers.isEmpty)
        library.applyStoredOrder()
        #expect(library.packs.map(\.name) == ["Bees", "Cats", "Ants"])
        #expect(library.recentStickers == [cat])

        library.noteSent(try #require(library.packs[2].stickers.first))
        library.applyStoredOrder()
        #expect(library.packs.map(\.name) == ["Bees", "Cats", "Ants"])
        #expect(library.recentStickers.map(\.pack) == ["Ants", "Cats"])

        // An unnamed pack on disk goes last; a fresh library reads the same order back.
        try Data([1]).write(to: directory.appending(path: "Aardvarks____d.png"))
        let reopened = StickerLibrary(directory: directory, defaults: defaults)
        await reopened.reload().value
        #expect(reopened.packs.map(\.name) == ["Bees", "Cats", "Ants", "Aardvarks"])
    }

    @Test func newlyAddedPacksGoFirstWhileExistingAndBundledKeepTheirPlace() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: "Stickers")
        let bundled = root.appending(path: "Bundled")
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        try Data([1]).write(to: bundled.appending(path: "Minai__👋__01-wave.webp"))
        let defaults = try Self.defaults()
        let library = StickerLibrary(directory: directory, defaults: defaults, bundledDirectory: bundled)
        await library.reload().value
        #expect(library.packs.map(\.name) == ["Minai"])

        let one = root.appending(path: "one.webp")
        let two = root.appending(path: "two.webp")
        try Data([1]).write(to: one)
        try Data([2]).write(to: two)

        #expect(try await library.add(file: one.path, to: "Cats"))
        #expect(library.packs.map(\.name) == ["Cats", "Minai"])

        // Adding a sticker to an existing pack keeps its place instead of reshuffling.
        #expect(try await library.add(file: two.path, to: "Minai"))
        #expect(library.packs.map(\.name) == ["Cats", "Minai"])

        let folder = root.appending(path: "Import")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([3]).write(to: folder.appending(path: "Zebra__🦓__z.png"))
        try Data([4]).write(to: folder.appending(path: "Cats__😺__c.png"))
        try Data([5]).write(to: folder.appending(path: "loose.png"))
        #expect(await library.importFiles([folder], into: "Imported") == 3)
        #expect(library.packs.map(\.name) == ["Imported", "Zebra", "Cats", "Minai"])
        #expect(await library.importFiles([folder], into: "Imported") == 0)
        #expect(library.packs.map(\.name) == ["Imported", "Zebra", "Cats", "Minai"])

        library.movePacks(fromOffsets: [2], toOffset: 0)
        #expect(library.packs.map(\.name) == ["Cats", "Imported", "Zebra", "Minai"])

        // Removing a pack (or its last sticker) drops it from the saved order.
        await library.remove(try #require(library.packs.first { $0.name == "Zebra" }))
        #expect(defaults.stringArray(forKey: StickerLibrary.orderKey)?.contains("Zebra") == false)
        await library.remove(try #require(library.packs.first { $0.name == "Imported" }?.stickers.first))
        #expect(defaults.stringArray(forKey: StickerLibrary.orderKey)?.contains("Imported") == false)
        #expect(library.packs.map(\.name) == ["Cats", "Minai"])

        #expect(try await library.add(file: one.path, to: "Zebra"))
        #expect(library.packs.map(\.name) == ["Zebra", "Cats", "Minai"])

        let reopened = StickerLibrary(directory: directory, defaults: defaults, bundledDirectory: bundled)
        await reopened.reload().value
        #expect(reopened.packs.map(\.name) == ["Zebra", "Cats", "Minai"])
    }

    @Test func recentStickersBelongToTheSelectedProfileWhilePacksStayShared() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["Ants____a.png", "Bees____b.png"] { try Data([1]).write(to: root.appending(path: name)) }
        let defaults = try Self.defaults()
        defaults.set(["Ants____a.png"], forKey: StickerLibrary.recentKey)  // sent before profiles had their own
        let library = StickerLibrary(directory: root, defaults: defaults)
        await library.reload().value
        let bee = try #require(library.packs.last?.stickers.first)

        library.select(accountId: 1)
        #expect(library.recentStickers.map(\.pack) == ["Ants"])
        library.select(accountId: 2)
        #expect(library.recentStickers.isEmpty)
        library.noteSent(bee)
        library.movePacks(fromOffsets: [1], toOffset: 0)
        library.applyStoredOrder()
        #expect(library.recentStickers == [bee])
        #expect(library.packs.map(\.name) == ["Bees", "Ants"])

        library.select(accountId: 1)
        #expect(library.recentStickers.map(\.pack) == ["Ants"])
        #expect(library.packs.map(\.name) == ["Bees", "Ants"])
    }

    @Test func bundledMinaiPackSeedsOnceAndRespectsRemoval() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: "Stickers")
        let defaults = try Self.defaults()
        let bundled = try #require(Bundle.main.resourceURL)

        let library = StickerLibrary(directory: directory, defaults: defaults, bundledDirectory: bundled)
        await library.reload().value
        let minai = try #require(library.packs.first { $0.name == "Minai" })
        #expect(minai.stickers.count == 15)
        #expect(minai.stickers.first?.displayName == "01-wave.webp")
        #expect(minai.stickers.first?.emoji == "👋")
        #expect(minai.stickers.last?.displayName == "15-fire.webp")
        #expect(minai.stickers.last?.emoji == "🔥")

        await library.remove(minai)
        #expect(library.packs.isEmpty)

        // Reopening with the same defaults must not bring back a removed bundled pack.
        let reopened = StickerLibrary(directory: directory, defaults: defaults, bundledDirectory: bundled)
        await reopened.reload().value
        #expect(reopened.packs.isEmpty)
    }

    @Test func bundledArtworkUpdatesKeptStickersWithoutRestoringRemovedOnes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: "Stickers")
        let defaults = try Self.defaults()
        let bundled = try #require(Bundle.main.resourceURL)

        let library = StickerLibrary(directory: directory, defaults: defaults, bundledDirectory: bundled)
        await library.reload().value
        let minai = try #require(library.packs.first { $0.name == "Minai" })
        let kept = try #require(minai.stickers.first)
        let removed = try #require(minai.stickers.last)
        try Data("old artwork".utf8).write(to: URL(filePath: library.path(kept)))
        await library.remove(removed)

        let reopened = StickerLibrary(directory: directory, defaults: defaults, bundledDirectory: bundled)
        await reopened.reload().value
        let stickers = try #require(reopened.packs.first { $0.name == "Minai" }).stickers
        #expect(stickers.count == 14)
        #expect(!stickers.contains(removed))
        let shipped = try Data(contentsOf: bundled.appending(path: kept.fileName))
        #expect(try Data(contentsOf: URL(filePath: reopened.path(kept))) == shipped)
    }

    @Test(arguments: [("😂", "happy", true), ("❤️", "love", true), ("👍", "approve", true), ("🍕", "love", false)])
    func moodsMatchEmojiByUnicodeName(_ emoji: String, _ mood: String, _ matches: Bool) throws {
        let mood = try #require(EmojiCatalog.moods.first { $0.id == mood })
        #expect(EmojiCatalog.matches(emoji, mood) == matches)
    }

    @Test func emojiCatalogHasNoDuplicates() {
        let all = EmojiCatalog.categories.flatMap(\.emoji)
        #expect(all.count > 1800)
        #expect(Set(all).count == all.count)
    }
}
