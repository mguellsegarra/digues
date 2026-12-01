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
}
