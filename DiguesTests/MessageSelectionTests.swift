import Chatmail
import Foundation
import Testing

@testable import Digues

struct MessageSelectionTests {
    private func makeMessage(id: Int, fromId: Int = 1, text: String = "") throws -> ChatMessage {
        let escaped = text.replacingOccurrences(of: "\"", with: "\\\"")
        let data = Data(
            #"""
            {"id":\#(id),"chatId":10,"fromId":\#(fromId),"text":"\#(escaped)","state":26,"timestamp":\#(id),
             "sortTimestamp":\#(id),"receivedTimestamp":0,
             "sender":{"id":\#(fromId),"displayName":"User","address":"u@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """#.utf8)
        return try JSONDecoder().decode(ChatMessage.self, from: data)
    }

    @Test func togglingSingleAndAlbumRows() {
        var selected: Set<Int> = [1]
        MessageSelection.toggle([1], in: &selected)
        #expect(selected.isEmpty)

        MessageSelection.toggle([10, 11, 12], in: &selected)
        #expect(selected == [10, 11, 12])

        // Removing one member leaves a partial album; toggling the row selects all of it first, then deselects all.
        selected.remove(11)
        MessageSelection.toggle([10, 11, 12], in: &selected)
        #expect(selected == [10, 11, 12])
        MessageSelection.toggle([10, 11, 12], in: &selected)
        #expect(selected.isEmpty)

        MessageSelection.set([4, 5], selected: true, in: &selected)
        #expect(selected == [4, 5])
        MessageSelection.set([4], selected: false, in: &selected)
        #expect(selected == [5])
    }

    @Test func orderedMessagesAndDeleteScope() throws {
        let m1 = try makeMessage(id: 1, fromId: 1, text: "First")
        let m2 = try makeMessage(id: 2, fromId: 12, text: "Second")
        let m3 = try makeMessage(id: 3, fromId: 1, text: "Third")

        let ordered = MessageSelection.orderedMessages(ids: [3, 1], in: [m1, m2, m3])
        #expect(ordered.map(\.id) == [1, 3])
    }

    @Test(arguments: [
        (1, 1, false, MessageDeleteScope.everyone),
        (3, 3, false, MessageDeleteScope.everyone),
        (2, 1, false, MessageDeleteScope.mixed),
        // An unloaded id keeps eligibleCount below selectedCount, so the batch is mixed rather than all-everyone.
        (3, 2, false, MessageDeleteScope.mixed),
        (2, 0, false, MessageDeleteScope.me),
        (0, 0, false, MessageDeleteScope.me),
        (1, 1, true, MessageDeleteScope.plain),
        (2, 0, true, MessageDeleteScope.plain),
    ])
    func deleteScopeMatchesSelectionAndChatKind(
        selectedCount: Int, eligibleCount: Int, isPrivateChat: Bool, expected: MessageDeleteScope
    ) {
        #expect(
            MessageSelection.deleteScope(
                selectedCount: selectedCount, eligibleCount: eligibleCount, isPrivateChat: isPrivateChat) == expected)
    }

    @MainActor @Test func copyTextJoinsNonEmptyMessagesInOrder() throws {
        let m1 = try makeMessage(id: 1, text: "Hello")
        let m2 = try makeMessage(id: 2, text: "")
        let m3 = try makeMessage(id: 3, text: "World")

        #expect(MessageSelection.copyText(for: [m1, m2, m3], cleansReceivedLinks: false) == "Hello\n\nWorld")
        #expect(MessageSelection.copyText(for: [m2], cleansReceivedLinks: false) == nil)
        let items = MessageSelection.shareItems(for: [m1, m2, m3], cleansReceivedLinks: false)
        #expect(items.count == 1)
        #expect(items.first as? String == "Hello\n\nWorld")
        #expect(MessageSelection.shareItems(for: [m2], cleansReceivedLinks: false).isEmpty)
    }
}
