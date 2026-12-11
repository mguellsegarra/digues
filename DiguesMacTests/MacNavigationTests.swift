import Foundation
import Testing

@testable import Digues

@MainActor
struct MacNavigationTests {
    @Test func switcherOrdersByRecencyThenFindsNamesAndAddresses() {
        let people = [
            SwitchCandidate(destination: .chat(2), name: "Àlex Roca", address: "ar@example.invalid", recent: 30),
            SwitchCandidate(destination: .contact(2), name: "Alex", address: "alex@example.invalid", recent: 10),
            SwitchCandidate(destination: .chat(3), name: "Project", address: "", recent: 80),
        ]
        #expect(SwitchCandidate.ranked(people, query: " ").map(\.destination) == [.chat(3), .chat(2), .contact(2)])
        #expect(SwitchCandidate.ranked(people, query: "alex").map(\.destination) == [.contact(2), .chat(2)])
        #expect(SwitchCandidate.ranked(people, query: "lxrc").map(\.destination) == [.chat(2)])
        #expect(SwitchCandidate.ranked(people, query: "AR@").map(\.destination) == [.chat(2)])
    }

    @Test func dateJumpSelectsOnlyTheFirstMessageOnTheLocalDay() async throws {
        let core = FakeChatCore()
        core.setIds([1, 86_410, 86_415, 259_220])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 3600))
        func first(_ seconds: Double) async throws -> Int? {
            try await ChatSearch.firstMessage(
                core, accountId: 1, chatId: 10,
                onDay: Date(timeIntervalSince1970: seconds), calendar: calendar)
        }
        #expect(try await first(86_390) == 86_410)
        #expect(try await first(172_810) == nil)
        #expect(try await first(500_000) == nil)
    }

    @Test func incomingReactionsRetainTheirOwnProfileAndMessage() async throws {
        struct Events: Decodable, Sendable {
            let count: Int
            init(from decoder: Decoder) throws { count = try decoder.unkeyedContainer().count ?? 0 }
        }
        let source = #"""
            [{"contextId":1,"event":{"kind":"ReactionsChanged","chatId":5,"msgId":7}},
             {"contextId":2,"event":{"kind":"IncomingReaction","chatId":5,"msgId":7}},
             {"contextId":2,"event":{"kind":"IncomingReaction","chatId":5,"msgId":7}},
             {"contextId":1,"event":{"kind":"IncomingReaction","chatId":5,"msgId":8}}]
            """#
        let batch = try JSONDecoder().decode(ReactionEventClient.Batch<Events>.self, from: Data(source.utf8))
        #expect(batch.value.count == 4)
        let activity = ChatActivity()
        for (chat, id) in batch.reactions { activity.add([id], kind: .reaction, in: chat) }
        #expect(activity.take(.reaction, in: .init(account: 1, id: 5)) == 8)
        #expect(activity.take(.reaction, in: .init(account: 2, id: 5)) == 7)
        #expect(activity.take(.reaction, in: .init(account: 2, id: 5)) == nil)
    }

    @Test func seenMessagesAndOpeningTheChatDropActivity() {
        let activity = ChatActivity()
        let chat = ChatActivity.Chat(account: 1, id: 5)
        let other = ChatActivity.Chat(account: 2, id: 5)
        activity.add([7, 8], kind: .reaction, in: chat)
        activity.add([8, 9], kind: .mention, in: chat)
        activity.add([7], kind: .reaction, in: other)
        activity.remove([8], in: chat)
        #expect(activity.ids(.reaction, in: chat) == [7])
        #expect(activity.ids(.mention, in: chat) == [9])
        activity.clear(chat)
        #expect(activity.ids(.reaction, in: chat).isEmpty && activity.ids(.mention, in: chat).isEmpty)
        #expect(activity.ids(.reaction, in: other) == [7])
    }

    @Test func deletedMessagesKeepTheirProfileAndId() throws {
        struct Events: Decodable, Sendable { init(from decoder: Decoder) throws {} }
        let source = #"""
            [{"contextId":2,"event":{"kind":"MsgDeleted","chatId":5,"msgId":12}},
             {"contextId":1,"event":{"kind":"MsgsChanged","chatId":5,"msgId":13}}]
            """#
        let batch = try JSONDecoder().decode(ReactionEventClient.Batch<Events>.self, from: Data(source.utf8))
        #expect(batch.deleted == [WebxdcStore.Key(accountId: 2, messageId: 12)])
    }

    /// The camera changes system defaults from a background thread; the tab bar must not trap on it.
    @Test func theTabBarSurvivesDefaultsChangedOffTheMainThread() async {
        let bar = SidebarTabBar(frame: .zero)
        await Task.detached {
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        }.value
        await Task.yield()
        #expect(bar.onSelect == nil)
    }
}
