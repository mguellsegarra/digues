import Chatmail
import Foundation
import Testing

@testable import Digues

struct PeerInfoTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let locale = Locale(identifier: "en_GB")
    // 2026-11-30 12:00 UTC
    private let now = Date(timeIntervalSince1970: 1_796_040_000)

    private func lastSeen(_ secondsAgo: TimeInterval) -> String {
        PeerStatus.lastSeen(Int64(now.timeIntervalSince1970 - secondsAgo), now: now, calendar: calendar, locale: locale)
    }

    @Test func lastSeenWording() {
        #expect(PeerStatus.lastSeen(0, now: now) == "last seen a long time ago")
        #expect(lastSeen(20) == "last seen just now")
        #expect(lastSeen(60) == "last seen 1 minute ago")
        #expect(lastSeen(45 * 60) == "last seen 45 minutes ago")
        #expect(lastSeen(3 * 3600) == "last seen today at 9:00")
        #expect(lastSeen(20 * 3600) == "last seen yesterday at 16:00")
        #expect(lastSeen(5 * 86400).hasPrefix("last seen 25/11/2026"))
    }

    @Test func lastSeenAroundMidnight() {
        // 2026-11-30 00:10 UTC
        let now = self.now - (11 * 3600 + 50 * 60)
        func seen(minutesAgo: Double) -> String {
            PeerStatus.lastSeen(Int64(now.timeIntervalSince1970 - minutesAgo * 60), now: now, calendar: calendar, locale: locale)
        }
        #expect(seen(minutesAgo: 20) == "last seen 20 minutes ago")  // already yesterday, still under an hour
        #expect(seen(minutesAgo: 70) == "last seen yesterday at 23:00")
        #expect(seen(minutesAgo: 25 * 60) == "last seen 28/11/2026")
    }

    @Test func linksKeepOnlyWebURLs() {
        let urls = MessageLinks.webURLs(in: "see https://example.com/a and mailto:x@y.z or www.delta.chat")
        #expect(urls.map(\.host) == ["example.com", "www.delta.chat"])
    }

    @MainActor @Test func aFailedRefreshKeepsTheSharedFilesUntilTheirRemovalIsConfirmed() async throws {
        let core = ProfileFilesCore()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow(isGroup: false)
        try #require(store.media[.files]?.map(\.id) == [7])
        await core.setState(.failedRead)
        await store.loadNow(isGroup: false)
        #expect(store.panes == [.files])
        #expect(store.media[.files]?.map(\.id) == [7])
        await core.setState(.empty)
        await store.loadNow(isGroup: false)
        #expect(store.panes.isEmpty)
    }

    @MainActor @Test func chatPhotoSendsThePathAndNullToRemoveIt() async throws {
        let core = FakeChatCore()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        try await store.setChatPhoto("/tmp/group.jpg")
        try await store.setChatPhoto(nil)
        #expect(core.chatPhotos == [#""/tmp/group.jpg""#, "null"])
    }
}

private actor ProfileFilesCore: CoreClient {
    enum State { case file, failedRead, empty }
    private var state: State = .file
    private let messages = FakeChatCore()

    func setState(_ state: State) { self.state = state }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        if method == "get_chat_media" {
            let listing = state != .empty && params[2] as? String == "File" ? "[7]" : "[]"
            return try JSONDecoder().decode(R.self, from: Data(listing.utf8))
        }
        if method == "get_messages", state == .failedRead { throw CoreError.rpc(code: -1, message: "Read failed") }
        return try await messages.request(method, params, as: R.self)
    }
}
