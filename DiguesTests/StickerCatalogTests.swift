import Foundation
import Testing

@testable import Digues

struct StickerCatalogTests {
    @Test func detectsCatalogCandidates() {
        #expect(StickerCatalogStore.isCandidate(fileName: "catalog.xdc"))
        #expect(StickerCatalogStore.isCandidate(fileName: "Catalog.XDC"))
        #expect(StickerCatalogStore.isCandidate(fileName: "stickers.catalog.xdc"))
        #expect(StickerCatalogStore.isCandidate(fileName: "app.xdc", infoName: "Sticker Catalog"))
        #expect(!StickerCatalogStore.isCandidate(fileName: "Duck.stickers.xdc"))
        #expect(!StickerCatalogStore.isCandidate(fileName: "poll.xdc", infoName: "Poll"))
    }

    @Test func entryNormalizesSplitPartTitle() {
        let split = StickerCatalog.Entry(
            id: "animated-emoji-2-4", title: "Animated Emoji 2 of 4", count: 150, rev: 2,
            preview: ["covers/animated-emoji-2-4.tgs"])
        #expect(split.packTitle == "Animated Emoji")
        let whole = StickerCatalog.Entry(
            id: "duck", title: "Duck", count: 40, rev: 1, preview: ["covers/duck.tgs"])
        #expect(whole.packTitle == "Duck")
    }

    @Test func encodesGetCommandAndDecodesBotStatusUpdates() throws {
        let encoded = try #require(StickerCatalogStore.getUpdateJSON(packId: "duck"))
        #expect(encoded == #"{"payload":{"get":"duck"}}"#)

        let json = """
            [
              {"serial":1,"payload":{"queued":["duck"],"sent":["duck"]}},
              {"serial":2,"payload":{"later":["pack-c"],"reason":"paused"}},
              {"serial":3,"payload":{"failed":["missing"]}}
            ]
            """
        let updates = StickerCatalogStore.decodeUpdates(json)
        #expect(updates.count == 3)
        #expect(updates[0].payload?.sent == ["duck"])
        #expect(updates[1].payload?.later == ["pack-c"])
        #expect(updates[1].payload?.reason == "paused")
        #expect(updates[2].payload?.failed == ["missing"])
    }

    @Test func parsesV2IndexWithTopStripsCompactCoversSuggestionsAndInitialView() throws {
        let indexJSON = """
            {
              "v": 2,
              "top": 1,
              "suggest": ["Cat", "Bunny", "Cat", "😂", "❤️", "Dog", "Fox", "Duck", "Bear", "Extra"],
              "packs": [
                {
                  "id": "quacking-along",
                  "title": "Quacking Along",
                  "count": 40,
                  "rev": 3,
                  "cover": "previews/quacking-along/004.tgs",
                  "preview": [
                    "previews/quacking-along/004.tgs",
                    "previews/quacking-along/000.tgs",
                    "previews/quacking-along/001.tgs"
                  ],
                  "emojis": ["🦆", "😂"]
                },
                {
                  "id": "arctic-fox",
                  "title": "Arctic Fox Moods",
                  "count": 32,
                  "rev": 1,
                  "cover": "previews/arctic-fox/000.tgs",
                  "emojis": ["🦊", "❤️"]
                },
                {
                  "id": "missing-cover",
                  "title": "Broken",
                  "count": 10,
                  "cover": "previews/missing/000.tgs"
                }
              ]
            }
            """
        let shelfJSON = #"{"v":1,"kind":"top","view":"search","query":"fox","from":1,"to":1,"total":2,"hasMore":false}"#
        let files = [
            StickerPackInstallTests.File(name: "index.json", data: Data(indexJSON.utf8)),
            StickerPackInstallTests.File(name: "shelf.json", data: Data(shelfJSON.utf8)),
            StickerPackInstallTests.File(name: "previews/quacking-along/004.tgs", data: Data([1, 2, 3])),
            StickerPackInstallTests.File(name: "previews/quacking-along/000.tgs", data: Data([1, 2, 3])),
            StickerPackInstallTests.File(name: "previews/quacking-along/001.tgs", data: Data([1, 2, 3])),
            StickerPackInstallTests.File(name: "previews/arctic-fox/000.tgs", data: Data([1, 2, 3])),
        ]
        let archive = try #require(StickerPackArchive(StickerPackInstallTests.zip(files)))
        let catalog = try #require(StickerCatalogStore.parse(in: archive))

        #expect(catalog.entries.map(\.id) == ["quacking-along", "arctic-fox"])
        #expect(catalog.topCount == 1)
        #expect(catalog.topEntries.map(\.id) == ["quacking-along"])
        #expect(catalog.topEntries[0].preview.count == 3)
        #expect(catalog.restEntries.map(\.id) == ["arctic-fox"])
        #expect(catalog.restEntries[0].cover == "previews/arctic-fox/000.tgs")
        #expect(catalog.restEntries[0].preview == ["previews/arctic-fox/000.tgs"])
        #expect(catalog.suggest == ["Cat", "Bunny", "😂", "❤️", "Dog", "Fox", "Duck", "Bear"])
        #expect(catalog.initialView == .search("fox"))
        #expect(catalog.searchText == "fox")
        #expect(catalog.isFullIndex)
    }

    @Test func fallsBackToV1PacksAndShelfJSON() throws {
        let search = try #require(
            Self.v1Catalog(
                shelf: #"{"v":1,"kind":"search","title":"Search cat","query":"cat","from":11,"to":20,"total":37,"hasMore":true}"#
            ))
        #expect(search.entries.map(\.id) == ["duck"])
        #expect(search.topCount == 1)
        #expect(search.restEntries.isEmpty)
        #expect(search.initialView == .search("cat"))
        #expect(search.searchText == "cat")
        #expect(!search.isFullIndex)

        let lucky = try #require(
            Self.v1Catalog(shelf: #"{"v":1,"kind":"lucky","title":"Lucky Stickers","from":1,"to":10,"hasMore":false}"#))
        #expect(lucky.initialView == .lucky)
        #expect(lucky.searchText == "")
    }

    @Test(arguments: [nil, "not json", #"{"kind":"top","query":"cat"}"#, #"{"view":"search","query":"   "}"#])
    func defaultsInitialViewToTop(_ shelf: String?) throws {
        let catalog = try #require(Self.v1Catalog(shelf: shelf))
        #expect(catalog.initialView == .top)
        #expect(catalog.searchText == "")
    }

    @Test func localSearchFoldsDiacriticsMatchesMultiwordIdAndEmoji() {
        let entries = [
            StickerCatalog.Entry(
                id: "cafe-cat", title: "Café Bell Cat", count: 28, rev: 1,
                cover: "c/1.tgs", preview: ["c/1.tgs"], emojis: ["🐱", "❤️"]),
            StickerCatalog.Entry(
                id: "quacking-along", title: "Quacking Along", count: 40, rev: 2,
                cover: "c/2.tgs", preview: ["c/2.tgs"], emojis: ["🦆", "😂"]),
            StickerCatalog.Entry(
                id: "blue-cat-cool", title: "Blue Cat Cool", count: 18, rev: 1,
                cover: "c/3.tgs", preview: ["c/3.tgs"], emojis: ["😎", "❤"]),
        ]
        let catalog = StickerCatalog(entries: entries, topCount: 1)

        // NFKD + combining marks + case + whitespace collapse, preserving Top order.
        #expect(catalog.search("  CAFÉ   bell ").map(\.id) == ["cafe-cat"])
        #expect(catalog.search("Cat").map(\.id) == ["cafe-cat", "blue-cat-cool"])

        // Multiword matches when every word is in the title, even out of order.
        #expect(catalog.search("cool blue").map(\.id) == ["blue-cat-cool"])
        #expect(catalog.search("cat duck").isEmpty)

        // ID match.
        #expect(catalog.search("quacking-along").map(\.id) == ["quacking-along"])

        // Emoji match ignores U+FE0F variation selector on both query and index.
        #expect(catalog.search("❤️").map(\.id) == ["cafe-cat", "blue-cat-cool"])
        #expect(catalog.search("❤").map(\.id) == ["cafe-cat", "blue-cat-cool"])
        #expect(catalog.search("😂").map(\.id) == ["quacking-along"])

        // Empty or whitespace returns all entries in Top order.
        #expect(catalog.search("   ").map(\.id) == ["cafe-cat", "quacking-along", "blue-cat-cool"])
    }

    @Test func luckyShufflePreservesExactSetOfEntries() {
        let entries = (1...12).map { i in
            StickerCatalog.Entry(id: "pack-\(i)", title: "Pack \(i)", count: 20, rev: 1, preview: ["c/\(i).tgs"])
        }
        var rng = SeededGenerator(seed: 42)
        let shuffled = StickerCatalog.shuffled(entries, using: &rng)
        #expect(shuffled.count == entries.count)
        #expect(Set(shuffled.map(\.id)) == Set(entries.map(\.id)))
        #expect(shuffled != entries)

        let single = [entries[0]]
        #expect(StickerCatalog.shuffled(single, using: &rng) == single)
    }

    @Test func packCommandCleanupDeletesOnlyDiguesSentMessageOnceInItsProfile() {
        var cleanup = StickerPackCommandCleanup()
        // Never deletes anything when Digues did not send a `/pack` message.
        #expect(cleanup.takeMessageToDelete() == nil)

        cleanup.recordSent(accountId: 1, messageId: 0)
        cleanup.recordSent(accountId: 1, messageId: -5)
        #expect(cleanup.takeMessageToDelete() == nil)

        cleanup.recordSent(accountId: 3, messageId: 42)
        #expect(cleanup.takeMessageToDelete() == .init(accountId: 3, messageId: 42))
        // Idempotent: a second cleanup does nothing.
        #expect(cleanup.takeMessageToDelete() == nil)
    }

    @Test func emojiSearchMatchesZWJSequencesByTheirBaseLikeTheBot() {
        let shrug = StickerCatalog.Entry(
            id: "a", title: "Alpha", count: 1, rev: 0, preview: ["p/a.tgs"], emojis: ["🤷\u{200D}♂️"])
        let heart = StickerCatalog.Entry(id: "b", title: "Beta", count: 1, rev: 0, preview: ["p/b.tgs"], emojis: ["❤️"])
        let catalog = StickerCatalog(entries: [shrug, heart])
        #expect(catalog.search("🤷").map(\.id) == ["a"])
        #expect(catalog.search("❤").map(\.id) == ["b"])
    }

    @Test func requestedEntryMatchesEveryPartOfItsSplitPack() {
        let entry = StickerCatalog.Entry(
            id: "animated-emoji", title: "Animated Emoji", count: 300, rev: 2, preview: ["p/a.tgs"])
        for part in ["animated-emoji-1-2", "animated-emoji-2-2"] {
            let pack = StickerPackInstall.Pack(
                name: "Animated Emoji", stickers: [.init(path: "s/001.tgs", fileName: "Animated Emoji__😀__001.tgs")],
                id: part)
            #expect(entry.matches(pack))
        }
        let other = StickerPackInstall.Pack(
            name: "Duck", stickers: [.init(path: "s/001.tgs", fileName: "Duck__🦆__001.tgs")], id: "duck")
        #expect(!entry.matches(other))
    }

    private static func v1Catalog(shelf: String?) -> StickerCatalog? {
        let packs = #"[{"id":"duck","title":"Duck","count":40,"bytes":500,"rev":1,"preview":["p/duck.png"],"emojis":["🦆"]}]"#
        var files = [
            StickerPackInstallTests.File(name: "packs.json", data: Data(packs.utf8)),
            StickerPackInstallTests.File(name: "p/duck.png", data: Data([1, 2, 3])),
        ]
        if let shelf { files.append(StickerPackInstallTests.File(name: "shelf.json", data: Data(shelf.utf8))) }
        guard let archive = StickerPackArchive(StickerPackInstallTests.zip(files)) else { return nil }
        return StickerCatalogStore.parse(in: archive)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
