import AppKit
import Chatmail
import MapKit
import Testing

@testable import Digues

private actor LocationCore: CoreClient {
    let places: [Location]
    var streams: [[Int]] = []

    init(places: [Location] = []) { self.places = places }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        switch method {
        case "get_locations":
            return try #require(places as? R)
        case "send_locations_to_chat":
            streams.append(try #require(params as? [Int]))
            return try JSONDecoder().decode(R.self, from: Data("null".utf8))
        default: throw URLError(.unsupportedURL)
        }
    }
}

@MainActor @Suite
struct ChatLocationTests {
    private func point(_ id: Int, sender: Int, time: Int, independent: Bool = false) throws -> Location {
        let data: [String: Any] = [
            "locationId": id, "isIndependent": independent, "latitude": 41.3911, "longitude": 2.1807, "accuracy": 10,
            "timestamp": time, "contactId": sender, "msgId": independent ? 45 : 0, "chatId": 10,
        ]
        return try JSONDecoder().decode(Location.self, from: JSONSerialization.data(withJSONObject: data))
    }

    @Test func mapKeepsTheFocusedTrackAfterExpiryAndSeparatesMessagePlaces() async throws {
        let now = Int(Date.now.timeIntervalSince1970)
        let old = try point(1, sender: 12, time: now - 2400)
        let end = try point(2, sender: 12, time: now - 1800)
        let active = try point(3, sender: 13, time: now - 5)
        let own = try point(4, sender: 1, time: now - 4)
        let place = try point(5, sender: 12, time: now, independent: true)
        let locations = ChatLocations(client: LocationCore(places: [old, end, active, own, place]), accountId: 1, chatId: 10)
        await locations.reload().value
        let live = try ChatHistoryFixture.message(
            44, from: 12,
            fields: [
                "systemMessageType": "LocationStreamingEnabled", "timestamp": now - 2100,
            ])
        #expect(locations.people(focusing: live, sharing: false) == [active, end])
        let start = ChatLocations.sessionStart(of: 12, focusing: live, messages: [])
        #expect(locations.track(contactId: 12, since: start) == [end])
        let message = try ChatHistoryFixture.message(45, from: 12, fields: ["hasLocation": true, "timestamp": now])
        await locations.loadPlace(of: message)
        #expect(locations.point(for: message) == place)
        #expect(locations.point(for: live) == end)
    }

    @Test func sentPlaceHasAMapActionAndItsOwnPin() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try CoreSession(directory: directory)
        let client = session.client, account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "user@example.invalid"], as: CoreNull.self)
        let chat = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ChatStore(
            client: client, accountId: account, chatId: chat, linkPreviewDefaults: defaults, draftDirectory: directory)
        #expect(await store.sendLocation(latitude: 41.3911, longitude: 2.1807))
        let ids = try await client.getMessageIds(accountId: account, chatId: chat)
        let message = try await client.getMessage(accountId: account, messageId: #require(ids.last))
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: message.id)
        let row = ChatRowLayout(entry: .item(item), width: 256, style: ChatRowStyle(), options: ChatRowOptions())
        let card = try #require(row.locationCard)
        #expect(
            row.targets.contains { target in
                if case .location = target.action { return target.rect == card.rect }
                return false
            })
        let locations = ChatLocations(client: client, accountId: account, chatId: chat)
        await locations.loadPlace(of: message)
        let place = try #require(locations.point(for: message))
        #expect(abs(place.latitude - 41.3911) < 0.00001 && abs(place.longitude - 2.1807) < 0.00001)
        let sheet = ChatLocationMapController(locations: locations, focus: message, store: store)
        let map = try #require(sheet.view.subviews.compactMap { $0 as? MKMapView }.first)
        #expect(map.annotations.contains { abs($0.coordinate.latitude - place.latitude) < 0.00001 })
    }

    @Test func stoppingOneProfileLeavesTheOtherProfilesShareIntact() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sharing = LocationSharing(defaults: defaults, followsGPS: false)
        let core = LocationCore()
        await sharing.attach(core)
        try await sharing.start(accountId: 1, chatId: 10, for: 900)
        try await sharing.start(accountId: 2, chatId: 10, for: 3600)
        try await sharing.stop(accountId: 1, chatId: 10)
        let restored = LocationSharing(defaults: defaults, followsGPS: false)
        #expect(restored.until(accountId: 1, chatId: 10) == nil)
        #expect(restored.until(accountId: 2, chatId: 10) != nil)
        #expect(await core.streams == [[1, 10, 900], [2, 10, 3600], [1, 10, 0]])
        sharing.forget(accountId: 2)
    }
}
