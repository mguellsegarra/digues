import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor
struct HistoryItemTests {
    private func message(
        _ id: Int, from: Int = 12, at seconds: Int64, sort: Int64? = nil, info: Bool = false, system: String = "Unknown",
        viewType: String = "Text", text: String? = nil
    ) throws -> ChatMessage {
        let json = """
            {"id":\(id),"chatId":10,"fromId":\(from),"text":"\(text ?? "m\(id)")","state":10,"timestamp":\(seconds),
             "sortTimestamp":\(sort ?? seconds),"receivedTimestamp":\(seconds),
             "sender":{"id":\(from),"displayName":"Laia","address":"laia@example.org","color":"#876492"},
             "viewType":"\(viewType)","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":\(info),"systemMessageType":"\(system)"}
            """
        return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }

    @Test func repeatedDayKeepsUniqueIds() throws {
        let monday: Int64 = 1_795_000_000, tuesday = monday + 86_400
        // Sent order Monday, Tuesday, Monday again (a late message with an older timestamp).
        let items = HistoryItem.build(
            [try message(1, at: monday), try message(2, at: tuesday), try message(3, at: monday)],
            isGroup: false)
        #expect(Set(items.map(\.id)).count == items.count)
    }

    @Test func mergesWithinTenMinutesOnly() throws {
        let t: Int64 = 1_795_000_000
        let items = HistoryItem.build(
            [try message(1, at: t), try message(2, at: t + 60), try message(3, at: t + 60 + 700)],
            isGroup: true)
        let positions = items.compactMap { item -> BubbleMergePosition? in
            if case .message(_, let position, _, _, _, _, _) = item { position } else { nil }
        }
        #expect(positions == [.first, .last, .standalone])
    }

    @Test func theUnreadSeparatorOpensANewGroup() throws {
        let t: Int64 = 1_795_000_000
        let items = HistoryItem.build(
            [try message(1, at: t), try message(2, at: t + 60), try message(3, at: t + 120)], isGroup: true,
            unreadBoundary: 2)
        #expect(items.map(\.id) == ["day-1", "msg-1", "unread", "msg-2", "msg-3"])
        let rows = items.compactMap { item -> (BubbleMergePosition, Bool)? in
            if case .message(_, let position, let showsName, _, _, _, _) = item { (position, showsName) } else { nil }
        }
        #expect(rows.map(\.0) == [.standalone, .first, .last])
        #expect(rows.map(\.1) == [true, true, false])
    }

    @Test func theUnreadSeparatorSplitsAnAlbumAndNeverOpensTheHistory() throws {
        let t: Int64 = 1_795_000_000
        let photos = try (1...3).map { try message($0, at: t, viewType: "Image", text: "") }
        #expect(HistoryItem.build(photos, isGroup: false, unreadBoundary: 2).map(\.id) == ["day-1", "msg-1", "unread", "msg-2"])
        #expect(!HistoryItem.build(photos, isGroup: false, unreadBoundary: 1).contains(.unread))
    }

    @Test func liveLocationStartIsAMapBubbleNotAServiceLine() throws {
        let t: Int64 = 1_795_000_000
        let items = HistoryItem.build(
            [
                try message(1, at: t, info: true, system: "LocationStreamingEnabled"),
                try message(2, at: t, info: true, system: "EphemeralTimerChanged"),
            ],
            isGroup: false)
        guard case .message(let live, _, _, _, _, _, _) = items[1] else {
            Issue.record("live location start became \(items[1])")
            return
        }
        #expect(BubbleContentKind(live) == .location)
        #expect(items[2] == .service(id: 2, text: "m2"))
    }

    @Test func picturesSentTogetherBecomeOneAlbumCaptionedByTheLast() throws {
        let t: Int64 = 1_795_000_000
        let items = HistoryItem.build(
            [
                try message(1, at: t, viewType: "Image", text: ""),
                try message(2, at: t + 1, viewType: "Video", text: ""),
                try message(3, at: t + 2, viewType: "Image", text: "caption"),
                // After a caption a new album starts; so does a picture from someone else.
                try message(4, at: t + 3, viewType: "Image", text: ""),
                try message(5, from: 13, at: t + 3, viewType: "Image", text: ""),
                try message(6, from: 13, at: t + 30, viewType: "Image", text: ""),
            ],
            isGroup: false)
        let rows = items.compactMap { item -> [Int]? in
            if case .message(let message, _, _, _, _, _, let album) = item {
                album.isEmpty ? [message.id] : album.map(\.id)
            } else {
                nil
            }
        }
        #expect(rows == [[1, 2, 3], [4], [5], [6]])
        #expect(items[1].id == "msg-1")
        #expect(items[1].messageIds == [1, 2, 3])
    }

    @Test func twoWidePhotosKeepTheirStackedFramesAndOutsideCorners() {
        let tiles = MosaicLayout.tiles(
            for: Array(repeating: CGSize(width: 1600, height: 900), count: 2),
            maxSize: CGSize(width: 300, height: 300), spacing: 2)
        #expect(
            tiles == [
                .init(frame: CGRect(x: 0, y: 0, width: 300, height: 149), edges: [.top, .left, .right]),
                .init(frame: CGRect(x: 0, y: 151, width: 300, height: 149), edges: [.bottom, .left, .right]),
            ])
    }

    @Test(arguments: 2...10) func mosaicFillsItsWidthWithoutOverlaps(count: Int) {
        let shapes = [CGSize(width: 4000, height: 3000), CGSize(width: 3000, height: 4000), CGSize(width: 1000, height: 1000)]
        let sizes = (0..<count).map { shapes[$0 % shapes.count] }
        let tiles = MosaicLayout.tiles(for: sizes, maxSize: CGSize(width: 300, height: 300), spacing: 2)
        #expect(tiles.count == count)
        let bounds = tiles.reduce(CGRect.null) { $0.union($1.frame) }
        #expect(abs(bounds.width - 300) <= 1)
        for (i, a) in tiles.enumerated() {
            #expect(a.frame.width > 0 && a.frame.height > 0)
            for b in tiles[(i + 1)...] { #expect(!a.frame.insetBy(dx: 0.5, dy: 0.5).intersects(b.frame)) }
        }
        #expect(tiles.last?.edges.contains([.bottom, .right]) == true)
    }
}
