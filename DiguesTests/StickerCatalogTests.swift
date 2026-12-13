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

    @Test func entryNormalizesSplitPartTitleAndMatchesQueryOrEmoji() {
        let split = StickerCatalog.Entry(
            id: "animated-emoji-2-4", title: "Animated Emoji 2 of 4", count: 150, bytes: 1_000, rev: 2,
            preview: ["covers/animated-emoji-2-4.tgs"], emojis: ["😀", "👍🏻", "❤️"])
        #expect(split.packTitle == "Animated Emoji")
        #expect(split.isSplitPart)
        #expect(split.matches(query: ""))
        #expect(split.matches(query: "emoji"))
        #expect(split.matches(query: "ÁNIMATED"))
        #expect(split.matches(query: "👍"))
        #expect(split.matches(query: "❤"))
        #expect(!split.matches(query: "duck"))

        let whole = StickerCatalog.Entry(
            id: "duck", title: "Duck", count: 40, bytes: 500, rev: 1,
            preview: ["covers/duck.tgs"], emojis: ["🦆"])
        #expect(whole.packTitle == "Duck")
        #expect(!whole.isSplitPart)
    }

    @Test func encodesGetUpdateAndDecodesBotStatusUpdates() throws {
        let encoded = try #require(StickerCatalogStore.getUpdateJSON(packId: "duck"))
        #expect(encoded.contains("\"get\":\"duck\""))
        #expect(StickerCatalogStore.checkUpdateJSON() == #"{"payload":{"check":true}}"#)

        let json = """
            [
              {"serial":1,"payload":{"have":{"duck":2,"hot-cherry":1}}},
              {"serial":2,"payload":{"queued":["duck"],"sent":["duck"],"replaced":false}},
              {"serial":3,"payload":{"later":["pack-c"],"reason":"paused","replaced":true}}
            ]
            """
        let updates = StickerCatalogStore.decodeUpdates(json)
        #expect(updates.count == 3)
        #expect(updates[0].payload?.have == ["duck": 2, "hot-cherry": 1])
        #expect(updates[1].payload?.sent == ["duck"])
        #expect(updates[2].payload?.later == ["pack-c"])
        #expect(updates[2].payload?.reason == "paused")
        #expect(updates[2].payload?.replaced == true)
    }

    @Test func parsesBuiltCatalogArchiveWhenPresent() async throws {
        let path = "/Volumes/development/projects/digues-stickers-bot/dist/catalog.xdc"
        guard FileManager.default.fileExists(atPath: path) else { return }
        let catalog = try #require(await StickerCatalogStore.catalog(file: path))
        #expect(!catalog.entries.isEmpty)
        for entry in catalog.entries {
            #expect(!entry.id.isEmpty)
            #expect(!entry.title.isEmpty)
            #expect(entry.count > 0)
            #expect((1...5).contains(entry.preview.count))
        }
        let first = try #require(catalog.entries.first)
        let previews = await StickerCatalogStore.loadPreviews(for: first, file: path)
        #expect(previews.count == first.preview.count)
    }
}
