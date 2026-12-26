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
        list.layoutIfNeeded()
        let fills = try list.visibleCells.compactMap { cell -> (Int, CGRect)? in
            guard let cell = cell as? HistoryMessageCell, let id = cell.message?.id else { return nil }
            cell.layoutIfNeeded()
            let frame = try #require(cell.bubbleFrame)
            let paint = BubbleShape(direction: .incoming).path(in: frame).boundingRect
            return (id, cell.contentView.convert(paint, to: window))
        }.sorted { $0.0 < $1.0 }.map(\.1)
        try #require(fills.count == 3)
        // IndexPath(item: 0) is the newest message (standalone, fills[2]): 6pt top + 6pt bottom + 1pt stroke inset each side.
        #expect(abs(firstSize.height - (fills[2].height + 2 + 10)) < 0.01, "firstSize \(firstSize), standalone fill \(fills[2])")
        #expect(abs(fills[0].height - 39) <= pixel + 0.5)
        #expect(abs(fills[1].height - (59 + pixel)) <= pixel + 0.5)
        #expect(abs(fills[1].minY - fills[0].maxY - 2) <= pixel + 0.01, "Cluster frames \(fills), display pixel \(pixel)")
        #expect(
            abs(fills[2].minY - fills[1].maxY - (5 + 2 + 5)) <= pixel + 0.01,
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
            let gap: CGFloat = 5
            let expectedBottom = hasReactions ? gap + 23 : gap
            #expect(abs(frame.minY - gap) <= 1, "row \(index), bubble \(frame), cell \(cell.contentView.bounds)")
            #expect(
                abs(cell.bounds.height - frame.maxY - expectedBottom) <= 1, "row \(index), bubble \(frame), cell \(cell.bounds)")
        }
    }

    @Test func mentionAndCommandCandidatesScopeRelayoutToMatchingRows() throws {
        let plainJSON = """
            {"id":1,"chatId":10,"fromId":12,"text":"Plain hello","state":10,"timestamp":10,"sortTimestamp":10,
             "receivedTimestamp":10,"sender":{"id":12,"displayName":"A","address":"a@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let mentionJSON = """
            {"id":2,"chatId":10,"fromId":12,"text":"Hey @Alice","state":10,"timestamp":20,"sortTimestamp":20,
             "receivedTimestamp":20,"sender":{"id":12,"displayName":"A","address":"a@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let commandJSON = """
            {"id":3,"chatId":10,"fromId":12,"text":"/help","state":10,"timestamp":30,"sortTimestamp":30,
             "receivedTimestamp":30,"sender":{"id":12,"displayName":"A","address":"a@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let plain = try JSONDecoder().decode(ChatMessage.self, from: Data(plainJSON.utf8))
        let mention = try JSONDecoder().decode(ChatMessage.self, from: Data(mentionJSON.utf8))
        let command = try JSONDecoder().decode(ChatMessage.self, from: Data(commandJSON.utf8))
        let rows = HistoryItem.build([plain, mention, command], isGroup: true).filter { $0.messageId != nil }
        try #require(rows.count == 3)
        #expect(!ChatHistoryViewController.itemContainsMentionCandidate(rows[0]))
        #expect(ChatHistoryViewController.itemContainsMentionCandidate(rows[1]))
        #expect(!ChatHistoryViewController.itemContainsMentionCandidate(rows[2]))
        #expect(!ChatHistoryViewController.itemContainsCommandCandidate(rows[0]))
        #expect(!ChatHistoryViewController.itemContainsCommandCandidate(rows[1]))
        #expect(ChatHistoryViewController.itemContainsCommandCandidate(rows[2]))
    }

    @Test func crossOpenHeightCacheReusesAcrossControllersAndInvalidatesOnTextSizeChange() throws {
        ChatHistoryViewController.clearHeightCache()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let json = """
            {"id":42,"chatId":10,"fromId":12,"text":"Cached row text that spans a couple of words","state":10,
             "timestamp":10,"sortTimestamp":10,"receivedTimestamp":10,
             "sender":{"id":12,"displayName":"Peer","address":"peer@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        let items = HistoryItem.build([message], isGroup: false)

        let window1 = UIWindow(windowScene: scene)
        let first = ChatHistoryViewController()
        first.actions.accountId = 7
        window1.rootViewController = first
        window1.isHidden = false
        defer { window1.isHidden = true }
        window1.layoutIfNeeded()
        first.apply(items, jumpTarget: .constant(nil))
        let list1 = try #require(first.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let size1 = first.collectionView(
            list1, layout: list1.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))

        let window2 = UIWindow(windowScene: scene)
        let second = ChatHistoryViewController()
        second.actions.accountId = 7
        window2.rootViewController = second
        window2.isHidden = false
        defer { window2.isHidden = true }
        window2.layoutIfNeeded()
        second.apply(items, jumpTarget: .constant(nil))
        let list2 = try #require(second.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let size2 = second.collectionView(
            list2, layout: list2.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))
        #expect(abs(size1.height - size2.height) < 0.01)
        #expect(first.sizingMeasurements == 1)
        #expect(second.sizingMeasurements == 0)

        // Changing text size must invalidate the cached height rather than returning the smaller size.
        var larger = second.messageAppearance
        larger.textSize = .accessibility3
        second.messageAppearance = larger
        second.apply(items, jumpTarget: .constant(nil))
        let sizeLarger = second.collectionView(
            list2, layout: list2.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))
        #expect(sizeLarger.height > size2.height)
        #expect(second.sizingMeasurements == 1)
    }

    @Test func aColourOnlyThemeChangeRedrawsRowsWithoutMeasuringThem() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        controller.view.frame = window.bounds
        controller.setInsets(top: 80, bottom: 60)
        controller.view.layoutIfNeeded()
        let messages = try (1...16).map { id in
            let json = """
                {"id":\(id),"chatId":10,"fromId":12,"text":"1\\n2\\n3\\n4\\n5\\n6\\n7","state":10,"timestamp":\(id * 21600),
                 "sortTimestamp":\(id * 21600),"receivedTimestamp":\(id * 21600),
                 "sender":{"id":12,"displayName":"Test","address":"peer@example.org","color":"#876492"},
                 "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
        let items = HistoryItem.build(messages, isGroup: false)
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        func show(_ theme: DiguesTheme) {
            controller.theme = theme
            controller.apply(items, jumpTarget: .constant(nil))
            list.layoutIfNeeded()
        }
        /// Brightness of each bubble on screen, sampled between its edge and its text.
        func bubbleBrightness() throws -> [CGFloat] {
            try list.visibleCells.compactMap { $0 as? HistoryMessageCell }.filter { $0.message != nil }.map { cell in
                cell.layoutIfNeeded()
                let bubble = try #require(cell.bubbleFrame)
                let pixel = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in
                    cell.contentView.drawHierarchy(
                        in: cell.contentView.bounds.offsetBy(dx: -bubble.minX - 8, dy: -bubble.midY), afterScreenUpdates: true)
                }
                let context = try #require(
                    CGContext(
                        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(try #require(pixel.cgImage), in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return CGFloat(try #require(context.data).load(fromByteOffset: 1, as: UInt8.self)) / 255
            }
        }
        /// The day rows the pinned pill stands in for.
        func hiddenDays() -> [String] {
            list.visibleCells.compactMap { $0 as? HistoryMessageCell }.filter { $0.contentView.alpha == 0 }.compactMap(\.item?.id)
        }

        show(NewDesignThemeFlavour.light.theme())
        #expect(controller.sizingMeasurements == messages.count)
        #expect(try bubbleBrightness().allSatisfy { $0 > 0.8 })
        let pinned = hiddenDays()
        try #require(!pinned.isEmpty)
        let offset = list.contentOffset

        show(NewDesignThemeFlavour.dark.theme())
        #expect(controller.sizingMeasurements == messages.count)
        #expect(try bubbleBrightness().allSatisfy { $0 < 0.4 })
        #expect(hiddenDays() == pinned)
        #expect(list.contentOffset == offset)

        // Rows that were off screen come in with the new colours.
        list.contentOffset.y = list.contentSize.height - list.bounds.height + list.contentInset.bottom
        list.layoutIfNeeded()
        #expect(try bubbleBrightness().allSatisfy { $0 < 0.4 })
        #expect(controller.sizingMeasurements == messages.count)

        // Without a wallpaper, media drops its bubble and its insets, so heights are stale.
        show(.day)
        #expect(controller.sizingMeasurements == 2 * messages.count)
    }
}
