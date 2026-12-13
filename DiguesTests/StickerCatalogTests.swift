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

    @Test func encodesShelfCommandsAndDecodesBotStatusUpdates() throws {
        let encoded = try #require(StickerCatalogStore.getUpdateJSON(packId: "duck"))
        #expect(encoded == #"{"payload":{"get":"duck"}}"#)
        #expect(StickerCatalogStore.updateJSON(for: .top) == #"{"payload":{"go":"top"}}"#)
        #expect(StickerCatalogStore.updateJSON(for: .lucky) == #"{"payload":{"go":"lucky"}}"#)
        #expect(StickerCatalogStore.updateJSON(for: .more) == #"{"payload":{"go":"more"}}"#)
        #expect(StickerCatalogStore.updateJSON(for: .search("  cat ")) == #"{"payload":{"q":"cat"}}"#)
        #expect(StickerCatalogStore.updateJSON(for: .search("   ")) == nil)
        let long = try #require(StickerCatalogStore.updateJSON(for: .search(String(repeating: "🦆", count: 100))))
        #expect(long.utf8.count < 200)

        let json = """
            [
              {"serial":1,"payload":{"queued":["duck"],"sent":["duck"]}},
              {"serial":2,"payload":{"later":["pack-c"],"reason":"paused"}},
              {"serial":3,"payload":{"go":"top"}},
              {"serial":4,"payload":{"notice":"No more packs."}}
            ]
            """
        let updates = StickerCatalogStore.decodeUpdates(json)
        #expect(updates.count == 4)
        #expect(updates[3].payload?.notice == "No more packs.")
        #expect(updates[0].payload?.sent == ["duck"])
        #expect(updates[1].payload?.later == ["pack-c"])
        #expect(updates[1].payload?.reason == "paused")
    }

    @Test func readsShelfJSON() throws {
        let catalog = try #require(
            Self.catalog(
                shelf: #"{"v":1,"kind":"search","title":"Search cat","query":"cat","from":11,"to":20,"total":37,"hasMore":true}"#
            ))
        #expect(catalog.entries.map(\.id) == ["duck"])
        let shelf = try #require(catalog.shelf)
        #expect(shelf.kind == .search)
        #expect(shelf.query == "cat")
        #expect(catalog.searchText == "cat")
        #expect(shelf.from == 11 && shelf.to == 20 && shelf.total == 37)
        #expect(shelf.hasMore)

        let lucky = try #require(
            Self.catalog(shelf: #"{"v":1,"kind":"lucky","title":"Lucky Stickers","from":1,"to":10,"hasMore":false}"#)?.shelf)
        #expect(lucky.kind == .lucky && lucky.total == nil && lucky.to == 10 && !lucky.hasMore)
    }

    @Test(arguments: [
        #"{"kind":"top","query":"cat","from":1,"to":10,"total":20,"hasMore":true}"#,
        #"{"kind":"lucky","from":1,"to":10,"hasMore":false}"#,
    ])
    func searchFieldIsEmptyOutsideASearch(_ shelf: String) throws {
        #expect(try #require(Self.catalog(shelf: shelf)).searchText == "")
        #expect(try #require(Self.catalog(shelf: nil)).searchText == "")
    }

    @Test func keepsTheRangeAndMoreOfAnUnknownKindWithoutATitle() throws {
        let shelf = try #require(
            Self.catalog(shelf: #"{"kind":"new","title":"New","from":1,"to":10,"total":30,"hasMore":true}"#)?.shelf)
        #expect(shelf.kind == nil)
        #expect(shelf.total == 30 && shelf.hasMore)
    }

    @Test(arguments: [nil, "not json"])
    func keepsPacksWithoutAValidShelf(_ shelf: String?) throws {
        let catalog = try #require(Self.catalog(shelf: shelf))
        #expect(catalog.entries.count == 1)
        #expect(catalog.shelf == nil)
    }

    @Test func dropsAnInconsistentShelfRange() throws {
        let shelf = try #require(
            Self.catalog(shelf: #"{"kind":"top","title":"Top Stickers","from":11,"to":5,"total":3,"hasMore":true}"#)?.shelf)
        #expect(shelf.from == nil && shelf.to == nil && shelf.total == nil)
        #expect(shelf.hasMore)
    }

    @Test func anyNewerShelfEndsTheWaitAfterQuickTaps() {
        var requests = StickerShelfRequests(newestSeen: 10)
        let top = requests.send()
        let secondTap = requests.send()
        #expect(top != nil)
        #expect(secondTap == nil)  // a second tap while pending is not sent
        #expect(requests.isPending)

        // A shelf sent before the command (still being parsed) neither ends the wait nor shows.
        let older = requests.shelfArrived(messageId: 9)
        #expect(!older)
        #expect(requests.isPending)

        let answer = requests.shelfArrived(messageId: 12)
        #expect(answer)
        #expect(!requests.isPending)
        let lateTimeout = requests.giveUp(top ?? 0)
        #expect(!lateTimeout)

        // With nothing pending, a newer shelf (e.g. /top typed in the chat) still replaces the one on screen.
        let unasked = requests.shelfArrived(messageId: 13)
        #expect(unasked)
    }

    @Test func aShelfSeenBeforeTheCommandDoesNotAnswerIt() {
        var requests = StickerShelfRequests(newestSeen: 10)
        requests.saw(messageId: 15)
        _ = requests.send()
        let seen = requests.shelfArrived(messageId: 15)
        let fresh = requests.shelfArrived(messageId: 16)
        #expect(!seen)
        #expect(fresh)
    }

    @Test func aNoticeEndsTheWaitOnlyWhilePending() {
        var requests = StickerShelfRequests()
        let replayed = requests.noticeArrived()  // notices replayed on open are not shown
        _ = requests.send()
        let answer = requests.noticeArrived()
        let pendingAfter = requests.isPending
        let again = requests.noticeArrived()
        #expect(!replayed)
        #expect(answer)
        #expect(!pendingAfter)
        #expect(!again)
    }

    @Test func timeoutGivesUpOnlyTheNewestCommand() {
        var requests = StickerShelfRequests()
        let first = requests.send() ?? 0
        let firstTimeout = requests.giveUp(first)
        let second = requests.send() ?? 0
        let staleTimeout = requests.giveUp(first)
        let stillPending = requests.isPending
        let secondTimeout = requests.giveUp(second)
        #expect(firstTimeout)
        #expect(!staleTimeout)
        #expect(stillPending)
        #expect(secondTimeout)
        #expect(!requests.isPending)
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

    private static func catalog(shelf: String?) -> StickerCatalog? {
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
