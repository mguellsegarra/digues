import Chatmail
import SwiftUI

/// Core's `Contact` object (get_contacts). chatmail-swift's ContactInfo lacks last seen and the bot flag.
struct DiguesContact: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let displayName: String
    let address: String
    let profileImage: String?
    /// Unix seconds; 0 when never seen.
    let lastSeen: Int64
    let isBot: Bool
}

@MainActor @Observable
final class ContactsStore {
    let accountId: Int
    let client: any CoreClient
    private(set) var contacts: [DiguesContact] = []
    private(set) var isLoaded = false
    var query = "" { didSet { if query != oldValue { reload() } } }
    private let reloader = Coalescer()

    init(client: any CoreClient, accountId: Int) {
        self.client = client
        self.accountId = accountId
    }

    func handle(_ event: CoreEvent) {
        guard event.contextId == accountId || event.kind == .overflow else { return }
        if event.kind == .overflow || event.kind == .unknown("ContactsChanged") { reload() }
    }

    func reload() { reloader.run { await self.load() } }

    private func load() async {
        let search = query.trimmingCharacters(in: .whitespaces)
        // list_flags 0: known, unblocked contacts without self, sorted by name.
        if let result = try? await client.request("get_contacts", [accountId, 0, search.isEmpty ? nil : search],
                                                  as: [DiguesContact].self) {
            contacts = result
        }
        isLoaded = true
    }

    /// Opens (creating if needed) the 1:1 chat with a contact.
    func chatId(for contact: DiguesContact) async throws -> Int {
        try await client.request("create_chat_by_contact_id", [accountId, contact.id], as: Int.self)
    }
}

enum ContactStatus {
    /// The "last seen …" line; Delta Chat knows only when a contact last sent something.
    static func text(lastSeen: Int64, now: Date = .now) -> String? {
        guard lastSeen > 0 else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(lastSeen))
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "last seen just now" }
        if seconds < 3600 { return "last seen \(Int(seconds / 60)) minute\(Int(seconds / 60) == 1 ? "" : "s") ago" }
        if Calendar.current.isDateInToday(date) {
            return "last seen at \(date.formatted(date: .omitted, time: .shortened))"
        }
        if Calendar.current.isDateInYesterday(date) {
            return "last seen yesterday at \(date.formatted(date: .omitted, time: .shortened))"
        }
        return "last seen \(date.formatted(date: .numeric, time: .omitted))"
    }
}
