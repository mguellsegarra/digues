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
    /// Connection and storage per address, from core's connectivity report; empty while IO is stopped.
    private(set) var statuses: [String: RelayStatus] = [:]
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
            let addresses = try await client.listTransports(accountId: accountId).map(\.addr)
            let html = try? await client.request("get_connectivity_html", [accountId], as: String.self)
            transports = addresses
            // Both lists come in transport id order; a failed report keeps the last statuses.
            if let html {
                let parsed = RelayStatus.parse(html)
                statuses =
                    parsed.count == addresses.count
                    ? Dictionary(zip(addresses, parsed), uniquingKeysWith: { first, _ in first }) : [:]
            }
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

/// One relay's entry in core's connectivity report (`get_connectivity_html`), the only API that exposes quota.
struct RelayStatus: Equatable, Sendable {
    enum Level: Equatable, Sendable {
        case ok, warning, error

        nonisolated init(color: Substring) {
            switch color {
            case "red": self = .error
            case "yellow": self = .warning
            default: self = .ok
            }
        }
    }

    var connection: Level?
    /// Core's localized state, e.g. "Connected".
    var state: String?
    /// Core's localized usage, e.g. "57.56 MiB of 700 MiB used".
    var usage: String?
    var percent: Int?
    var quotaLevel: Level?

    /// The row's one line: a connected relay shows only its storage, anything else leads with the state.
    var detail: String? {
        let parts = connection == .ok && usage != nil ? [usage] : [state, usage]
        let text = parts.compactMap(\.self).joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    nonisolated static func parse(_ html: String) -> [RelayStatus] {
        html.components(separatedBy: #"<li class="transport">"#).dropFirst().map { entry in
            // The last relay's entry runs on into the outgoing section.
            let entry = entry.components(separatedBy: "<h3>")[0]
            var status = RelayStatus()
            if let match = entry.firstMatch(of: /<span class="(\w+) dot"><\/span> <b>[^<]*<\/b> ([^<]*)<br/) {
                status.connection = Level(color: match.1)
                status.state = unescaped(String(match.2))
            }
            if let match = entry.firstMatch(
                of: /<ul class="quota-list"><li>(.*?)<div class="bar"><div class="progress (\w+)"[^>]*>(\d+)%/)
            {
                status.usage = unescaped(String(match.1).replacing(/<[^>]+>/, with: ""))
                status.quotaLevel = Level(color: match.2)
                status.percent = Int(match.3)
            }
            return status
        }
    }

    private nonisolated static func unescaped(_ text: String) -> String {
        text.replacing("&lt;", with: "<").replacing("&gt;", with: ">").replacing("&quot;", with: "\"")
            .replacing("&#39;", with: "'").replacing("&#x27;", with: "'").replacing("&amp;", with: "&")
            .trimmingCharacters(in: .whitespaces)
    }
}
