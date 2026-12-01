import Chatmail
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct HistoryRowSizingTests {
    @Test func visibleBubbleHeightsAndClusterGapsFollowTheTextInHistory() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        controller.setInsets(
            top: controller.view.safeAreaInsets.top,
            bottom: controller.view.safeAreaInsets.bottom + DiguesMetrics.Composer.rowHeight)

        let sample = ["One line", "First line\nSecond line", "New cluster"]
        let messages = try sample.enumerated().map { index, text in
            // The third message starts a new cluster after more than ten minutes.
            let timestamp = index == 2 ? 1000 : 1 + index
            let encodedText = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
            let json = """
                {"id":\(index + 1),"chatId":10,"fromId":12,"text":\(encodedText),"state":10,
                 "timestamp":\(timestamp),"sortTimestamp":\(timestamp),"receivedTimestamp":\(timestamp),
                 "sender":{"id":12,"displayName":"Test","address":"peer@example.org","color":"#876492"},
                 "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
        controller.apply(HistoryItem.build(messages, isGroup: false), jumpTarget: .constant(nil))
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let pixel = DiguesMetrics.hairline(for: list.traitCollection.displayScale)
        let firstSize = controller.collectionView(
            list, layout: list.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))
        #expect(abs(firstSize.height - (35 + 2 * (2 + pixel))) < 0.01)
        list.layoutIfNeeded()
        let fills = try list.visibleCells.compactMap { cell -> (Int, CGRect)? in
            guard let cell = cell as? HistoryMessageCell, let id = cell.message?.id else { return nil }
            cell.layoutIfNeeded()
            let frame = try #require(cell.bubbleFrame)
            let paint = BubbleShape(direction: .incoming).path(in: frame).boundingRect
            return (id, cell.contentView.convert(paint, to: window))
        }.sorted { $0.0 < $1.0 }.map(\.1)
        try #require(fills.count == 3)
        #expect(abs(fills[0].height - 33) <= pixel + 0.01)
        #expect(abs(fills[1].height - 56) <= pixel + 0.01)
        #expect(abs(fills[1].minY - fills[0].maxY - 2) <= pixel + 0.01, "Cluster frames \(fills), display pixel \(pixel)")
        #expect(
            abs(fills[2].minY - fills[1].maxY - (6 + 2 * pixel)) <= pixel + 0.01,
            "Cluster frames \(fills), display pixel \(pixel)")
    }

    @Test func bubblesStayInsideNewestCellBelowNavigationBar() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        controller.additionalSafeAreaInsets.top = 54
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        // The navigation bar makes the top safe area larger than the composer inset.
        controller.setInsets(top: controller.view.safeAreaInsets.top, bottom: controller.view.safeAreaInsets.top - 34)
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let cases = [
            ("Text", false, false), ("Text", true, false), ("File", true, false),
            ("Voice", true, false), ("Image", true, false), ("Text", false, true),
        ]
        for (index, fixture) in cases.enumerated() {
            let (type, hasQuote, hasReactions) = fixture
            let quote =
                !hasQuote
                ? ""
                : """
                ,"quote":{"kind":"WithMessage","text":"Hi","authorDisplayName":"Me"}
                """
            let reactions =
                hasReactions
                ? """
                ,"reactions":{"reactions":[{"emoji":"👍","count":2,"isFromSelf":false}]}
                """ : ""
            let json = """
                {"id":\(index + 1),"chatId":10,"fromId":12,"text":"Resposta amb la cita a tota l'amplada","state":10,
                 "timestamp":10,"sortTimestamp":10,"receivedTimestamp":10,
                 "sender":{"id":12,"displayName":"Test Peer","address":"peer@example.org","color":"#876492"},
                 "viewType":"\(type)","dimensionsWidth":300,"dimensionsHeight":150,"isInfo":false,"systemMessageType":"Unknown"\(quote)\(reactions)}
                """
            let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
            let row = HistoryItem.message(
                message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: message.id)
            controller.apply([row], jumpTarget: .constant(nil))
            let path = IndexPath(item: 0, section: 0)
            list.layoutIfNeeded()
            let cell = try #require(list.cellForItem(at: path) as? HistoryMessageCell)
            cell.layoutIfNeeded()
            let frame = try #require(cell.bubbleFrame)
            let gap = DiguesMetrics.Bubble.clusterEndInset + DiguesMetrics.hairline(for: list.traitCollection.displayScale)
            #expect(abs(frame.minY - gap) <= 1, "row \(index), bubble \(frame), cell \(cell.contentView.bounds)")
            #expect(abs(cell.bounds.height - frame.maxY - gap) <= 1, "row \(index), bubble \(frame), cell \(cell.bounds)")
        }
    }
}
