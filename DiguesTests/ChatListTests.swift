import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor
struct ChatListTests {
    private func chat(_ id: Int, pinned: Bool, updated: Int = 0, fresh: Int = 0) throws -> ChatListStore.Row {
        let json = """
            {"id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single","summaryText1":"","summaryText2":"",
             "summaryStatus":0,"freshMessageCounter":\(fresh),"lastUpdated":\(updated),"isGroup":false,"isDeviceTalk":false,"isSelfTalk":false,
             "isArchived":false,"isPinned":\(pinned),"isMuted":false,"isContactRequest":false}
            """
        return .chat(try JSONDecoder().decode(ChatListItem.self, from: Data(json.utf8)))
    }

    @Test func fullWidthSeparators() throws {
        let rows: [ChatListStore.Row] = [
            .archive(unread: 0, names: []), try chat(1, pinned: true),
            try chat(2, pinned: true), try chat(3, pinned: false), try chat(4, pinned: false),
        ]
        let full = rows.indices.map { ChatListContent.fullWidthSeparator(rows: rows, index: $0) }
        // Archive row, last pinned chat and the last row; inset everywhere else.
        #expect(full == [true, false, true, false, true])
    }

    @Test func hiddenArchiveIsRememberedPerProfile() {
        let key = ChatListStore.archiveHiddenKey(-7)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        ChatListStore(client: ListCore(ids: [], failing: 0), accountId: -7).archiveHidden = true
        #expect(ChatListStore(client: ListCore(ids: [], failing: 0), accountId: -7).archiveHidden)
        #expect(!ChatListStore(client: ListCore(ids: [], failing: 0), accountId: -8).archiveHidden)
    }

    @Test func archivingUpdatesArchiveRowInPlace() throws {
        let old = try chat(9, pinned: false, updated: 5).chat!
        let rows = [
            ChatListStore.Row.archive(unread: 2, names: ["c9"]), try chat(1, pinned: false, updated: 10, fresh: 3),
            try chat(2, pinned: false, updated: 1),
        ]
        let archived = ChatListStore.removing(1, from: rows, archivedTop: [old], archiving: true)
        // Newest archived chat first; the unread count stays (core marks the chat noticed).
        #expect(archived.rows == [.archive(unread: 2, names: ["c1", "c9"]), try chat(2, pinned: false, updated: 1)])
        #expect(archived.archivedTop.map(\.id) == [1, 9])

        let first = ChatListStore.removing(2, from: Array(rows.dropFirst()), archivedTop: [], archiving: true)
        #expect(first.rows.first == .archive(unread: 0, names: ["c2"]))
        let deleted = ChatListStore.removing(2, from: rows, archivedTop: [old], archiving: false)
        #expect(deleted.rows == Array(rows.prefix(2)))
    }

    @Test func dateFormatTodayWeekYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_GB")
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        func format(daysAgo: Int) -> String {
            ChatListDate.format(
                calendar.date(byAdding: .day, value: -daysAgo, to: now)!, now: now, calendar: calendar, locale: locale)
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

    @Test func contactStatusAroundMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 0, minute: 10))!
        func status(minutesAgo: Int) -> String? {
            ContactStatus.text(
                lastSeen: Int64(now.timeIntervalSince1970) - Int64(minutesAgo * 60), now: now,
                calendar: calendar, locale: Locale(identifier: "en_GB"))
        }
        #expect(status(minutesAgo: 20) == "last seen 20 minutes ago")
        #expect(status(minutesAgo: 70) == "last seen yesterday at 23:00")
        #expect(status(minutesAgo: 25 * 60) == "last seen 28/11/2026")
    }

    @Test(.timeLimit(.minutes(1))) func aBatchHidesItsChatsAndRestoresOnlyWhatCoreKept() async throws {
        let store = ChatListStore(client: ListCore(ids: [1, 2, 3], failing: 2), accountId: 1)
        await store.load()
        store.delete([1, 2])
        #expect(store.rows.map(\.id) == ["chat-3"])
        await store.load()  // core still lists both: they stay hidden
        #expect(store.rows.map(\.id) == ["chat-3"])
        while store.rows.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.rows.map(\.id) == ["chat-2", "chat-3"])
    }
}

/// Core double for the list: deletes every chat but `failing`.
private actor ListCore: CoreClient {
    private var ids: [Int]
    private let failing: Int

    init(ids: [Int], failing: Int) {
        self.ids = ids
        self.failing = failing
    }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable],
        as: R.Type
    ) async throws -> R {
        let json: String
        switch method {
        case "get_chatlist_entries":
            json = "\(ids)"
        case "get_chatlist_items_by_entries":
            json =
                "{"
                + ids.map { id in
                    """
                    "\(id)":{"kind":"ChatListItem","id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single",\
                    "summaryText1":"","summaryText2":"","summaryStatus":0,"freshMessageCounter":0,"lastUpdated":0,"isGroup":false,\
                    "isDeviceTalk":false,"isSelfTalk":false,"isArchived":false,"isPinned":false,"isMuted":false,"isContactRequest":false}
                    """
                }.joined(separator: ",") + "}"
        case "delete_chat":
            try await Task.sleep(for: .milliseconds(50))  // the test reloads meanwhile
            let id = params[1] as? Int ?? -1
            guard id != failing else { throw CoreError.rpc(code: -1, message: "kept") }
            ids.removeAll { $0 == id }
            json = "null"
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}
