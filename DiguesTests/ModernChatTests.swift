import Chatmail
import Foundation
import Testing

@testable import Digues

struct ModernChatTests {
    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func makeMessage(
        _ id: Int,
        from: Int = 1,
        at timestamp: Int64,
        state: Int = 28,
        isEdited: Bool = false,
        hasReaction: Bool = false
    ) throws -> ChatMessage {
        let reactions = hasReaction ? #","reactions":{"reactions":[{"emoji":"👍","count":1,"isFromSelf":false}]}"# : ""
        let edited = isEdited ? #","isEdited":true"# : ""
        let json = """
            {"id":\(id),"chatId":10,"fromId":\(from),"text":"m\(id)","state":\(state),"timestamp":\(timestamp),
             "sortTimestamp":\(timestamp),"receivedTimestamp":\(timestamp),
             "sender":{"id":\(from),"displayName":"Sender","address":"s@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"\(edited)\(reactions)}
            """
        return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
    }

    private func burstMeta(_ items: [HistoryItem]) -> [(id: Int, burstPosition: BubbleMergePosition, hidesFooter: Bool)] {
        items.compactMap { item in
            guard case .message(let msg, _, _, _, _, _, _, let burstPosition, let hidesBurstFooter) = item else {
                return nil
            }
            return (msg.id, burstPosition, hidesBurstFooter)
        }
    }

    private func timestamp(year: Int = 2026, month: Int = 6, day: Int = 15, hour: Int, minute: Int, second: Int) throws
        -> Int64
    {
        let date = try #require(
            Self.utcCalendar.date(
                from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)))
        return Int64(date.timeIntervalSince1970)
    }

    @Test(arguments: BubbleMergePosition.allCases)
    func classicAlwaysShowsInlineTimestamp(position: BubbleMergePosition) {
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: false,
                mergePosition: position,
                isFailed: false,
                isPending: false,
                isEdited: false
            )
        )
    }

    @Test(arguments: BubbleMergePosition.allCases)
    func modernShowsInlineTimestampOnlyOnLastOrStandaloneInBurst(position: BubbleMergePosition) {
        let expected = position == .last || position == .standalone
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: false,
                isPending: false,
                isEdited: false
            ) == expected
        )
    }

    @Test(arguments: [BubbleMergePosition.first, .middle])
    func modernShowsInlineTimestampForFailedPendingOrEditedMessages(position: BubbleMergePosition) {
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: true,
                isPending: false,
                isEdited: false
            )
        )
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: false,
                isPending: true,
                isEdited: false
            )
        )
        #expect(
            MessageRow.shouldShowInlineTimestamp(
                modern: true,
                mergePosition: position,
                isFailed: false,
                isPending: false,
                isEdited: true
            )
        )
    }

    @Test
    func modernAppearanceUsesModernBubbleRadius() {
        var appearance = MessageAppearance(textSize: nil, cornerRadius: 12)
        #expect(appearance.resolvedCornerRadius == 12)

        appearance.modern = true
        #expect(appearance.resolvedCornerRadius == 18)
    }

    @Test
    func burstClustersWithinThreeMinutesOnly() throws {
        let t0 = try timestamp(hour: 12, minute: 0, second: 0)
        let items = HistoryItem.build(
            [
                try makeMessage(1, at: t0),
                try makeMessage(2, at: t0 + 120),
                try makeMessage(3, at: t0 + 120 + 240),
            ],
            isGroup: false,
            calendar: Self.utcCalendar
        )
        #expect(burstMeta(items).map(\.burstPosition) == [.first, .last, .standalone])
    }

    @Test
    func reactionsOnEarlierMessageBreakBurstCluster() throws {
        let t0 = try timestamp(hour: 12, minute: 0, second: 0)
        let items = HistoryItem.build(
            [
                try makeMessage(1, at: t0, hasReaction: true),
                try makeMessage(2, at: t0 + 10),
                try makeMessage(3, at: t0 + 20),
            ],
            isGroup: false,
            calendar: Self.utcCalendar
        )
        let meta = burstMeta(items)
        #expect(meta.map(\.burstPosition) == [.standalone, .first, .last])
        #expect(meta.map(\.hidesFooter) == [false, true, false])
    }

    @Test
    func sameMinuteAndSameStatusHidesFooterOnEarlierMessage() throws {
        let t1 = try timestamp(hour: 12, minute: 1, second: 10)
        let t2 = try timestamp(hour: 12, minute: 1, second: 45)
        let items = HistoryItem.build(
            [
                try makeMessage(1, at: t1, state: 28),
                try makeMessage(2, at: t2, state: 28),
            ],
            isGroup: false,
            calendar: Self.utcCalendar
        )
        let meta = burstMeta(items)
        #expect(meta.map(\.burstPosition) == [.first, .last])
        #expect(meta.map(\.hidesFooter) == [true, false])
    }

    @Test
    func differentMinuteShowsFooterEvenWithinBurstWindow() throws {
        let t1 = try timestamp(hour: 12, minute: 1, second: 50)
        let t2 = try timestamp(hour: 12, minute: 2, second: 10)
        let items = HistoryItem.build(
            [
                try makeMessage(1, at: t1, state: 28),
                try makeMessage(2, at: t2, state: 28),
            ],
            isGroup: false,
            calendar: Self.utcCalendar
        )
        let meta = burstMeta(items)
        #expect(meta.map(\.burstPosition) == [.first, .last])
        #expect(meta.map(\.hidesFooter) == [false, false])
    }

    @Test
    func differentDeliveryStatusShowsFooterInSameMinute() throws {
        let t1 = try timestamp(hour: 12, minute: 1, second: 10)
        let t2 = try timestamp(hour: 12, minute: 1, second: 40)
        let items = HistoryItem.build(
            [
                try makeMessage(1, at: t1, state: 28),
                try makeMessage(2, at: t2, state: 26),
            ],
            isGroup: false,
            calendar: Self.utcCalendar
        )
        let meta = burstMeta(items)
        #expect(meta.map(\.burstPosition) == [.first, .last])
        #expect(meta.map(\.hidesFooter) == [false, false])
    }

    @Test
    func editedMessageAlwaysShowsFooter() throws {
        let t1 = try timestamp(hour: 12, minute: 1, second: 10)
        let t2 = try timestamp(hour: 12, minute: 1, second: 40)
        let items = HistoryItem.build(
            [
                try makeMessage(1, at: t1, state: 28, isEdited: true),
                try makeMessage(2, at: t2, state: 28),
            ],
            isGroup: false,
            calendar: Self.utcCalendar
        )
        let meta = burstMeta(items)
        #expect(meta.map(\.burstPosition) == [.first, .last])
        #expect(meta.map(\.hidesFooter) == [false, false])
    }

    @Test
    func needsRelayoutDetectsBurstFooterAndPositionChanges() throws {
        let t1 = try timestamp(hour: 12, minute: 1, second: 10)
        let t2 = try timestamp(hour: 12, minute: 1, second: 30)
        let m1 = try makeMessage(1, at: t1, state: 26)
        let m2Sending = try makeMessage(2, at: t2, state: 20)
        let m2Delivered = try makeMessage(2, at: t2, state: 26)

        let before = HistoryItem.build([m1, m2Sending], isGroup: false, calendar: Self.utcCalendar)[1]
        let after = HistoryItem.build([m1, m2Delivered], isGroup: false, calendar: Self.utcCalendar)[1]
        #expect(HistoryItem.needsRelayout(from: before, to: after))
    }
}

struct ModernChatChromeTests {
    typealias Chrome = ModernLayout.ChatChrome

    @Test
    func legacyLayoutWithoutChatDecodesToDefaults() throws {
        let json = #"{"leading":"profile","bottom":"tabs","tabs":["chats","contacts"],"folders":"pills"}"#
        let layout = try JSONDecoder().decode(ModernLayout.self, from: Data(json.utf8))
        #expect(layout.chat == Chrome())
    }

    @Test
    func normalizedRemovesDuplicatesKeepingOrder() {
        let chrome = Chrome(actions: [.search, .audioCall, .search, .mute, .audioCall]).normalized()
        #expect(chrome.actions == [.search, .audioCall, .mute])
    }

    @Test(arguments: [(Chrome.HeaderStyle.capsule, 2), (.centered, 2), (.classic, 1)])
    func maxActionsDependsOnStyle(style: Chrome.HeaderStyle, expected: Int) {
        #expect(Chrome.maxActions(for: style) == expected)
    }

    @Test
    func resolvedActionsFollowChatCapabilities() {
        let all: [Chrome.HeaderAction] = [.audioCall, .videoCall, .search, .mute]
        let capsule = Chrome(actions: all)
        #expect(capsule.resolvedActions(canCall: true, canSearch: true, canMute: true) == [.audioCall, .videoCall])
        #expect(capsule.resolvedActions(canCall: false, canSearch: true, canMute: true) == [.search, .mute])
        #expect(capsule.resolvedActions(canCall: false, canSearch: true, canMute: false) == [.search])
        #expect(capsule.resolvedActions(canCall: false, canSearch: false, canMute: false).isEmpty)
        let classic = Chrome(header: .classic, actions: all)
        #expect(classic.resolvedActions(canCall: true, canSearch: true, canMute: true) == [.audioCall])
        #expect(classic.resolvedActions(canCall: false, canSearch: true, canMute: true) == [.search])
    }

    @Test
    func decodingIgnoresUnknownValues() throws {
        let json = #"{"header":"floating","actions":["search","hologram","search","mute"],"camera":"yes","stickers":false}"#
        let chrome = try JSONDecoder().decode(Chrome.self, from: Data(json.utf8))
        #expect(chrome.header == .capsule)
        #expect(chrome.actions == [.search, .mute])
        #expect(chrome.camera)
        #expect(!chrome.stickers)
        #expect(chrome.voiceNote)
    }
}
