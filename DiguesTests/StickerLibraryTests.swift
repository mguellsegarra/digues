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

    @Test func addsAReceivedStickerOncePerPackAndRemovesIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let received = root.appending(path: "ce9401.webp")
        try Data([1, 2, 3]).write(to: received)
        let library = StickerLibrary(directory: root.appending(path: "Stickers"))

        #expect(try await library.add(file: received.path, to: "Cats"))
        #expect(try await library.add(file: received.path, to: "Cats") == false)
        #expect(try await library.add(file: received.path, to: "Dogs"))
        #expect(library.packs.map(\.name) == ["Cats", "Dogs"])
        let sticker = try #require(library.packs.first?.stickers.first)
        #expect(sticker.fileName == "Cats____ce9401.webp")
        #expect(FileManager.default.fileExists(atPath: received.path))

        await library.remove(sticker)
        #expect(library.packs.map(\.name) == ["Dogs"])
    }

    @Test func importsParlaNamesAndLooseFilesThenRenamesAndSetsEmoji() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "StickerLibraryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let download = root.appending(path: "stickers")
        try FileManager.default.createDirectory(at: download, withIntermediateDirectories: true)
        for name in ["Cats__😺__a.gif", "loose.png", "notes.txt"] {
            try Data([1]).write(to: download.appending(path: name))
        }
        let library = StickerLibrary(directory: root.appending(path: "Library"))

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
}
