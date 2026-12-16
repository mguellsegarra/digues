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

    struct RelayQR: Equatable, Sendable {
        let qr: String
        let label: String
    }

    enum RelayQRCheck: Equatable, Sendable {
        case valid(RelayQR)
        case invalid(String)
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
    let client: any CoreClient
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
    var hasPushRelay: Bool {
        guard let transports else { return false }
        return ChatmailRelay.domainCounts(of: transports).keys.contains(ChatmailRelay.pushDomain)
    }
    var pushRelayState: ChatmailRelay.PushRelayState {
        guard let transports else { return .notNeeded }
        return ChatmailRelay.pushRelayState(for: transports)
    }

    enum ReplaceResult: Equatable {
        case added
        case removedButAddFailed
        case failed
    }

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

    /// Whether a pasted string already carries a relay QR scheme (`dcaccount:` or `dclogin:`).
    static func isRelayQRScheme(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("dcaccount:") || lower.hasPrefix("dclogin:")
    }

    /// Validates a scanned or pasted QR code via core's `check_qr`, accepting only `account` and `login` payloads.
    /// Filters the scheme first so `check_qr` never creates contacts from `mailto:` or invite codes.
    func inspectQR(_ raw: String) async -> RelayQRCheck {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.isRelayQRScheme(trimmed) else {
            return .invalid(String(localized: "Scan a chatmail relay or email login QR code."))
        }
        do {
            let scan = try await client.checkQR(accountId: accountId, qr: trimmed)
            switch scan.kind {
            case "account":
                let label = scan.domain.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Relay")
                return .valid(RelayQR(qr: trimmed, label: label))
            case "login":
                let label =
                    scan.address.flatMap { $0.isEmpty ? nil : $0 }
                    ?? scan.domain.flatMap { $0.isEmpty ? nil : $0 }
                    ?? String(localized: "Relay")
                return .valid(RelayQR(qr: trimmed, label: label))
            case "error":
                let detail = scan.text.flatMap { Self.sanitizedError($0, redacting: trimmed) }
                return .invalid(detail ?? String(localized: "Scan a chatmail relay or email login QR code."))
            default:
                return .invalid(String(localized: "Scan a chatmail relay or email login QR code."))
            }
        } catch {
            let detail = Self.sanitizedError(error.localizedDescription, redacting: trimmed)
            return .invalid(detail ?? String(localized: "Scan a chatmail relay or email login QR code."))
        }
    }

    @discardableResult
    func addQR(_ qr: String, label: String) async -> Bool {
        guard busyDomain == nil else { return false }
        busyDomain = label
        defer { busyDomain = nil }
        var succeeded = false
        do {
            try await client.addTransportFromQR(accountId: accountId, qr: qr)
            DiguesHaptics.success()
            succeeded = true
        } catch {
            let detail = Self.sanitizedError(error.localizedDescription, redacting: qr) ?? String(localized: "Try again.")
            self.error = String(localized: "Couldn't add \(label): \(detail)")
        }
        await reload()
        return succeeded
    }

    /// Removes raw QR payloads or credential-bearing schemes from core errors before showing them in alerts.
    private static func sanitizedError(_ message: String, redacting qr: String) -> String? {
        var cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !qr.isEmpty { cleaned = cleaned.replacingOccurrences(of: qr, with: "") }
        if cleaned.range(of: #"(?i)\b(?:dclogin|dcaccount):[^\s]+"#, options: .regularExpression) != nil {
            cleaned = cleaned.replacingOccurrences(
                of: #"(?i)\b(?:dclogin|dcaccount):[^\s]+"#, with: "", options: .regularExpression)
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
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

    @discardableResult
    func remove(_ address: String) async -> Bool {
        guard busyDomain == nil else { return false }
        busyDomain = address
        defer { busyDomain = nil }
        var succeeded = false
        do {
            _ = try await client.request("delete_transport", [accountId, address], as: CoreNull.self)
            succeeded = true
        } catch {
            self.error = String(localized: "Couldn't remove \(address): \(error.localizedDescription)")
        }
        await reload()
        return succeeded
    }

    /// Removes `address` first (core caps transports at 5), then adds `domain`. If removal succeeds and adding fails,
    /// returns `.removedButAddFailed` so callers retry only the add.
    func replace(_ address: String, with domain: String) async -> ReplaceResult {
        guard await remove(address) else { return .failed }
        return await add(domain) ? .added : .removedButAddFailed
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
