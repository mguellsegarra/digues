import Chatmail
import Foundation
import Observation

/// Manages the profile's chatmail relays: current addresses, contact discovery, adding and removing.
@MainActor @Observable
final class RelaysStore {
    struct Candidate: Identifiable, Equatable {
        let domain: String
        let note: String
        var id: String { domain }
    }

    enum Discovery: Equatable {
        case idle, scanning
        case done(Int)

        var title: String {
            switch self {
            case .idle: String(localized: "Discover from Contacts")
            case .scanning: String(localized: "Scanning…")
            case .done(0): String(localized: "No New Relays")
            case .done(let count): String(AttributedString(localized: "Found ^[\(count) New Relay](inflect: true)").characters)
            }
        }
    }

    let accountId: Int
    private let client: any CoreClient
    /// nil until the first successful read, so a failed read never looks like "no relays".
    private(set) var transports: [String]?
    private(set) var discovered: [Candidate] = []
    private(set) var discovery = Discovery.idle
    /// The relay being added or the address being removed; one change at a time.
    private(set) var busyDomain: String?
    var error: String?
    private let reloader = Coalescer()

    init(client: any CoreClient, accountId: Int) {
        self.client = client
        self.accountId = accountId
    }

    /// Contacts' relays first, then the curated list, without the ones this profile already uses.
    var candidates: [Candidate] {
        let configured = Set(ChatmailRelay.domainCounts(of: transports ?? []).keys)
        let curated = ChatmailRelay.all.map { Candidate(domain: $0.domain, note: $0.location) }
        return (discovered + curated).filter { !configured.contains($0.domain) }
    }

    var canRemoveTransport: Bool { (transports?.count ?? 0) > 1 }

    /// Ends once a read that started after this call has finished.
    func reload() async { await reloader.run { await self.load() }.value }

    private func load() async {
        do {
            transports = try await client.listTransports(accountId: accountId).map(\.addr)
        } catch {
            // The list keeps what it showed.
        }
    }

    @discardableResult
    func add(_ domain: String) async -> Bool {
        guard busyDomain == nil else { return false }
        busyDomain = domain
        defer { busyDomain = nil }
        var succeeded = false
        do {
            // Core signs up on the relay, so this waits for the network.
            try await client.addTransportFromQR(accountId: accountId, qr: ChatmailRelay(domain: domain, location: "").accountQR)
            DiguesHaptics.success()
            succeeded = true
        } catch {
            self.error = String(localized: "Couldn't add \(domain): \(error.localizedDescription)")
        }
        await reload()
        return succeeded
    }

    func remove(_ address: String) async {
        guard busyDomain == nil else { return }
        busyDomain = address
        defer { busyDomain = nil }
        do {
            _ = try await client.request("delete_transport", [accountId, address], as: CoreNull.self)
        } catch {
            self.error = String(localized: "Couldn't remove \(address): \(error.localizedDescription)")
        }
        await reload()
    }

    /// Reads contacts locally on every profile, no network; scans once per visit like Parla GTK.
    func discover() async {
        guard discovery == .idle else { return }
        discovery = .scanning
        var addresses: [String] = []
        do {
            // An unfinished setup has no contacts and may be mid-import.
            for profile in try await client.getAllAccountIds() where try await client.isConfigured(accountId: profile) {
                let contacts = try await client.request("get_contacts", [profile, 0, String?.none], as: [ContactInfo].self)
                addresses += contacts.map(\.address)
            }
        } catch {
            discovery = .idle
            self.error = String(localized: "Couldn't scan contacts: \(error.localizedDescription)")
            return
        }
        guard !Task.isCancelled else {
            discovery = .idle
            return
        }
        let curated = Set(ChatmailRelay.all.map(\.domain))
        discovered = ChatmailRelay.domainCounts(of: addresses)
            .filter { !curated.contains($0.key) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map {
                Candidate(
                    domain: $0.key,
                    note: String(
                        AttributedString(
                            localized: "^[\($0.value) contact](inflect: true)", comment: "How many contacts use a relay"
                        ).characters))
            }
        discovery = .done(discovered.count)
    }
}
