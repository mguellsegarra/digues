import Chatmail
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct HistoryItemTests {
    private func message(
        _ id: Int, from: Int = 12, at seconds: Int64, sort: Int64? = nil, info: Bool = false, system: String = "Unknown",
        viewType: String = "Text", text: String? = nil, state: Int = 10
    ) throws -> ChatMessage {
        let json = """
            {"id":\(id),"chatId":10,"fromId":\(from),"text":"\(text ?? "m\(id)")","state":\(state),"timestamp":\(seconds),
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
            if case .message(_, let position, _, _, _, _, _, _, _) = item { position } else { nil }
        }
        #expect(positions == [.first, .last, .standalone])
    }

    @Test func burstClusteringAndDeliveryStateInvariance() throws {
        let base: Int64 = 1_795_000_020
        // Sent (26), delivered (28), read (29) in the same minute hide the earlier burst footer consistently.
        let sentFirst = HistoryItem.build(
            [try message(1, from: 1, at: base, state: 26), try message(2, from: 1, at: base + 10, state: 26)],
            isGroup: false)
        let deliveredSecond = HistoryItem.build(
            [try message(1, from: 1, at: base, state: 26), try message(2, from: 1, at: base + 10, state: 28)],
            isGroup: false)
        let sendingFirst = HistoryItem.build(
            [try message(1, from: 1, at: base, state: 20), try message(2, from: 1, at: base + 10, state: 26)],
            isGroup: false)
        let overThreeMin = HistoryItem.build(
            [try message(1, from: 1, at: base, state: 26), try message(2, from: 1, at: base + 190, state: 26)],
            isGroup: false)

        func extract(_ items: [HistoryItem]) -> [(BubbleMergePosition, Bool)] {
            items.compactMap {
                if case .message(_, _, _, _, _, _, _, let burst, let hides) = $0 { (burst, hides) } else { nil }
            }
        }
        #expect(extract(sentFirst).map(\.0) == [.first, .last])
        #expect(extract(sentFirst).map(\.1) == [true, false])
        #expect(extract(deliveredSecond).map(\.1) == [true, false])
        #expect(extract(sendingFirst).map(\.1) == [false, false])
        #expect(extract(overThreeMin).map(\.0) == [.standalone, .standalone])
    }

    @Test func theUnreadSeparatorOpensANewGroup() throws {
        let t: Int64 = 1_795_000_000
        let items = HistoryItem.build(
            [try message(1, at: t), try message(2, at: t + 60), try message(3, at: t + 120)], isGroup: true,
            unreadBoundary: 2)
        #expect(items.map(\.id) == ["day-1", "msg-1", "unread", "msg-2", "msg-3"])
        let rows = items.compactMap { item -> (BubbleMergePosition, Bool)? in
            if case .message(_, let position, let showsName, _, _, _, _, _, _) = item { (position, showsName) } else { nil }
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
                try message(3, at: t, info: true, system: "ChatProtectionEnabled"),
            ],
            isGroup: false)
        guard case .message(let live, _, _, _, _, _, _, _, _) = items[1] else {
            Issue.record("live location start became \(items[1])")
            return
        }
        #expect(BubbleContentKind(live) == .location)
        #expect(items[2] == .service(id: 2, text: "m2", systemImage: nil))
        #expect(items[3] == .service(id: 3, text: "m3", systemImage: "lock.fill"))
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
            if case .message(let message, _, _, _, _, _, let album, _, _) = item {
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

    @Test func deliveryStateChangeDoesNotRequireRelayout() throws {
        let t: Int64 = 1_795_000_000
        let sending = HistoryItem.message(
            try message(1, from: 1, at: t, text: "hello", state: 20), position: .standalone, showsName: false,
            showsAvatar: false, groupColumn: false, key: 1)
        let sent = HistoryItem.message(
            try message(1, from: 1, at: t, text: "hello", state: 26), position: .standalone, showsName: false,
            showsAvatar: false, groupColumn: false, key: 1)
        let delivered = HistoryItem.message(
            try message(1, from: 1, at: t, text: "hello", state: 28), position: .standalone, showsName: false,
            showsAvatar: false, groupColumn: false, key: 1)
        let failed = HistoryItem.message(
            try message(1, from: 1, at: t, text: "hello", state: 24), position: .standalone, showsName: false,
            showsAvatar: false, groupColumn: false, key: 1)
        let edited = HistoryItem.message(
            try message(1, from: 1, at: t, text: "hello world", state: 26), position: .standalone, showsName: false,
            showsAvatar: false, groupColumn: false, key: 1)
        #expect(!HistoryItem.needsRelayout(from: sending, to: sent))
        #expect(!HistoryItem.needsRelayout(from: sent, to: delivered))
        #expect(HistoryItem.needsRelayout(from: sent, to: failed))
        #expect(HistoryItem.needsRelayout(from: sent, to: edited))
    }

    @Test func mediaBubbleAnimatedImageOnlyMatchesCurrentGifFile() {
        let gif = UIImage()
        let state = (file: "/tmp/a.gif", image: gif)
        #expect(MediaBubbleContent<EmptyView, EmptyView>.animatedImage(for: state, file: "/tmp/a.gif", viewType: "Gif") === gif)
        #expect(MediaBubbleContent<EmptyView, EmptyView>.animatedImage(for: state, file: "/tmp/b.gif", viewType: "Gif") == nil)
        #expect(MediaBubbleContent<EmptyView, EmptyView>.animatedImage(for: state, file: "/tmp/a.gif", viewType: "Image") == nil)
        #expect(MediaBubbleContent<EmptyView, EmptyView>.animatedImage(for: state, file: nil, viewType: "Gif") == nil)
    }
}
