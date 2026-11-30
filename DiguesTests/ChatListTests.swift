import Foundation
import Chatmail
import Testing
@testable import Digues

@MainActor
struct ChatListTests {
    private func chat(_ id: Int, pinned: Bool) throws -> ChatListStore.Row {
        let json = """
        {"id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single","summaryText1":"","summaryText2":"",
         "summaryStatus":0,"freshMessageCounter":0,"isGroup":false,"isDeviceTalk":false,"isSelfTalk":false,
         "isArchived":false,"isPinned":\(pinned),"isMuted":false,"isContactRequest":false}
        """
        return .chat(try JSONDecoder().decode(ChatListItem.self, from: Data(json.utf8)))
    }

    @Test func fullWidthSeparators() throws {
        let rows: [ChatListStore.Row] = [.archive(unread: 0, names: []), try chat(1, pinned: true),
                                         try chat(2, pinned: true), try chat(3, pinned: false), try chat(4, pinned: false)]
        let full = rows.indices.map { ChatListContent.fullWidthSeparator(rows: rows, index: $0) }
        // Archive row, last pinned chat and the last row; inset everywhere else.
        #expect(full == [true, false, true, false, true])
    }

    @Test func dateFormatTodayWeekYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_GB")
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        func format(daysAgo: Int) -> String {
            ChatListDate.format(calendar.date(byAdding: .day, value: -daysAgo, to: now)!, now: now, calendar: calendar, locale: locale)
        }
        #expect(format(daysAgo: 0) == "12:00")
        #expect(format(daysAgo: 1) == "Sun")
        #expect(format(daysAgo: 30) == "31/10")
        #expect(format(daysAgo: 400) == "26/10/25")
    }

    @Test func contactStatus() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ContactStatus.text(lastSeen: 0, now: now) == nil)
        #expect(ContactStatus.text(lastSeen: 1_800_000_000 - 30, now: now) == "last seen just now")
        #expect(ContactStatus.text(lastSeen: 1_800_000_000 - 120, now: now) == "last seen 2 minutes ago")
    }
}
