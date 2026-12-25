import Chatmail
import Foundation
import Testing
import UIKit

@testable import Digues

@MainActor @Suite(.timeLimit(.minutes(1)))
struct ChatSearchTests {
    @Test func theResultListReplacesTheHistoryAndClosingItRestoresTheReadingPosition() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        controller.apply((1...80).map { .service(id: $0, text: "Message \($0)") }, jumpTarget: .constant(nil))
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        list.scrollToItem(at: IndexPath(item: 38, section: 0), at: .centeredVertically, animated: false)
        list.layoutIfNeeded()
        let offset = list.contentOffset
        let visible = Set(list.indexPathsForVisibleItems)
        try #require(!visible.isEmpty)

        controller.setHistoryHidden(true)
        #expect(list.window == nil)
        #expect(
            controller.view.isHidden && controller.view.accessibilityElementsHidden && !controller.view.isUserInteractionEnabled)
        controller.setHistoryHidden(false)
        list.layoutIfNeeded()
        #expect(list.window === window)
        #expect(!controller.view.accessibilityElementsHidden && controller.view.isUserInteractionEnabled)
        #expect(list.contentOffset == offset)
        #expect(Set(list.indexPathsForVisibleItems) == visible)
    }

    @Test func selectingAResultKeepsItCenteredAsTheKeyboardLeaves() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let items: [HistoryItem] = (1...80).map { .service(id: $0, text: "Message \($0)") }
        controller.setInsets(top: 102, bottom: 346)
        controller.apply(items, searchQuery: "message", matchedIds: [40], jumpTarget: .constant(40))
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let cell = try #require(list.cellForItem(at: IndexPath(item: 40, section: 0)))
        func centerError() -> CGFloat {
            let center = list.bounds.midY + (list.contentInset.top - list.contentInset.bottom) / 2
            return abs(cell.frame.midY - center)
        }
        #expect(centerError() < 1)
        controller.setInsets(top: 102, bottom: 142)
        #expect(centerError() < 1)
        controller.setInsets(top: 102, bottom: 68)
        #expect(centerError() < 1)

        let offset = list.contentOffset
        controller.setInsets(top: 102, bottom: 72, keepPosition: true)
        #expect(list.contentOffset == offset)
    }

    @Test func aRefinementKeepsTheSelectedMatchAndLateResultsCannotReplaceIt() async throws {
        let core = FakeChatCore()
        let search = ChatSearch()
        core.setIds([2, 4, 6])
        search.query = "report"
        #expect(await search.resolve(core, accountId: 1, chatId: 10) == 6)
        #expect(search.choose(1) == 4)

        core.hold("search_messages#2")
        search.query = "report d"
        let stale = Task { await search.resolve(core, accountId: 1, chatId: 10) }
        try await core.waitUntilHeld("search_messages#2")
        search.query = "report due"
        core.setIds([4, 8])
        #expect(await search.resolve(core, accountId: 1, chatId: 10) == 4)
        core.setIds([8])
        core.release("search_messages#2")
        #expect(await stale.value == nil)
        #expect(search.ids == [8, 4])
        #expect(search.selected == 4)
        #expect(search.choose(2) == nil)

        core.setIds([1, 5, 12, 16])
        search.query = "report due tomorrow"
        #expect(await search.resolve(core, accountId: 1, chatId: 10) == 5)
    }

    @Test func aVisibleListKeepsItsRowsUntilTheRefinedQueryHasAFullFirstScreen() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...20))
        let search = ChatSearch()
        search.query = "meeting"
        _ = await search.resolve(core, accountId: 1, chatId: 10)
        search.showsList = true
        #expect(!search.listReady)
        await search.loadPage(core, accountId: 1)
        search.listScrollY = 280

        core.setIds(Array(50...69))
        core.hold("get_messages#2")
        search.query = "meeting notes"
        let refinement = Task { await search.resolve(core, accountId: 1, chatId: 10) }
        try await core.waitUntilHeld("get_messages#2")
        #expect(search.listMessages.map(\.id) == Array((1...20).reversed()))
        #expect(search.listScrollY == 280)
        core.release("get_messages#2")
        _ = await refinement.value
        #expect(search.listReady)
        #expect(search.listMessages.map(\.id) == Array((58...69).reversed()))
        #expect(search.listScrollY == 0)
    }

    @Test func choosingAResultKeepsTheListVisibleUntilHistoryShowsThatMessage() async throws {
        let core = FakeChatCore()
        core.setIds([2, 4, 6])
        let search = ChatSearch()
        search.query = "report"
        _ = await search.resolve(core, accountId: 1, chatId: 10)
        search.showsList = true
        let older = try #require(search.choose(2))
        let newer = try #require(search.choose(1))
        search.didShowMessage(older)
        #expect(search.showsList)
        search.didShowMessage(newer)
        #expect(!search.showsList)

        search.showsList = true
        _ = try #require(search.choose(2))
        search.query = "report due"
        search.didShowMessage(older)
        #expect(search.showsList)
    }

    @Test func aChatChangeInvalidatesTheDeletedHitBeforeRefreshingTheVisibleList() async throws {
        let core = FakeChatCore()
        core.setIds([2, 4])
        let search = ChatSearch()
        search.query = "report"
        #expect(await search.resolve(core, accountId: 1, chatId: 10) == 4)
        await search.loadPage(core, accountId: 1)
        core.setIds([2, 6])
        let json = #"{"contextId":1,"event":{"kind":"MsgsChanged","chatId":10,"msgId":0}}"#
        let changed = try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8))
        search.handle(changed, accountId: 1, chatId: 10)
        #expect(search.choose(0) == nil)
        #expect(search.listMessages.map(\.id) == [4, 2])
        #expect(await search.resolve(core, accountId: 1, chatId: 10) == 6)
        #expect(search.ids == [6, 2])
        #expect(search.listMessages.map(\.id) == [6, 2])
    }

    @Test(arguments: [
        (0.0, 1), (3.0, 3), (4.0, 5), (9.0, 7),
    ])
    func dateJumpFindsTheFirstMessageOnOrAfterTheRequestedDay(time: Double, expected: Int) async throws {
        let core = FakeChatCore()
        core.setIds([1, 3, 5, 7])
        let target = try await ChatSearch.firstMessage(
            core, accountId: 1, chatId: 10, onOrAfter: Date(timeIntervalSince1970: time))
        #expect(target == expected)
    }

    @Test func senderOnlySearchShowsTheWarmPrefixBeforeFetchingTheRestOfTheList() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...101))
        let search = ChatSearch()
        search.sender = PeerContact(
            id: 1, displayName: "Me", color: nil, address: "", status: "", profileImage: nil, isBlocked: false, isBot: false,
            lastSeen: 0)
        let newest = try await core.getMessage(accountId: 1, messageId: 101)
        #expect(await search.resolve(core, accountId: 1, chatId: 10, knownMessages: [newest]) == 101)
        #expect(core.calls("search_messages") == 0)
        #expect(search.ids.count == 101)
        #expect(search.listMessages.map(\.id) == [101])
        await search.loadPage(core, accountId: 1)
        #expect(search.listMessages.map(\.id) == Array((61...101).reversed()))
    }

    @Test func aNewMessageDoesNotReadTheWholeChatAgainToFilterBySender() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...500))
        let search = ChatSearch()
        search.sender = PeerContact(
            id: 1, displayName: "Me", color: nil, address: "", status: "", profileImage: nil, isBlocked: false, isBot: false,
            lastSeen: 0)
        #expect(await search.resolve(core, accountId: 1, chatId: 10) == 500)
        #expect(core.calls("get_messages") == 5)

        core.setIds(Array(1...501))
        let json = #"{"contextId":1,"event":{"kind":"IncomingMsg","chatId":10,"msgId":501}}"#
        search.handle(try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8)), accountId: 1, chatId: 10)
        _ = await search.resolve(core, accountId: 1, chatId: 10)
        #expect(search.ids == Array((1...501).reversed()))
        #expect(core.calls("get_messages") == 6)
    }

    @Test func returningToAnAlreadyLoadedResultSupersedesAnOlderPageInFlight() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...500))
        let store = await ChatPreload.load(core, accountId: 1, chatId: 10, including: 70, timeout: .seconds(10))
        #expect(store.messages.first?.id == 50)
        // The initial 100-message page fetched 4 parallel chunks of 25; the next load starts at #5.
        core.hold("get_messages#5")
        store.include(300)
        try await core.waitUntilHeld("get_messages#5")
        store.include(72)
        core.release("get_messages#5")
        await store.loadNow()
        #expect(store.messages.contains { $0.id == 72 })
        #expect(!store.messages.contains { $0.id == 300 })
    }
}
