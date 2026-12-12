import Chatmail
import Foundation
import Testing

@testable import Digues

struct MessageStatusLineTests {
    private static let now = Date(timeIntervalSince1970: 1_796_000_000)  // 2026-11-30 00:53 UTC
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func message(from: Int = 1, state: Int, received: Int64 = 0, info: Bool = false) throws -> ChatMessage {
        let json = """
            {"id":7,"chatId":10,"fromId":\(from),"text":"hi","state":\(state),"timestamp":1795990000,
             "sortTimestamp":1795990000,"receivedTimestamp":\(received),
             "sender":{"id":\(from),"displayName":"Laia","address":"laia@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":\(info),"systemMessageType":"Unknown"}
            """
        return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }

    private func line(
        _ message: ChatMessage, group: Bool = false, receipts: [MessageReadReceipt] = [], readCount: Int? = nil
    ) -> (kind: MessageStatusLine.Kind, text: String)? {
        MessageStatusLine.make(
            message, isGroup: group, receipts: receipts, readCount: readCount, now: Self.now, calendar: Self.calendar,
            locale: Locale(identifier: "en_GB"))
    }

    @Test(arguments: [(18, MessageStatusLine.Kind.sending), (20, .sending), (24, .failed), (26, .sent), (28, .read)])
    func outgoingStates(state: Int, kind: MessageStatusLine.Kind) throws {
        #expect(line(try message(state: state))?.kind == kind)
    }

    @Test func infoMessagesHaveNoRow() throws {
        #expect(line(try message(from: 2, state: 10, info: true)) == nil)
    }

    @Test func oneToOneReadShowsTheLatestReceiptDay() throws {
        let today = line(try message(state: 28), receipts: [.init(contactId: 5, timestamp: 1_795_999_000)])
        #expect(today?.text == "Read today at 00:36")
        let yesterday = line(try message(state: 28), receipts: [.init(contactId: 5, timestamp: 1_795_950_000)])
        #expect(yesterday?.text == "Read yesterday at 11:00")
        #expect(line(try message(state: 28))?.text == MessageDeliveryStatus.read.label)
    }

    @Test func groupReadCountsReaders() throws {
        let receipts: [MessageReadReceipt] = [.init(contactId: 5, timestamp: 1), .init(contactId: 6, timestamp: 2)]
        #expect(line(try message(state: 28), group: true, receipts: receipts)?.text == "Read by 2 people")
    }

    @Test func groupAndChannelUseExplicitReadCount() throws {
        #expect(line(try message(state: 28), group: true, readCount: 5)?.text == "Read by 5 people")
        let channelDelivered = line(try message(state: 26), group: true, readCount: 3)
        #expect(channelDelivered?.kind == .read && channelDelivered?.text == "Read by 3 people")
        #expect(line(try message(state: 26), group: true, readCount: 0)?.kind == .sent)
    }

    @Test func incomingUsesTheReceivedTimeOrFallsBackToTheSentTime() throws {
        #expect(line(try message(from: 2, state: 13, received: 1_795_999_000))?.text == "Received today at 00:36")
        #expect(line(try message(from: 2, state: 13))?.text == "Received yesterday at 22:06")
    }
}
