import Chatmail
import CoreLocation
import Foundation

/// Live location this device streams: which chats, until when, and the GPS loop that feeds core.
/// One for the app: core keeps a single position for every profile (`set_location` takes no account).
@MainActor @Observable
final class LocationSharing {
    // Temporarily disabled while requesting the NSE filtering entitlement.
    #if DIGUES_LOCATION_SHARING
        static let isEnabled = true
    #else
        static let isEnabled = false
    #endif

    static let shared: LocationSharing = {
        if ProcessInfo.processInfo.arguments.contains("-DiguesTempStore") {
            return LocationSharing(defaults: nil)
        }
        return LocationSharing()
    }()

    struct ChatKey: Hashable, Codable {
        let accountId: Int
        let chatId: Int
    }

    /// The end the user picked for each chat; core only answers whether a chat still streams.
    private(set) var sessions: [ChatKey: Date] = [:] {
        didSet { if oldValue.isEmpty != sessions.isEmpty { onActivityChanged?() } }
    }
    var onActivityChanged: (() -> Void)?
    private var client: (any CoreClient)?
    private var updates: Task<Void, Never>?
    /// Ends the loop when the last chosen time runs out, even if the phone doesn't move.
    private var expiry: Task<Void, Never>?
    #if os(iOS) && DIGUES_LOCATION_SHARING
        private var background: CLBackgroundActivitySession?
    #endif
    private let defaults: UserDefaults?
    /// Off in hosted tests: the real GPS would leave a permission alert over the next launch.
    private let followsGPS: Bool
    private let isEnabled: Bool
    private static let defaultsKey = "liveLocationSessions"

    init(defaults: UserDefaults? = .standard, followsGPS: Bool = true, isEnabled: Bool = LocationSharing.isEnabled) {
        self.defaults = defaults
        self.followsGPS = followsGPS
        self.isEnabled = isEnabled
        let saved = (defaults?.data(forKey: Self.defaultsKey)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) }
        sessions = Dictionary((saved ?? []).map { ($0.key, $0.until) }, uniquingKeysWith: max)
    }

    /// Resumes the streams core still runs after a relaunch and forgets the rest.
    /// While location sharing is disabled, stops any sessions carried over from an earlier version.
    func attach(_ client: any CoreClient) async {
        self.client = client
        if !isEnabled {
            guard !sessions.isEmpty else { return }
            var remaining = sessions
            let now = Date.now
            for (key, end) in sessions {
                if end <= now {
                    remaining[key] = nil
                    continue
                }
                if (try? await client.sendLocationsToChat(accountId: key.accountId, chatId: key.chatId, seconds: 0)) != nil {
                    remaining[key] = nil
                }
            }
            if remaining != sessions {
                sessions = remaining
                save()
            }
            return
        }
        for (key, end) in sessions {
            guard let streaming = try? await client.isSendingLocationsToChat(accountId: key.accountId, chatId: key.chatId),
                sessions[key] == end
            else { continue }
            if !streaming { sessions[key] = nil; save() }
        }
        pruneExpired()
        if !sessions.isEmpty { startUpdates() }
    }

    func until(accountId: Int, chatId: Int, now: Date = .now) -> Date? {
        guard isEnabled else { return nil }
        return sessions[ChatKey(accountId: accountId, chatId: chatId)].flatMap { $0 > now ? $0 : nil }
    }

    func start(accountId: Int, chatId: Int, for duration: TimeInterval) async throws {
        guard isEnabled else { throw URLError(.unsupportedURL) }
        guard let client else { throw URLError(.notConnectedToInternet) }
        try await client.sendLocationsToChat(accountId: accountId, chatId: chatId, seconds: Int(duration))
        sessions[ChatKey(accountId: accountId, chatId: chatId)] = .now.addingTimeInterval(duration)
        save()
        sentLocation = nil  // The first fix goes out at once.
        startUpdates()
    }

    func stop(accountId: Int, chatId: Int) async throws {
        guard let client else { throw URLError(.notConnectedToInternet) }
        try await client.sendLocationsToChat(accountId: accountId, chatId: chatId, seconds: 0)
        sessions[ChatKey(accountId: accountId, chatId: chatId)] = nil
        save()
        if sessions.isEmpty { stopUpdates() }
    }

    /// A removed profile's chats stop here too; core removed their streams with the profile.
    func forget(accountId: Int) {
        sessions = sessions.filter { $0.key.accountId != accountId }
        save()
        if sessions.isEmpty { stopUpdates() }
    }

    // MARK: - GPS loop

    private var sentLocation: CLLocation?

    private func startUpdates() {
        scheduleExpiry()
        #if DIGUES_LOCATION_SHARING
            guard followsGPS, updates == nil else { return }
            #if os(iOS)
                // Keeps updates coming with the app in the background (blue status bar pill).
                background = CLBackgroundActivitySession()
            #endif
            updates = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        for try await update in CLLocationUpdate.liveUpdates(.otherNavigation) {
                            guard let self, !Task.isCancelled else { return }
                            self.pruneExpired()
                            if self.sessions.isEmpty { break }
                            guard let location = update.location, self.isWorthSending(location) else { continue }
                            guard let client = self.client else { break }
                            let streaming = try await client.setLocation(
                                latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                accuracy: location.horizontalAccuracy)
                            guard !Task.isCancelled else { return }
                            self.sentLocation = location
                            if !streaming {
                                // Core ended every stream (time ran out, or another device stopped it).
                                self.sessions.removeAll()
                                self.save()
                                break
                            }
                        }
                    } catch {
                        // Retry a transient GPS or core failure while the share is active.
                    }
                    guard !Task.isCancelled else { return }
                    if self?.sessions.isEmpty != false { break }
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
                if !Task.isCancelled { self?.updatesEnded() }
            }
        #endif
    }

    /// Core sends what it has about once a minute; points closer than that in time and space only add noise.
    private func isWorthSending(_ location: CLLocation) -> Bool {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy < 500 else { return false }
        guard let last = sentLocation else { return true }
        return location.distance(from: last) >= 10 || location.timestamp.timeIntervalSince(last.timestamp) >= 30
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        guard let end = sessions.values.min() else { return }
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow))) } catch { return }
            guard let self else { return }
            self.pruneExpired()
            if self.sessions.isEmpty { self.stopUpdates() } else { self.scheduleExpiry() }
        }
    }

    private func stopUpdates() {
        expiry?.cancel()
        expiry = nil
        updates?.cancel()
        updatesEnded()
    }

    private func updatesEnded() {
        updates = nil
        #if os(iOS) && DIGUES_LOCATION_SHARING
            background?.invalidate()
            background = nil
        #endif
    }

    private func pruneExpired(now: Date = .now) {
        let live = sessions.filter { $0.value > now }
        if live.count != sessions.count {
            sessions = live
            save()
        }
    }

    private struct Entry: Codable {
        let key: ChatKey
        let until: Date
    }

    private func save() {
        let entries = sessions.map { Entry(key: $0.key, until: $0.value) }
        defaults?.set(try? JSONEncoder().encode(entries), forKey: Self.defaultsKey)
    }
}
