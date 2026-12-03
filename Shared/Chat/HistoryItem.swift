import Chatmail
import Foundation

/// Text available from core when a message cannot include its sender record.
struct RecoveredMessage: Equatable, Identifiable {
    let id: Int
    let text: String
    let author: String?
    let outgoing: Bool
}

/// One row of the chat history, with the bubble merge rules already applied.
enum HistoryItem: Identifiable, Equatable {
    case day(Date, firstMessageId: Int)
    case service(id: Int, text: String)
    case recovered(RecoveredMessage)
    /// `key` is the id the row was first shown with: a sent message keeps its pending row's id, so its cell stays.
    case message(ChatMessage, position: BubbleMergePosition, showsName: Bool, showsAvatar: Bool, groupColumn: Bool, key: Int)

    var id: String {
        switch self {
        // Core keeps send order, so the same day can appear twice; key by the message that opens the run.
        case .day(_, let firstMessageId): "day-\(firstMessageId)"
        case .service(let id, _): "msg-\(id)"
        case .recovered(let message): "msg-\(message.id)"
        case .message(_, _, _, _, _, let key): "msg-\(key)"
        }
    }

    var messageId: Int? {
        switch self {
        case .day: nil
        case .service(let id, _): id
        case .recovered(let message): message.id
        case .message(let message, _, _, _, _, _): message.id
        }
    }

    static func dateLabel(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Today")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return String(localized: "Yesterday")
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.month(.wide).day())
        }
        return date.formatted(.dateTime.month(.wide).day().year())
    }

    static func build(
        _ messages: [ChatMessage], isGroup: Bool, rowKeys: [Int: Int] = [:],
        calendar: Calendar = .current
    ) -> [HistoryItem] {
        var items: [HistoryItem] = []
        for (index, message) in messages.enumerated() {
            let day = message.sortDate
            if index == 0 || !calendar.isDate(messages[index - 1].sortDate, inSameDayAs: day) {
                items.append(.day(calendar.startOfDay(for: day), firstMessageId: rowKeys[message.id] ?? message.id))
            }
            if message.isInfo && !message.isLiveLocationStart {
                items.append(.service(id: message.id, text: message.text))
                continue
            }
            let above = index > 0 && merges(messages[index - 1], message, calendar)
            let below = index + 1 < messages.count && merges(message, messages[index + 1], calendar)
            let incomingGroup = isGroup && !message.isOutgoing
            items.append(
                .message(
                    message, position: .from(hasMergedAbove: above, hasMergedBelow: below),
                    showsName: incomingGroup && !above, showsAvatar: incomingGroup && !below,
                    groupColumn: incomingGroup, key: rowKeys[message.id] ?? message.id))
        }
        return items
    }

    /// Same sender, same day, both regular messages, and within a 10-minute window.
    private static func merges(_ a: ChatMessage, _ b: ChatMessage, _ calendar: Calendar) -> Bool {
        !a.isInfo && !b.isInfo && a.fromId == b.fromId && calendar.isDate(a.sortDate, inSameDayAs: b.sortDate)
            && abs(b.date.timeIntervalSince(a.date)) < DiguesMetrics.Bubble.mergeTimeWindow
    }
}

extension ChatMessage {
    /// Messages the full-screen viewer pages through.
    var isViewerMedia: Bool { ["Image", "Gif", "Video"].contains(viewType) && file != nil }
    var date: Date { Date(timeIntervalSince1970: Double(timestamp)) }
    /// Groups messages by day in the order core sorts them.
    var sortDate: Date { Date(timeIntervalSince1970: Double(sortTimestamp)) }
    /// Opens a live location session; drawn as its map bubble, not as a service line.
    var isLiveLocationStart: Bool { systemMessageType == "LocationStreamingEnabled" }
    /// A place sent as a message, or a live location session.
    var isLocation: Bool { isLiveLocationStart || (viewType == "Text" && hasLocation == true) }
}
