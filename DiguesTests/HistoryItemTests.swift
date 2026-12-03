import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor
struct HistoryItemTests {
    private func message(
        _ id: Int, from: Int = 12, at seconds: Int64, sort: Int64? = nil, info: Bool = false, system: String = "Unknown"
    ) throws -> ChatMessage {
        let json = """
            {"id":\(id),"chatId":10,"fromId":\(from),"text":"m\(id)","state":10,"timestamp":\(seconds),
             "sortTimestamp":\(sort ?? seconds),"receivedTimestamp":\(seconds),
             "sender":{"id":\(from),"displayName":"Laia","address":"laia@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":\(info),"systemMessageType":"\(system)"}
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
            if case .message(_, let position, _, _, _, _) = item { position } else { nil }
        }
        #expect(positions == [.first, .last, .standalone])
    }

    @Test func liveLocationStartIsAMapBubbleNotAServiceLine() throws {
        let t: Int64 = 1_795_000_000
        let items = HistoryItem.build(
            [
                try message(1, at: t, info: true, system: "LocationStreamingEnabled"),
                try message(2, at: t, info: true, system: "EphemeralTimerChanged"),
            ],
            isGroup: false)
        guard case .message(let live, _, _, _, _, _) = items[1] else {
            Issue.record("live location start became \(items[1])")
            return
        }
        #expect(BubbleContentKind(live) == .location)
        #expect(items[2] == .service(id: 2, text: "m2"))
    }
}
