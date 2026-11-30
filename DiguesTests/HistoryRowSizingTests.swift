import Chatmail
import SwiftUI
import Testing
import UIKit
@testable import Digues

@MainActor
struct HistoryRowSizingTests {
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
            ("Voice", true, false), ("Image", true, false), ("Text", false, true)
        ]
        for (index, fixture) in cases.enumerated() {
            let (type, hasQuote, hasReactions) = fixture
            let quote = !hasQuote ? "" : """
            ,"quote":{"kind":"WithMessage","text":"Hi","authorDisplayName":"Me"}
            """
            let reactions = hasReactions ? """
            ,"reactions":{"reactions":[{"emoji":"👍","count":2,"isFromSelf":false}]}
            """ : ""
            let json = """
            {"id":\(index + 1),"chatId":10,"fromId":12,"text":"Resposta amb la cita a tota l'amplada","state":10,
             "timestamp":10,"sortTimestamp":10,"receivedTimestamp":10,
             "sender":{"id":12,"displayName":"Test Peer","address":"peer@example.org","color":"#876492"},
             "viewType":"\(type)","dimensionsWidth":300,"dimensionsHeight":150,"isInfo":false,"systemMessageType":"Unknown"\(quote)\(reactions)}
            """
            let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
            let row = HistoryItem.message(message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: message.id)
            controller.apply([row], jumpTarget: .constant(nil))
            let path = IndexPath(item: 0, section: 0)
            list.layoutIfNeeded()
            let cell = try #require(list.cellForItem(at: path) as? HistoryMessageCell)
            cell.layoutIfNeeded()
            let frame = try #require(cell.bubbleFrame)
            let gap = DiguesMetrics.Bubble.unmergedGap
            #expect(abs(frame.minY - gap) <= 1, "row \(index), bubble \(frame), cell \(cell.contentView.bounds)")
            #expect(abs(frame.maxY - cell.bounds.height) <= 1, "row \(index), bubble \(frame), cell \(cell.bounds)")
        }
    }
}
