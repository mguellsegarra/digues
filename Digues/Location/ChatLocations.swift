import Chatmail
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
    private var loadingPlaces: Set<Int> = []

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

    func reload() {
        reloader.run { [weak self] in
            guard let self else { return }
            let since = Int64(Date.now.timeIntervalSince1970 - Self.window)
            // A failed read keeps what was shown.
            guard
                let points = try? await client.getLocations(accountId: accountId, chatId: chatId, contactId: nil, from: since)
            else { return }
            recent = points.filter { !$0.isIndependent }.sorted { $0.timestamp > $1.timestamp }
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

    /// Loads the place bound to a location message; a row calls it from its task and reads `places`.
    func loadPlace(of message: ChatMessage) async {
        guard places[message.id] == nil, loadingPlaces.insert(message.id).inserted else { return }
        defer { loadingPlaces.remove(message.id) }
        // Core stamps the place when the message is sent; a day either side covers clock skew.
        let points = try? await client.getLocations(
            accountId: accountId, chatId: chatId, contactId: message.fromId,
            from: message.timestamp - 86_400, to: message.timestamp + 86_400)
        if let place = points?.first(where: { $0.msgId == message.id }) { places[message.id] = place }
    }
}
