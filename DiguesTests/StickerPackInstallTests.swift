import Compression
import Foundation
import Testing
import UIKit

@testable import Digues

@MainActor
struct StickerPackInstallTests {
    struct File {
        let name: String
        let data: Data
        var deflate = false
        /// The size the directory gives, when it lies.
        var size: Int?
        var flags = 0
    }

    // MARK: zip directory

    @Test(arguments: ["garbage", "truncated", "zip64", "encrypted", "duplicate", "unknown method", "too many"])
    func refusesArchives(_ kind: String) {
        let ok = File(name: "a.png", data: Data([1]))
        let data: Data =
            switch kind {
            case "garbage": Data("not a zip at all, just text".utf8)
            case "truncated": Self.zip([ok]).dropLast(4)
            case "zip64": Self.zip([File(name: "a.png", data: Data([1]), size: 0xFFFF_FFFF)])
            case "encrypted": Self.zip([File(name: "a.png", data: Data([1]), flags: 1)])
            case "duplicate": Self.zip([ok, ok])
            case "unknown method": Self.zip([ok], method: 12)
            default:
                Self.zip((0...StickerPackArchive.maxEntries).map { File(name: "\($0).png", data: Data([1])) })
            }
        #expect(StickerPackArchive(data) == nil)
    }

    @Test func readsStoredAndDeflatedEntriesUpToTheirLimit() throws {
        let text = Data(String(repeating: "sticker ", count: 500).utf8)
        let archive = try #require(
            StickerPackArchive(
                Self.zip([
                    File(name: "stored.txt", data: text), File(name: "deflated.txt", data: text, deflate: true),
                    // A small size in the directory over a stream that unpacks to much more: the bomb.
                    File(name: "bomb.txt", data: Data(count: 1 << 20), deflate: true, size: 100),
                ])))
        #expect(archive.read("stored.txt", limit: text.count) == text)
        // Only the exact name: the manifest check and the read must agree on which entry a path means.
        #expect(archive.read("deflated.txt", limit: text.count) == text)
        #expect(archive.read("/deflated.txt", limit: text.count) == nil)
        #expect(archive.read("deflated.txt", limit: text.count - 1) == nil)
        #expect(archive.read("bomb.txt", limit: 1 << 30) == nil)
        #expect(archive.read("missing.txt", limit: 100) == nil)
    }

    // MARK: manifest

    @Test(arguments: [
        ("version", #"{"v":2,"title":"T","files":[{"f":"a.png","n":"a.png"}]}"#),
        ("no files", #"{"v":1,"title":"T","files":[]}"#),
        ("only refused names", #"{"v":1,"title":"T","files":[{"f":"a.png","n":"../a.png"}]}"#),
        ("blank title", #"{"v":1,"title":" ‮ ","files":[{"f":"a.png","n":"a.png"}]}"#),
        ("missing entry", #"{"v":1,"title":"T","files":[{"f":"b.png","n":"b.png"}]}"#),
        ("leading slash", #"{"v":1,"title":"T","files":[{"f":"/a.png","n":"a.png"}]}"#),
        ("oversized entry", #"{"v":1,"title":"T","files":[{"f":"big.png","n":"big.png"}]}"#),
        ("over the total", "total"),
        ("too many files", "count"),
        ("oversized manifest", "manifest"),
    ])
    func refusesPacks(_ reason: String, _ manifest: String) {
        var files = [File(name: "a.png", data: Data([1])), File(name: "big.png", data: Data([1]), size: 600 << 10)]
        var json = manifest
        switch manifest {
        case "total":
            let entries = (0..<60).map { #"{"f":"p\#($0).png","n":"p\#($0).png"}"# }
            files += (0..<60).map { File(name: "p\($0).png", data: Data([1]), size: 500 << 10) }
            json = #"{"v":1,"title":"T","files":[\#(entries.joined(separator: ","))]}"#
        case "count":
            let entries = (0...StickerPackInstall.maxFiles).map { #"{"f":"a.png","n":"a\#($0).png"}"# }
            json = #"{"v":1,"title":"T","files":[\#(entries.joined(separator: ","))]}"#
        case "manifest":
            json =
                #"{"v":1,"title":"T","files":[{"f":"a.png","n":"a.png"}],"x":""#
                + String(repeating: "x", count: StickerPackInstall.maxManifestBytes) + #""}"#
        default: break
        }
        let archive = StickerPackArchive(Self.zip(files + [File(name: "stickers.json", data: Data(json.utf8), deflate: true)]))
        #expect(archive != nil)
        #expect(archive.flatMap(StickerPackInstall.pack(in:)) == nil, "\(reason)")
    }

    @Test func keepsOnlyEntriesWithSafeNamesAndOneEmoji() throws {
        let manifest = #"""
            {"v":1,"title":"Muffin_the/Corgi‮","files":[
              {"f":"s/1.png","e":"🐶🐱","n":"1.png"},
              {"f":"s/2.png","e":" ‮😺/_","n":"2.png"},
              {"f":"s/1.png","n":"1.png"},
              {"f":"s/1.png","n":"../evil.png"},
              {"f":"s/1.png","n":".hidden.png"},
              {"f":"s/1.png","n":"a__b.png"},
              {"f":"s/1.png","n":"a.svg"},
              {"f":"s/1.png","n":"\#(String(repeating: "a", count: 70)).png"}]}
            """#
        let archive = try #require(
            StickerPackArchive(
                Self.zip([
                    File(name: "stickers.json", data: Data(manifest.utf8)), File(name: "s/1.png", data: Data([1])),
                    File(name: "s/2.png", data: Data([1])),
                ])))
        let pack = try #require(StickerPackInstall.pack(in: archive))
        #expect(pack.name == "Muffin-the-Corgi")
        #expect(pack.stickers.map(\.fileName) == ["Muffin-the-Corgi__🐶__1.png", "Muffin-the-Corgi__😺__2.png"])
        #expect(
            StickerPackInstall.packName(String(repeating: "a", count: 100)) == String(repeating: "a", count: 64))
        #expect(StickerPackInstall.packName(String(repeating: "🐶", count: 64))?.utf8.count == 128)
    }

    // MARK: install

    @Test func installsTheEntriesWhoseContentPassesTheChecks() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root)
        let pack = try #require(try await StickerPackInstall.pack(file: file.path))
        #expect(pack.stickers.count == 4)
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())

        #expect(await StickerPackInstall.install(pack, file: file.path, into: library).present == 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Stickers").path).sorted()
        #expect(names == ["Pack__🐶__1.tgs", "Pack__😺__2.png"])
        // Adding it again keeps the files and still counts them.
        #expect(await StickerPackInstall.install(pack, file: file.path, into: library).present == 2)
    }

    @Test func sendsOneCheckedStickerBeforeThePackIsAdded() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root)
        let pack = try #require(try await StickerPackInstall.pack(file: file.path))
        let sent = try #require(await StickerPackInstall.sticker(pack.stickers[0], file: file.path))
        defer { try? FileManager.default.removeItem(at: sent.deletingLastPathComponent()) }
        // The library name travels with it, so the receiver can add it to a pack of that name.
        #expect(sent.lastPathComponent == "Pack__🐶__1.tgs")
        #expect(try Data(contentsOf: sent) == LottieStickerTests.packed)
        #expect(await StickerPackInstall.sticker(pack.stickers[2], file: file.path) == nil)
    }

    @Test func nothingWrittenCountsAsNothingAdded() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root)
        let pack = try #require(try await StickerPackInstall.pack(file: file.path))
        // A plain file where the folder should be: every write fails.
        let blocked = root.appending(path: "Stickers")
        try Data([1]).write(to: blocked)
        let library = StickerLibrary(directory: blocked, defaults: try Self.defaults())
        #expect(await StickerPackInstall.install(pack, file: file.path, into: library).present == 0)
    }

    @Test func anUnreadableFileIsRetriedAndABadPackIsNot() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let install = StickerPackInstall()
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())
        let file = root.appending(path: "x.stickers.xdc")
        await install.load(accountId: 1, chatId: 1, messageId: 7, file: file.path, library: library)
        #expect(install.state(accountId: 1, messageId: 7) == nil)

        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a zip".utf8).write(to: file)
        await install.load(accountId: 1, chatId: 1, messageId: 7, file: file.path, library: library)
        #expect(install.state(accountId: 1, messageId: 7) == .failed)
        // The same message id in another profile is another pack.
        #expect(install.state(accountId: 2, messageId: 7) == nil)
    }

    @Test(arguments: [
        ("s/1.tgs", true), ("s/2.png", false), ("s/bad.tgs", false), ("s/missing.tgs", false), ("../s/1.tgs", false),
    ])
    func onlyACheckedAnimatedStickerBecomesTheCover(cover: String, animates: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root, cover: cover)
        let install = StickerPackInstall()
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())
        // The cover goes to Lottie's shared cache, so each case takes its own message id.
        let messageId = Int.random(in: 1_000_000...Int(Int32.max))
        await install.load(accountId: 1, chatId: 1, messageId: messageId, file: file.path, library: library)
        #expect(install.state(accountId: 1, messageId: messageId)?.pack?.stickers.count == 4)
        #expect((LottieSticker.cached(StickerPackInstall.coverKey(accountId: 1, messageId: messageId)) != nil) == animates)
        #expect(LottieSticker.cached(StickerPackInstall.coverKey(accountId: 2, messageId: messageId)) == nil)
    }

    @Test func previewsTheCheckedStickersAndSharesTheAddState() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root)
        let install = StickerPackInstall()
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())
        await install.load(accountId: 1, chatId: 1, messageId: 9, file: file.path, library: library)
        let pack = try #require(install.state(accountId: 1, messageId: 9)?.pack)

        await install.loadPreviews(accountId: 1, messageId: 9, pack: pack, file: file.path)
        let previews = try #require(install.previews(accountId: 1, messageId: 9))
        // The fake PNG is left out; animations stay packed until their cell parses them, so the bad .tgs gets a cell.
        #expect(previews.map(\.id) == ["Pack__🐶__1.tgs", "Pack__😺__2.png", "Pack____bad.tgs"])
        #expect(previews.map(\.emoji) == ["🐶", "😺", ""])
        if case .lottie = previews[0].content {} else { Issue.record("1.tgs should preview as an animation") }
        if case .image = previews[1].content {} else { Issue.record("2.png should preview as an image") }
        #expect(install.previews(accountId: 2, messageId: 9) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Pack.stickers.xdc"])

        // The sheet's button and the bubble's read the same state.
        _ = await install.install(accountId: 1, chatId: 1, messageId: 9, file: file.path, into: library)?.value
        #expect(install.state(accountId: 1, messageId: 9) == .added(pack))
    }

    @Test func aPackAlreadyInTheLibraryShowsAsAdded() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root)
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())
        let first = StickerPackInstall()
        await first.load(accountId: 1, chatId: 1, messageId: 9, file: file.path, library: library)
        _ = await first.install(accountId: 1, chatId: 1, messageId: 9, file: file.path, into: library)?.value

        // Another message with the same pack, or the same one after a relaunch.
        let later = StickerPackInstall()
        await later.load(accountId: 1, chatId: 1, messageId: 10, file: file.path, library: library)
        #expect(later.state(accountId: 1, messageId: 10) == first.state(accountId: 1, messageId: 9))
        #expect(later.state(accountId: 1, messageId: 10)?.canAdd == false)
    }

    @Test func aFailedAddCanBeTriedAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root)
        let install = StickerPackInstall()
        // A plain file where the folder should be: every write fails.
        let blocked = root.appending(path: "Stickers")
        try Data([1]).write(to: blocked)
        let library = StickerLibrary(directory: blocked, defaults: try Self.defaults())
        await install.load(accountId: 1, chatId: 1, messageId: 9, file: file.path, library: library)
        let pack = try #require(install.state(accountId: 1, messageId: 9)?.pack)

        _ = await install.install(accountId: 1, chatId: 1, messageId: 9, file: file.path, into: library)?.value
        #expect(install.state(accountId: 1, messageId: 9) == .addFailed(pack))

        try FileManager.default.removeItem(at: blocked)
        _ = await install.install(accountId: 1, chatId: 1, messageId: 9, file: file.path, into: library)?.value
        #expect(install.state(accountId: 1, messageId: 9) == .added(pack))
    }

    @Test func aPackThatCantBeReadSaysSoInsteadOfAnEmptySheet() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root)
        let install = StickerPackInstall()
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: try Self.defaults())
        await install.load(accountId: 1, chatId: 1, messageId: 9, file: file.path, library: library)
        let pack = try #require(install.state(accountId: 1, messageId: 9)?.pack)
        try FileManager.default.removeItem(at: file)

        await install.loadPreviews(accountId: 1, messageId: 9, pack: pack, file: file.path)
        #expect(install.previews(accountId: 1, messageId: 9) == nil)
        #expect(install.isUnreadable(accountId: 1, messageId: 9))
        #expect(!install.isUnreadable(accountId: 2, messageId: 9))
        install.clearPreviews(accountId: 2, messageId: 9)
        #expect(install.isUnreadable(accountId: 1, messageId: 9))
        install.clearPreviews(accountId: 1, messageId: 9)
        #expect(!install.isUnreadable(accountId: 1, messageId: 9))
    }

    // MARK: revisions

    @Test(arguments: [(nil, 1), (3, 3)] as [(Int?, Int)])
    func aPackWithoutRevIsTheFirstRevision(rev: Int?, expected: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try Self.packFile(in: root, rev: rev)
        #expect(try await StickerPackInstall.pack(file: file.path)?.revision == expected)
    }

    @Test(arguments: [
        // installed rev, profile, chat, bubble rev, offers the update
        (1, 1, 5, 2, true), (1, 1, 6, 2, false), (1, 2, 5, 2, false), (1, 1, 5, 1, false), (3, 1, 5, 2, false),
    ])
    func onlyTheSourceChatOffersANewerRevision(installed: Int, accountId: Int, chatId: Int, rev: Int, offers: Bool)
        async throws
    {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        let (defaults, suite) = try Self.freshDefaults()
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: defaults)
        let first = try Self.packFile(in: root.appending(path: "first"), rev: installed)
        let install = StickerPackInstall()
        await install.load(accountId: 1, chatId: 5, messageId: 9, file: first.path, library: library)
        _ = await install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library)?.value

        let later = try Self.packFile(in: root.appending(path: "later"), rev: rev)
        await install.load(accountId: accountId, chatId: chatId, messageId: 10, file: later.path, library: library)
        let pack = try #require(install.state(accountId: accountId, messageId: 10)?.pack)
        #expect(install.state(accountId: accountId, messageId: 10) == (offers ? .update(pack) : .added(pack)))
    }

    @Test func addingAPartTurnsANewerBubbleLoadedEarlierIntoAnUpdate() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        let (defaults, suite) = try Self.freshDefaults()
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: defaults)
        let first = try Self.packFile(in: root.appending(path: "first"))
        let later = try Self.packFile(in: root.appending(path: "later"), rev: 2)
        let install = StickerPackInstall()
        // Both bubbles are on screen before anything is added.
        await install.load(accountId: 1, chatId: 5, messageId: 9, file: first.path, library: library)
        await install.load(accountId: 1, chatId: 5, messageId: 10, file: later.path, library: library)
        _ = await install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library)?.value

        let pack = try #require(install.state(accountId: 1, messageId: 10)?.pack)
        #expect(install.state(accountId: 1, messageId: 10) == .update(pack))
    }

    @Test func aRetriedOlderAddDoesNotLowerTheRecordedRevision() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        let (defaults, suite) = try Self.freshDefaults()
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: defaults)
        let first = try Self.packFile(in: root.appending(path: "first"))
        let later = try Self.packFile(in: root.appending(path: "later"), rev: 2)
        let install = StickerPackInstall()
        await install.load(accountId: 1, chatId: 5, messageId: 9, file: first.path, library: library)
        await install.load(accountId: 1, chatId: 5, messageId: 10, file: later.path, library: library)
        // Both tapped at once: the second waits for the first.
        let adding = install.install(accountId: 1, chatId: 5, messageId: 10, file: later.path, into: library)
        #expect(install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library) == nil)
        _ = await adding?.value
        _ = await install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library)?.value

        let pack = try #require(install.state(accountId: 1, messageId: 10)?.pack)
        #expect(library.source(ofPart: try #require(pack.partKey))?.revision == 2)
        #expect(install.state(accountId: 1, messageId: 10) == .added(pack))
    }

    @Test func anUpdateRewritesTheInstalledFilesAndAddsNewOnes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        let (defaults, suite) = try Self.freshDefaults()
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let stickers = root.appending(path: "Stickers")
        let library = StickerLibrary(directory: stickers, defaults: defaults)
        let first = try Self.packFile(in: root.appending(path: "first"))
        let install = StickerPackInstall()
        await install.load(accountId: 1, chatId: 5, messageId: 9, file: first.path, library: library)
        _ = await install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library)?.value
        // The user gave the PNG another emoji.
        try FileManager.default.moveItem(
            at: stickers.appending(path: "Pack__😺__2.png"), to: stickers.appending(path: "Pack__🎉__2.png"))

        let later = try Self.packFile(in: root.appending(path: "later"), rev: 2, side: 3, extra: true)
        for id in [10, 11] { await install.load(accountId: 1, chatId: 5, messageId: id, file: later.path, library: library) }
        let pack = try #require(install.state(accountId: 1, messageId: 10)?.pack)
        #expect(install.state(accountId: 1, messageId: 11) == .update(pack))
        _ = await install.install(accountId: 1, chatId: 5, messageId: 10, file: later.path, into: library)?.value

        #expect(install.state(accountId: 1, messageId: 10) == .added(pack))
        // The other bubble of the same part settles too.
        #expect(install.state(accountId: 1, messageId: 11) == .added(pack))
        let names = try FileManager.default.contentsOfDirectory(atPath: stickers.path).sorted()
        #expect(names == ["Pack____3.png", "Pack__🎉__2.png", "Pack__🐶__1.tgs"])
        #expect(try Data(contentsOf: stickers.appending(path: "Pack__🎉__2.png")) == Self.png(side: 3))
        #expect(library.source(ofPart: try #require(pack.partKey))?.revision == 2)
    }

    @Test func installingANewPackPutsItFirstAndUpdatingKeepsItsPlace() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        let (defaults, suite) = try Self.freshDefaults()
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let stickers = root.appending(path: "Stickers")
        try FileManager.default.createDirectory(at: stickers, withIntermediateDirectories: true)
        for name in ["Ants____a.png", "Bees____b.png"] {
            try Data([1]).write(to: stickers.appending(path: name))
        }
        let library = StickerLibrary(directory: stickers, defaults: defaults)
        await library.reload().value
        library.movePacks(fromOffsets: [1], toOffset: 0)
        #expect(library.packs.map(\.name) == ["Bees", "Ants"])

        let first = try Self.packFile(in: root.appending(path: "first"))
        let install = StickerPackInstall()
        await install.load(accountId: 1, chatId: 5, messageId: 9, file: first.path, library: library)
        _ = await install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library)?.value
        #expect(library.packs.map(\.name) == ["Pack", "Bees", "Ants"])

        // User moves the pack down; adding another part or updating must leave it where the user put it.
        library.movePacks(fromOffsets: [0], toOffset: 3)
        #expect(library.packs.map(\.name) == ["Bees", "Ants", "Pack"])
        #expect(await library.install([("Pack____part2.png", Self.png(side: 2))]) == 1)
        #expect(library.packs.map(\.name) == ["Bees", "Ants", "Pack"])
        let later = try Self.packFile(in: root.appending(path: "later"), rev: 2, side: 3, extra: true)
        await install.load(accountId: 1, chatId: 5, messageId: 10, file: later.path, library: library)
        _ = await install.install(accountId: 1, chatId: 5, messageId: 10, file: later.path, into: library)?.value
        #expect(library.packs.map(\.name) == ["Bees", "Ants", "Pack"])

        // Removing and re-installing puts it at the front again.
        await library.remove(try #require(library.packs.first { $0.name == "Pack" }))
        install.removed(packNamed: "Pack")
        _ = await install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library)?.value
        #expect(library.packs.map(\.name) == ["Pack", "Bees", "Ants"])
    }

    @Test func removingThePackForgetsItsRevision() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        let (defaults, suite) = try Self.freshDefaults()
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: defaults)
        let file = try Self.packFile(in: root)
        let install = StickerPackInstall()
        await install.load(accountId: 1, chatId: 5, messageId: 9, file: file.path, library: library)
        _ = await install.install(accountId: 1, chatId: 5, messageId: 9, file: file.path, into: library)?.value
        let pack = try #require(install.state(accountId: 1, messageId: 9)?.pack)
        let part = try #require(pack.partKey)
        #expect(library.source(ofPart: part) == .init(revision: 1, accountId: 1, chatId: 5))

        await library.remove(try #require(library.packs.first { $0.name == "Pack" }))
        install.removed(packNamed: "Pack")
        #expect(library.source(ofPart: part) == nil)
        #expect(install.state(accountId: 1, messageId: 9) == .ready(pack))
        let later = StickerPackInstall()
        await later.load(accountId: 1, chatId: 5, messageId: 9, file: file.path, library: library)
        #expect(later.state(accountId: 1, messageId: 9) == .ready(pack))
    }

    @Test func installReturnsOutcomeForAddUpdateAndFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerPackInstallTests-\(UUID().uuidString)")
        let (defaults, suite) = try Self.freshDefaults()
        defer {
            try? FileManager.default.removeItem(at: root)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let library = StickerLibrary(directory: root.appending(path: "Stickers"), defaults: defaults)
        let first = try Self.packFile(in: root.appending(path: "first"))
        let install = StickerPackInstall()
        await install.load(accountId: 1, chatId: 5, messageId: 9, file: first.path, library: library)
        let firstPack = try #require(install.state(accountId: 1, messageId: 9)?.pack)

        let added = await install.install(accountId: 1, chatId: 5, messageId: 9, file: first.path, into: library)?.value
        #expect(added == .added(firstPack))

        let later = try Self.packFile(in: root.appending(path: "later"), rev: 2, side: 3, extra: true)
        await install.load(accountId: 1, chatId: 5, messageId: 10, file: later.path, library: library)
        let updatedPack = try #require(install.state(accountId: 1, messageId: 10)?.pack)

        let updated = await install.install(accountId: 1, chatId: 5, messageId: 10, file: later.path, into: library)?.value
        #expect(updated == .updated(updatedPack))

        let blocked = root.appending(path: "blocked")
        try Data("not a directory".utf8).write(to: blocked)
        let (failingDefaults, failingSuite) = try Self.freshDefaults()
        defer { UserDefaults().removePersistentDomain(forName: failingSuite) }
        let failingLibrary = StickerLibrary(directory: blocked, defaults: failingDefaults)
        let failingInstall = StickerPackInstall()
        await failingInstall.load(accountId: 1, chatId: 5, messageId: 11, file: first.path, library: failingLibrary)
        let failed = await failingInstall.install(
            accountId: 1, chatId: 5, messageId: 11, file: first.path, into: failingLibrary
        )?.value
        #expect(failed == .failed)
    }

    @Test(arguments: [
        (
            "added with display title", true, false, String?.some("Part 1 of 2"),
            StickerPackToast.Kind?.some(.added), String?.some("Part 1 of 2")
        ),
        (
            "added falls back to pack name", true, false, String?.none,
            StickerPackToast.Kind?.some(.added), String?.some("Cats")
        ),
        ("updated", true, true, String?.none, StickerPackToast.Kind?.some(.updated), String?.some("Cats")),
        ("failed", false, false, String?.some("Part 1 of 2"), StickerPackToast.Kind?.none, String?.none),
    ])
    func toastBuildsFromOutcome(
        _ label: String, _ succeeded: Bool, _ isUpdate: Bool, _ displayTitle: String?,
        _ expectedKind: StickerPackToast.Kind?, _ expectedTitle: String?
    ) {
        let pack = StickerPackInstall.Pack(
            name: "Cats", stickers: [.init(path: "s/1.tgs", fileName: "Cats__😺__1.tgs")], cover: "s/1.tgs")
        let outcome: StickerPackInstall.Outcome =
            if !succeeded { .failed } else if isUpdate { .updated(pack) } else { .added(pack) }
        let toast = StickerPackToast.make(outcome: outcome, accountId: 1, messageId: 42, displayTitle: displayTitle)
        #expect(toast?.kind == expectedKind, "\(label)")
        #expect(toast?.title == expectedTitle, "\(label)")
        #expect(toast?.hasAnimatedCover == (expectedKind != nil ? true : nil), "\(label)")
    }

    // MARK: helpers

    private static func png(side: CGFloat) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).pngData { _ in }
    }

    private static func freshDefaults() throws -> (UserDefaults, String) {
        let name = "StickerPackInstallTests-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    /// Two good stickers, a fake PNG and a `.tgs` that isn't gzip.
    /// `extra` adds a third good sticker; `side` changes the PNG's bytes.
    private static func packFile(
        in root: URL, cover: String? = nil, rev: Int? = nil, side: CGFloat = 2, extra: Bool = false
    ) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let png = png(side: side)
        let manifest = #"""
            {"v":1,"title":"Pack","files":[
              {"f":"s/1.tgs","e":"🐶","n":"1.tgs"},
              {"f":"s/2.png","e":"😺","n":"2.png"},
              {"f":"s/fake.png","n":"fake.png"},
              {"f":"s/bad.tgs","n":"bad.tgs"}\#(extra ? #",{"f":"s/2.png","n":"3.png"}"# : "")]\#(cover.map { #","cover":"\#($0)""# } ?? "")\#(rev.map { #","rev":\#($0)"# } ?? "")}
            """#
        let file = root.appending(path: "Pack.stickers.xdc")
        try zip([
            File(name: "stickers.json", data: Data(manifest.utf8), deflate: true),
            File(name: "s/1.tgs", data: LottieStickerTests.packed), File(name: "s/2.png", data: png),
            File(name: "s/fake.png", data: Data([1, 2, 3])), File(name: "s/bad.tgs", data: Data("not gzip".utf8)),
        ]).write(to: file)
        return file
    }

    /// A zip with no CRCs, which the reader doesn't check.
    nonisolated static func zip(_ files: [File], method: Int? = nil) -> Data {
        var body = Data()
        var directory = Data()
        func le(_ value: Int, _ bytes: Int, into data: inout Data) {
            for i in 0..<bytes { data.append(UInt8(truncatingIfNeeded: value >> (8 * i))) }
        }
        for file in files {
            let stored = file.deflate ? deflate(file.data) : file.data
            let fields: [(Int, Int)] = [
                (file.flags, 2), (method ?? (file.deflate ? 8 : 0), 2), (0, 4), (0, 4), (stored.count, 4),
                (file.size ?? file.data.count, 4), (file.name.utf8.count, 2), (0, 2),
            ]
            let offset = body.count
            le(0x0403_4b50, 4, into: &body)
            le(20, 2, into: &body)
            for (value, bytes) in fields { le(value, bytes, into: &body) }
            body.append(Data(file.name.utf8))
            body.append(stored)
            le(0x0201_4b50, 4, into: &directory)
            le(20, 2, into: &directory)
            le(20, 2, into: &directory)
            for (value, bytes) in fields { le(value, bytes, into: &directory) }
            for (value, bytes) in [(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)] { le(value, bytes, into: &directory) }
            directory.append(Data(file.name.utf8))
        }
        var end = Data()
        le(0x0605_4b50, 4, into: &end)
        for (value, bytes) in [(0, 2), (0, 2), (files.count, 2), (files.count, 2), (directory.count, 4), (body.count, 4), (0, 2)]
        {
            le(value, bytes, into: &end)
        }
        return body + directory + end
    }

    private nonisolated static func deflate(_ data: Data) -> Data {
        var output = [UInt8](repeating: 0, count: data.count + 1024)
        let written = data.withUnsafeBytes { source in
            compression_encode_buffer(
                &output, output.count, source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
        }
        return Data(output[..<written])
    }

    private static func defaults() throws -> UserDefaults {
        let name = "StickerPackInstallTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
