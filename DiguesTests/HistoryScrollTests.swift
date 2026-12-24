import Chatmail
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct HistoryScrollTests {
    private func makeMessage(id: Int, outgoing: Bool, spacing: Int = 60, state: Int? = nil) throws -> ChatMessage {
        let fromId = outgoing ? 1 : 12
        let resolvedState = state ?? (outgoing ? 26 : 10)
        let data = Data(
            #"""
            {"id":\#(id),"chatId":10,"fromId":\#(fromId),"text":"Message \#(id) with enough text to occupy vertical space",
             "state":\#(resolvedState),"timestamp":\#(1_700_000_000 + id * spacing),
             "sortTimestamp":\#(1_700_000_000 + id * spacing),"receivedTimestamp":\#(1_700_000_000 + id * spacing),
             "sender":{"id":\#(fromId),"displayName":"User","address":"u@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """#.utf8)
        return try JSONDecoder().decode(ChatMessage.self, from: data)
    }

    private func makeItems(ids: [Int], outgoing: Set<Int> = [], spacing: Int = 60, states: [Int: Int] = [:]) throws
        -> [HistoryItem]
    {
        let messages = try ids.map {
            try makeMessage(id: $0, outgoing: outgoing.contains($0), spacing: spacing, state: states[$0])
        }
        return HistoryItem.build(messages, isGroup: false)
    }

    private func makeHostedController() throws -> (UIWindow, ChatHistoryViewController, UICollectionView) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        window.isHidden = false
        controller.loadViewIfNeeded()
        controller.view.frame = window.bounds
        controller.setInsets(top: 80, bottom: 60)
        controller.view.layoutIfNeeded()
        let collectionView = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        return (window, controller, collectionView)
    }

    @Test func initialDeferredOlderRowsKeepContentOffsetAtNewest() throws {
        let (window, controller, collectionView) = try makeHostedController()
        defer { window.isHidden = true }

        let items = try makeItems(ids: Array(1...60))
        controller.apply(items, jumpTarget: .constant(nil))
        collectionView.layoutIfNeeded()
        let newestOffset = -collectionView.contentInset.top
        #expect(abs(collectionView.contentOffset.y - newestOffset) <= 2)
        // Initial apply defers older off-screen rows while keeping the viewport full.
        let initialCount = collectionView.numberOfItems(inSection: 0)
        #expect(initialCount > 0 && initialCount < items.count)

        // Applying the full page once older rows are ready must keep the newest offset unchanged.
        controller.cancelPremeasure()
        let extra = try makeItems(ids: Array(1...60))
        controller.apply(extra, jumpTarget: .constant(nil))
        collectionView.layoutIfNeeded()
        #expect(abs(collectionView.contentOffset.y - newestOffset) <= 2)
    }

    @Test func sendingWhileScrolledUpScrollsToNewest() throws {
        let (window, controller, collectionView) = try makeHostedController()
        defer { window.isHidden = true }

        var jump: Int?
        let binding = Binding(get: { jump }, set: { jump = $0 })
        let initial = try makeItems(ids: Array(1...30))
        controller.apply(initial, scrollToNewestRevision: 0, jumpTarget: binding)
        collectionView.layoutIfNeeded()
        let newestOffset = -collectionView.contentInset.top
        #expect(abs(collectionView.contentOffset.y - newestOffset) <= 2)

        // Scroll up away from the newest message.
        let scrolledUp = newestOffset + 400
        collectionView.contentOffset.y = scrolledUp
        collectionView.layoutIfNeeded()
        #expect(collectionView.contentOffset.y > newestOffset + 100)

        // Sending a new outgoing message must scroll back down to the newest end.
        let afterSend = try makeItems(ids: Array(1...31), outgoing: [31])
        controller.apply(afterSend, scrollToNewestRevision: 1, jumpTarget: binding)
        controller.advanceNewestScroll(at: CACurrentMediaTime() + DiguesHistoryMotion.sendDuration + 0.1)
        #expect(abs(collectionView.contentOffset.y - newestOffset) <= 2)
    }

    @Test(arguments: [false, true])
    func confirmingPendingRowDuringScrollRespectsNewDrag(drag: Bool) throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }
        let messages = try (1...30).map { try makeMessage(id: $0, outgoing: false) }
        controller.apply(HistoryItem.build(messages, isGroup: true), jumpTarget: .constant(nil))
        list.layoutIfNeeded()
        list.contentOffset.y = 700
        let pending = try makeMessage(id: -1, outgoing: true)
        let sent = try makeMessage(id: 31, outgoing: true)
        let initial = HistoryItem.build(messages + [pending], isGroup: true)
        let confirmed = HistoryItem.build(messages + [sent], isGroup: true, rowKeys: [31: -1])
        try #require(initial.map(\.id) == confirmed.map(\.id))
        controller.apply(initial, scrollToNewestRevision: 1, jumpTarget: .constant(nil))
        let now = CACurrentMediaTime()
        controller.advanceNewestScroll(at: now + DiguesHistoryMotion.sendDuration / 3)
        if !UIAccessibility.isReduceMotionEnabled {
            #expect(list.contentOffset.y > -list.contentInset.top && list.contentOffset.y < 700)
        }
        list.stopScrollingAndZooming()
        controller.setInsets(top: 120, bottom: 30)
        controller.apply(confirmed, scrollToNewestRevision: 1, jumpTarget: .constant(nil))
        if drag {
            controller.scrollViewWillBeginDragging(list)
            list.contentOffset.y = 320
        }
        controller.advanceNewestScroll(at: now + 1)
        #expect(abs(list.contentOffset.y - (drag ? 320 : -list.contentInset.top)) <= 2)
    }

    // One window for every unread opening case: more hosted tests in parallel push the animated ones past their deadline.
    @Test func openingWithUnreadPutsTheSeparatorUnderTheBarAndKeepsItThere() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        defer { window.isHidden = true }
        func makeList() throws -> (ChatHistoryViewController, UICollectionView) {
            let controller = ChatHistoryViewController()
            controller.loadViewIfNeeded()
            controller.view.frame = .zero
            controller.view.layoutIfNeeded()
            return (controller, try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first))
        }
        func show(_ controller: ChatHistoryViewController, _ list: UICollectionView) {
            window.rootViewController = controller
            window.isHidden = false
            controller.view.frame = window.bounds
            controller.view.layoutIfNeeded()
            list.layoutIfNeeded()
        }
        let messages = try (1...31).map { try makeMessage(id: $0, outgoing: false) }
        let (controller, list) = try makeList()
        func separatorTop() throws -> CGFloat {
            list.layoutIfNeeded()
            let cell = try #require(
                list.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.item == .unread })
            return cell.convert(cell.bounds, to: window).minY
        }
        // The list overscans above the view, so its inset counts from there.
        func barBottom() -> CGFloat { list.contentInset.bottom + list.frame.minY }
        // Applied before the list has a height, as SwiftUI may do on the first update.
        controller.apply(
            HistoryItem.build(Array(messages.prefix(30)), isGroup: false, unreadBoundary: 11), unreadBoundary: 11,
            jumpTarget: .constant(nil))
        controller.setInsets(top: 80, bottom: 60)
        #expect(controller.view.bounds.height == 0)
        show(controller, list)
        #expect(abs(try separatorTop() - barBottom()) <= 1)  // the bar inset: 80 + gap
        #expect(list.contentOffset.y > -list.contentInset.top + 100)

        controller.apply(
            HistoryItem.build(messages, isGroup: false, unreadBoundary: 11), unreadBoundary: 11,
            jumpTarget: .constant(nil))
        #expect(abs(try separatorTop() - barBottom()) <= 1)

        // The bar settles taller after the opening.
        controller.setInsets(top: 120, bottom: 60)
        #expect(abs(try separatorTop() - barBottom()) <= 1)

        // Nothing read yet: no separator, the chat opens at its first message.
        let (fresh, freshList) = try makeList()
        let items = HistoryItem.build(Array(messages.prefix(30)), isGroup: false, unreadBoundary: 1)
        #expect(!items.contains(.unread))
        fresh.setInsets(top: 80, bottom: 60)
        fresh.apply(items, unreadBoundary: 1, jumpTarget: .constant(nil))
        show(fresh, freshList)
        let top = freshList.contentSize.height - freshList.bounds.height + freshList.contentInset.bottom
        #expect(abs(freshList.contentOffset.y - top) <= 1)

        // Everything from the separator down fits: the newest end, pinned as usual for what arrives next.
        let (short, shortList) = try makeList()
        short.setInsets(top: 80, bottom: 60)
        short.apply(
            HistoryItem.build(Array(messages.prefix(4)), isGroup: false, unreadBoundary: 3), unreadBoundary: 3,
            jumpTarget: .constant(nil))
        show(short, shortList)
        short.apply(
            HistoryItem.build(Array(messages.prefix(30)), isGroup: false, unreadBoundary: 3), unreadBoundary: 3,
            jumpTarget: .constant(nil))
        shortList.layoutIfNeeded()
        #expect(abs(shortList.contentOffset.y + shortList.contentInset.top) <= 1)
        // The next message rises in like in any chat read to the end.
        short.apply(
            HistoryItem.build(messages, isGroup: false, unreadBoundary: 3), unreadBoundary: 3, jumpTarget: .constant(nil))
        let arrived = try #require(
            shortList.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == 31 })
        #expect(arrived.layer.animationKeys()?.contains { $0.hasPrefix("insertion.") } == true)
    }

    @Test func incomingMessageWhileScrolledUpKeepsPosition() async throws {
        let (window, controller, collectionView) = try makeHostedController()
        defer { window.isHidden = true }

        var jump: Int?
        let binding = Binding(get: { jump }, set: { jump = $0 })
        let initial = try makeItems(ids: Array(1...30))
        controller.apply(initial, scrollToNewestRevision: 0, jumpTarget: binding)
        collectionView.layoutIfNeeded()
        let newestOffset = -collectionView.contentInset.top

        collectionView.contentOffset.y = newestOffset + 400
        collectionView.layoutIfNeeded()

        let afterIncoming = try makeItems(ids: Array(1...31))
        controller.apply(afterIncoming, scrollToNewestRevision: 0, jumpTarget: binding)
        collectionView.layoutIfNeeded()

        #expect(collectionView.contentOffset.y > newestOffset + 200)
    }

    @Test func insetChangeWhileScrollingToNewestDoesNotCancelScroll() throws {
        let (window, controller, collectionView) = try makeHostedController()
        defer { window.isHidden = true }

        var jump: Int?
        let binding = Binding(get: { jump }, set: { jump = $0 })
        let initial = try makeItems(ids: Array(1...30))
        controller.apply(initial, scrollToNewestRevision: 0, jumpTarget: binding)
        collectionView.layoutIfNeeded()
        let newestOffset = -collectionView.contentInset.top

        collectionView.contentOffset.y = newestOffset + 400
        collectionView.layoutIfNeeded()

        let afterSend = try makeItems(ids: Array(1...31), outgoing: [31])
        controller.apply(afterSend, scrollToNewestRevision: 1, jumpTarget: binding)
        // Composer shrinks (reply bar dismissed or multiline draft cleared) while scrolling down.
        controller.setInsets(top: 80, bottom: 20)
        let updatedNewestOffset = -collectionView.contentInset.top

        controller.advanceNewestScroll(at: CACurrentMediaTime() + DiguesHistoryMotion.sendDuration + 0.1)
        #expect(abs(collectionView.contentOffset.y - updatedNewestOffset) <= 2)
    }

    @Test(
        arguments: [
            (0.0, false, false, false, false), (8000.0, true, false, true, false), (100.0, false, true, false, true),
            (2000.0, true, true, false, false),
        ] as [(CGFloat, Bool, Bool, Bool, Bool)])
    func aScrollAsksForThePageEndsItNears(offset: CGFloat, hasOlder: Bool, hasNewer: Bool, older: Bool, newer: Bool) {
        // A 10 000 pt page in a 600 pt viewport: the older end is the bottom of the flipped content.
        let near = ChatHistoryViewController.pageEdges(
            offset: offset, contentHeight: 10_000, height: 600, newestInset: 60, hasOlder: hasOlder, hasNewer: hasNewer)
        #expect(near.older == older)
        #expect(near.newer == newer)
    }

    @Test func aShortPageAsksForBothEnds() {
        let near = ChatHistoryViewController.pageEdges(
            offset: 0, contentHeight: 2000, height: 600, newestInset: 60, hasOlder: true, hasNewer: true)
        #expect(near.older && near.newer)
    }

    /// Older rows arrive and the newest ones are trimmed away, as a page loads while the reader scrolls up. A day apart,
    /// every message has its own date row, which needs no measuring.
    @Test(arguments: [Array(1...200), Array(1...150)], [60, 86_400])
    func aNewPageKeepsTheRowOnScreen(next ids: [Int], spacing: Int) async throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }
        let initial = try makeItems(ids: Array(101...200), spacing: spacing)
        controller.apply(initial, jumpTarget: .constant(nil))
        // Initial apply defers older off-screen rows to `measureLater`; wait for the full page before scrolling up.
        let initialDeadline = ContinuousClock.now + .seconds(10)
        while list.numberOfItems(inSection: 0) < initial.count, ContinuousClock.now < initialDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        list.layoutIfNeeded()
        // Past the newest 50 rows, which the trimmed page drops.
        list.contentOffset.y = list.contentSize.height * 0.7
        list.layoutIfNeeded()
        func visibleRows() -> [String: CGFloat] {
            Dictionary(
                list.visibleCells.compactMap { cell in
                    (cell as? HistoryMessageCell)?.item.map { ($0.id, cell.convert(cell.bounds, to: controller.view).minY) }
                }, uniquingKeysWith: { first, _ in first })
        }
        let before = visibleRows()
        try #require(!before.isEmpty)
        let shown = list.numberOfItems(inSection: 0)
        controller.apply(try makeItems(ids: ids, spacing: spacing), hasNewer: ids.last != 200, jumpTarget: .constant(nil))
        // The page's rows are measured a few per frame before it is applied.
        let deadline = ContinuousClock.now + .seconds(10)
        while list.numberOfItems(inSection: 0) <= shown, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        list.layoutIfNeeded()
        #expect(list.numberOfItems(inSection: 0) > shown)
        let after = visibleRows()
        for (id, top) in before {
            let moved = try #require(after[id])
            #expect(abs(moved - top) < 0.5)
        }
    }

    @Test func insetChangeWhilePinnedKeepsOffsetAtNewest() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }
        controller.apply(try makeItems(ids: Array(1...30)), jumpTarget: .constant(nil))
        list.layoutIfNeeded()
        #expect(abs(list.contentOffset.y - (-list.contentInset.top)) <= 2)

        controller.setInsets(top: 80, bottom: 396)
        #expect(abs(list.contentOffset.y - (-list.contentInset.top)) <= 2)

        controller.setInsets(top: 80, bottom: 60)
        #expect(abs(list.contentOffset.y - (-list.contentInset.top)) <= 2)
    }

    @Test func layoutPassDuringOverscrollDoesNotSnapOffset() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }
        controller.apply(try makeItems(ids: [1, 2]), jumpTarget: .constant(nil))
        list.layoutIfNeeded()

        // Simulate rubber-banding past the top on a short chat and an unrelated parent layout pass.
        let overscrolled = -list.contentInset.top + 80
        list.contentOffset.y = overscrolled
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        #expect(abs(list.contentOffset.y - overscrolled) <= 1)
    }

    @Test func overscrollOnShortChatDoesNotShowNewestButtonOrStickyDate() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }
        controller.apply(try makeItems(ids: [1, 2]), jumpTarget: .constant(nil))
        list.layoutIfNeeded()

        // Pull down past the 40pt threshold on a short chat: the scroll-to-newest button must stay hidden.
        list.contentOffset.y = -list.contentInset.top + 80
        controller.scrollViewDidScroll(list)
        let newestButton = controller.view.subviews.flatMap(\.subviews).compactMap { $0 as? UIButton }.first {
            $0.accessibilityLabel == String(localized: "Scroll to newest message")
        }
        #expect(newestButton == nil)

        // Pull up past the bottom on a short chat so the day row crosses above the nav bar: no sticky date pill.
        list.contentOffset.y = -list.contentInset.top - 500
        controller.scrollViewDidScroll(list)
        let dayCells = list.visibleCells.compactMap { $0 as? HistoryMessageCell }.filter {
            if case .day = $0.item { return true }
            return false
        }
        #expect(!dayCells.isEmpty)
        for cell in dayCells {
            #expect(cell.contentView.alpha == 1)
        }
        let floatingOverlay = controller.view.subviews.first {
            $0 !== list && !$0.isHidden && $0.accessibilityIdentifier != "history.topEdgeBackdrop"
        }
        #expect(floatingOverlay == nil)
    }

    @Test func stateOnlyUpdateDuringOverscrollDoesNotSnapOffset() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }
        let ids = Array(1...20)
        let outgoing = Set(ids)
        let initial = try makeItems(ids: ids, outgoing: outgoing)
        controller.apply(initial, jumpTarget: .constant(nil))
        list.layoutIfNeeded()
        try #require(list.numberOfItems(inSection: 0) == initial.count)
        controller.isUserInteractingOverride = { true }

        // Overscrolling past the newest end (rubber-band) while a delivery tick changes state 26 -> 28.
        let newestOverscroll = -list.contentInset.top - 40
        list.contentOffset.y = newestOverscroll
        let readUpdate = try makeItems(ids: ids, outgoing: outgoing, states: [20: 28])
        controller.apply(readUpdate, jumpTarget: .constant(nil))
        list.layoutIfNeeded()
        #expect(abs(list.contentOffset.y - newestOverscroll) <= 1)

        // Overscrolling past the older end (rubber-band) while another state-only update changes state 26 -> 28.
        let maxOffset = max(-list.contentInset.top, list.contentSize.height - list.bounds.height + list.contentInset.bottom)
        let olderOverscroll = maxOffset + 40
        list.contentOffset.y = olderOverscroll
        let olderUpdate = try makeItems(ids: ids, outgoing: outgoing, states: [20: 28, 1: 28])
        controller.apply(olderUpdate, jumpTarget: .constant(nil))
        list.layoutIfNeeded()
        #expect(abs(list.contentOffset.y - olderOverscroll) <= 1)
    }

    @Test func insertionWhileTouchingAtNewestEndStillFollowsNewest() throws {
        let (window, controller, list) = try makeHostedController()
        defer { window.isHidden = true }
        controller.apply(try makeItems(ids: Array(1...30)), jumpTarget: .constant(nil))
        list.layoutIfNeeded()
        controller.isUserInteractingOverride = { true }

        // A new message arrives while a finger is resting at the newest end: offset stays at newest, showing the new row.
        let beforeOffset = list.contentOffset.y
        controller.apply(try makeItems(ids: Array(1...31)), jumpTarget: .constant(nil))
        list.layoutIfNeeded()
        #expect(abs(list.contentOffset.y - beforeOffset) <= 2)
        let visibleIds = list.visibleCells.compactMap { ($0 as? HistoryMessageCell)?.item?.messageIds }.joined()
        #expect(visibleIds.contains(31))
    }
}
