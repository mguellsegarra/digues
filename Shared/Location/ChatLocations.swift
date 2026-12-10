import Chatmail
import CoreLocation
import Foundation

/// The points core keeps for one chat: recent live tracks per contact, and the place bound to each location message.
@MainActor @Observable
final class ChatLocations {
    let accountId: Int
    let chatId: Int
    /// Live points of the last day, newest first.
    private(set) var recent: [Location] = []
    /// Places bound to messages, loaded as their rows appear. A failed read stays absent and is tried again.
    private(set) var places: [Int: Location] = [:]
    private let client: any CoreClient
    private let reloader = Coalescer()
    private var loadingPlaces: [Int: Task<Void, Never>] = [:]

    /// A live session reads as over once its sender has been silent this long.
    // shortcut: core tells peers nothing when a stream stops early, so it reads live up to this long after; upgrade if
    // core adds a stop message.
    static let staleAfter: TimeInterval = 15 * 60
    private static let window: TimeInterval = 24 * 3600

    init(client: any CoreClient, accountId: Int, chatId: Int) {
        self.client = client
        self.accountId = accountId
        self.chatId = chatId
    }

    @discardableResult
    func reload() -> Task<Void, Never> {
        reloader.run { [weak self] in
            guard let self else { return }
            let since = Int64(Date.now.timeIntervalSince1970 - Self.window)
            // A failed read keeps what was shown.
            guard
                let points = try? await client.getLocations(accountId: accountId, chatId: chatId, contactId: nil, from: since)
            else { return }
            recent = points.filter { !$0.isIndependent && CLLocationCoordinate2DIsValid($0.coordinate) }.sorted {
                $0.timestamp > $1.timestamp
            }
        }
    }

    func handle(_ event: CoreEvent) {
        if (event.kind == .locationChanged && event.contextId == accountId) || event.kind == .overflow { reload() }
    }

    /// Newest live point of `contactId` sent after `start` (a session's opening message).
    func latest(contactId: Int, since start: Int64) -> Location? {
        recent.first { $0.contactId == contactId && $0.timestamp >= start }
    }

    /// Points of the session, oldest first, for the track on the map.
    func track(contactId: Int, since start: Int64) -> [Location] {
        recent.filter { $0.contactId == contactId && $0.timestamp >= start }.reversed()
    }

    /// Latest point per contact still within `staleAfter`; this device's own only while `sharing`, since its
    /// points stay fresh for a while after it stops.
    func live(sharing: Bool, now: Date = .now) -> [Location] {
        var seen: Set<Int> = []
        return recent.filter { point in
            (sharing || point.contactId != 1)
                && now.timeIntervalSince1970 - Double(point.timestamp) < Self.staleAfter && seen.insert(point.contactId).inserted
        }
    }

    func point(for message: ChatMessage) -> Location? {
        message.isLiveLocationStart ? latest(contactId: message.fromId, since: message.timestamp - 60) : places[message.id]
    }

    /// Keep a focused session on the map even after its sender stopped sharing.
    func people(focusing message: ChatMessage?, sharing: Bool, now: Date = .now) -> [Location] {
        var points = live(sharing: sharing, now: now)
        if let message, message.isLiveLocationStart,
            !points.contains(where: { $0.contactId == message.fromId }),
            let last = latest(contactId: message.fromId, since: message.timestamp - 60)
        {
            points.append(last)
        }
        return points
    }

    static func sessionStart(of contactId: Int, focusing message: ChatMessage?, messages: [ChatMessage]) -> Int64 {
        if let message, message.isLiveLocationStart, message.fromId == contactId { return message.timestamp - 60 }
        return messages.last { $0.isLiveLocationStart && $0.fromId == contactId }.map { $0.timestamp - 60 } ?? 0
    }

    /// Loads the place bound to a location message; a row calls it from its task and reads `places`.
    func loadPlace(of message: ChatMessage) async {
        guard places[message.id] == nil else { return }
        if let loading = loadingPlaces[message.id] { await loading.value; return }
        let task = Task {
            defer { loadingPlaces[message.id] = nil }
            // Core stamps the place when the message is sent; a day either side covers clock skew.
            let points = try? await client.getLocations(
                accountId: accountId, chatId: chatId, contactId: message.fromId,
                from: message.timestamp - 86_400, to: message.timestamp + 86_400)
            if let place = points?.first(where: { $0.msgId == message.id && CLLocationCoordinate2DIsValid($0.coordinate) }) {
                places[message.id] = place
            }
        }
        loadingPlaces[message.id] = task
        await task.value
    }
}

extension Location {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    var formattedCoordinates: String {
        latitude.formatted(.number.precision(.fractionLength(5))) + ", "
            + longitude.formatted(.number.precision(.fractionLength(5)))
    }
}
