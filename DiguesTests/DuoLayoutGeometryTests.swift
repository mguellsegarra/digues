import Chatmail
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct DuoLayoutGeometryTests {
    private func makeMessage(id: Int, outgoing: Bool, text: String, timestamp: Int = 100) throws -> ChatMessage {
        let encodedText = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
        let fromId = outgoing ? 1 : 12
        let state = outgoing ? 26 : 10
        let json = """
            {"id":\(id),"chatId":10,"fromId":\(fromId),"text":\(encodedText),"state":\(state),
             "timestamp":\(timestamp),"sortTimestamp":\(timestamp),"receivedTimestamp":\(timestamp),
             "sender":{"id":\(fromId),"displayName":"Sergi","address":"peer@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """
        return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }

    private func makeHostedController(frame: CGRect = CGRect(x: 0, y: 0, width: 393, height: 852)) throws -> (
        UIWindow, ChatHistoryViewController, UICollectionView
    ) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = frame
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        return (window, controller, list)
    }

    @Test(arguments: [(leading: CGFloat(0), trailing: CGFloat(64)), (leading: CGFloat(64), trailing: CGFloat(0))])
    func horizontalSafeAreaInsetsConstrainCellsAndBubbles(leading: CGFloat, trailing: CGFloat) throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }

        let longText = String(repeating: "Museu Casteller Valls ", count: 6)
        let messages = [
            try makeMessage(id: 1, outgoing: false, text: longText, timestamp: 100),
            try makeMessage(id: 2, outgoing: true, text: longText, timestamp: 101),
        ]
        controller.setInsets(top: 80, bottom: 60)
        controller.apply(HistoryItem.build(messages, isGroup: false), jumpTarget: .constant(nil))
        list.layoutIfNeeded()

        let fullSize = controller.collectionView(
            list, layout: list.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))

        controller.setInsets(top: 80, bottom: 60, leading: leading, trailing: trailing)
        list.layoutIfNeeded()

        let expectedWidth = list.bounds.width - leading - trailing
        let insetSize = controller.collectionView(
            list, layout: list.collectionViewLayout, sizeForItemAt: IndexPath(item: 0, section: 0))
        #expect(abs(insetSize.width - expectedWidth) < 0.5)
        // Narrower available width wraps the long text taller than at full width.
        #expect(insetSize.height > fullSize.height)

        for case let cell as HistoryMessageCell in list.visibleCells {
            cell.layoutIfNeeded()
            let cellInWindow = cell.convert(cell.bounds, to: window)
            #expect(abs(cellInWindow.minX - leading) < 0.5)
            #expect(abs(cellInWindow.maxX - (window.bounds.width - trailing)) < 0.5)
            if let bubble = cell.bubbleFrame {
                let bubbleInWindow = cell.contentView.convert(bubble, to: window)
                #expect(bubbleInWindow.minX >= leading - 0.5)
                #expect(bubbleInWindow.maxX <= window.bounds.width - trailing + 0.5)
            }
        }
    }

    @Test func horizontalSafeAreaPreservesScrollAnchorOnWidthChange() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }

        let messages = try (1...40).map { i in
            try makeMessage(
                id: i, outgoing: i.isMultiple(of: 2),
                text: "Message \(i) with enough words to wrap differently when the safe area changes width",
                timestamp: 100 + i)
        }
        controller.setInsets(top: 80, bottom: 60)
        controller.apply(HistoryItem.build(messages, isGroup: false), jumpTarget: .constant(nil))
        list.layoutIfNeeded()

        // Scroll up into the middle of the history (away from newest).
        let targetOffset = max(200, list.contentSize.height / 2)
        list.contentOffset.y = targetOffset
        list.layoutIfNeeded()

        let centerY = list.bounds.minY + controller.view.bounds.height / 2
        let anchorCell = try #require(
            list.visibleCells.compactMap { $0 as? HistoryMessageCell }
                .min { abs($0.frame.midY - centerY) < abs($1.frame.midY - centerY) })
        let anchorId = try #require(anchorCell.item?.id)
        let beforeDisplacement = anchorCell.frame.minY - list.contentOffset.y

        // Fold: add a 64pt trailing safe area inset.
        controller.setInsets(top: 80, bottom: 60, leading: 0, trailing: 64)
        list.layoutIfNeeded()

        let afterCell = try #require(
            list.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.item?.id == anchorId })
        let afterDisplacement = afterCell.frame.minY - list.contentOffset.y
        #expect(abs(afterDisplacement - beforeDisplacement) <= 1.0)
    }

    @Test func selectionBadgeStaysInsideLeadingSafeArea() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }

        let messages = [try makeMessage(id: 1, outgoing: false, text: "Hello", timestamp: 100)]
        controller.setInsets(top: 80, bottom: 60, leading: 64, trailing: 0)
        controller.apply(HistoryItem.build(messages, isGroup: false), jumpTarget: .constant(nil))
        controller.setSelection([1], animated: false)
        list.layoutIfNeeded()

        let cell = try #require(list.visibleCells.compactMap { $0 as? HistoryMessageCell }.first)
        cell.layoutIfNeeded()
        let badge = try #require(cell.subviews.first { $0 !== cell.contentView })
        let badgeInWindow = cell.convert(badge.frame, to: window)
        #expect(badgeInWindow.minX >= 64)
    }

    @Test func changingVerticalAndHorizontalInsetsKeepsCenteredSearchHitCentered() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }

        let messages = try (1...40).map { i in
            try makeMessage(
                id: i, outgoing: i.isMultiple(of: 2),
                text: "Searchable message \(i) with enough text to rewrap when the horizontal safe area changes",
                timestamp: 100 + i)
        }
        let targetId = 20
        var jump: Int? = targetId
        controller.setInsets(top: 102, bottom: 346)
        controller.apply(
            HistoryItem.build(messages, isGroup: false), searchQuery: "Searchable", matchedIds: [targetId],
            jumpTarget: Binding(get: { jump }, set: { jump = $0 }))
        list.layoutIfNeeded()

        // Change both vertical and horizontal insets in the same call (e.g. rotating or folding during search).
        controller.setInsets(top: 80, bottom: 120, leading: 0, trailing: 64)
        list.layoutIfNeeded()

        let targetCell = try #require(
            list.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == targetId })
        let cellInView = targetCell.convert(targetCell.bounds, to: controller.view)
        let visibleCenterY = (80 + (controller.view.bounds.height - 120)) / 2
        // Account for bottomGap (11) vs gap (8) asymmetry (~1.5pt) plus pixel rounding.
        #expect(abs(cellInView.midY - visibleCenterY) <= 10)
    }

    @Test func unfoldingFromUnreadOpeningToFittingHeightPinsToNewest() throws {
        let (window, controller, list) = try makeHostedController(frame: CGRect(x: 0, y: 0, width: 393, height: 420))
        defer { window.isHidden = true }

        // Enough messages that unread separator is above the newest end on a short viewport,
        // but everything from the unread separator down fits once the viewport grows taller/wider.
        let messages = try (1...12).map { i in
            try makeMessage(
                id: i, outgoing: false,
                text: "Unread opening message \(i) with enough text to wrap at narrow width",
                timestamp: 100 + i)
        }
        controller.setInsets(top: 60, bottom: 60, leading: 0, trailing: 64)
        controller.apply(
            HistoryItem.build(messages, isGroup: false, unreadBoundary: 9), unreadBoundary: 9, jumpTarget: .constant(nil))
        list.layoutIfNeeded()

        // Unfold to a taller, wider viewport with no side inset so everything from unread down fits.
        window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        controller.view.frame = window.bounds
        controller.setInsets(top: 60, bottom: 60, leading: 0, trailing: 0)
        window.layoutIfNeeded()
        list.layoutIfNeeded()

        // Must settle at newest (-contentInset.top), not jump to a stale pre-resize anchor.
        #expect(abs(list.contentOffset.y + list.contentInset.top) <= 1.0)
    }

    @Test func flexibleMinWidthLayoutKeepsPreferredWidthOrShrinksToFit() {
        let hostWide = UIHostingController(
            rootView: FlexibleMinWidthLayout(preferredMinWidth: 150) {
                Text("Sergi").lineLimit(1)
            }
            .padding(.horizontal, 14)
        )
        let wideSize = hostWide.sizeThatFits(in: CGSize(width: 300, height: 44))
        #expect(abs(wideSize.width - 178) < 0.5)

        let hostNarrow = UIHostingController(
            rootView: FlexibleMinWidthLayout(preferredMinWidth: 150) {
                VStack(spacing: 0) {
                    Text("Sergi").lineLimit(1)
                    Text("last seen 2 minutes ago").lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
        )
        let narrowSize = hostNarrow.sizeThatFits(in: CGSize(width: 140, height: 44))
        #expect(narrowSize.width <= 140.5)
        #expect(narrowSize.width > 100)
    }

    @Test func pollBubbleFitsNarrowSplitColumnAndKeepsWideMinimum() throws {
        // Duo inner portrait chat column (349pt) in a group chat leaves 239pt inside the bubble;
        // ordinary iPhone widths (375..440pt) leave >= 265pt and must keep the 260pt minimum unchanged.
        #expect(PollBubbleRow<EmptyView>.minimumWidth(for: 239) == 239)
        #expect(PollBubbleRow<EmptyView>.minimumWidth(for: 210) == 210)
        #expect(PollBubbleRow<EmptyView>.minimumWidth(for: 265) == 260)
        #expect(PollBubbleRow<EmptyView>.minimumWidth(for: 320) == 260)
        #expect(PollBubbleRow<EmptyView>.minimumWidth(for: -10) == 0)

        let message = try makeMessage(id: 50, outgoing: false, text: "", timestamp: 100)
        let info = WebxdcInfo(
            name: "Poll", icon: "", document: nil, summary: nil, sourceCodeUrl: nil, internetAccess: false,
            selfAddr: "me@example.org", isAppSender: false, isBroadcast: false, sendUpdateInterval: 0,
            sendUpdateMaxSize: 0)
        let state = PollState(
            question: "Next stop in Valls?",
            options: [PollOption(id: "a", text: "Museu Casteller"), PollOption(id: "b", text: "Capella del Roser")],
            isAnonymous: false, allowsMultipleAnswers: false, isQuiz: false, correctOptionId: nil, explanation: "",
            creator: "peer@example.org", isClosed: false, votes: [:], voterNames: [:])
        let narrowHost = UIHostingController(
            rootView: PollBubbleRow(message: message, info: info, state: state, maxWidth: 239, showsMeta: true) {
                Text("11:06")
            }
        )
        let narrowSize = narrowHost.sizeThatFits(in: CGSize(width: 239, height: CGFloat.greatestFiniteMagnitude))
        #expect(narrowSize.width <= 239.5)

        let wideHost = UIHostingController(
            rootView: PollBubbleRow(message: message, info: info, state: state, maxWidth: 280, showsMeta: true) {
                Text("11:06")
            }
        )
        let wideSize = wideHost.sizeThatFits(in: CGSize(width: 280, height: CGFloat.greatestFiniteMagnitude))
        #expect(wideSize.width >= 259.5)
        #expect(wideSize.width <= 280.5)
    }
}
