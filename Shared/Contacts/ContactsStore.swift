import Chatmail
import SwiftUI

@MainActor @Observable
final class ContactsStore {
    let accountId: Int
    let client: any CoreClient
    private(set) var contacts: [PeerContact] = []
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

    @discardableResult
    func reload() -> Task<Void, Never> { reloader.run { await self.load() } }

    private func load() async {
        let search = query.trimmingCharacters(in: .whitespaces)
        // list_flags 0: known, unblocked contacts without self, sorted by name.
        do {
            let result = try await client.request(
                "get_contacts", [accountId, 0, search.isEmpty ? nil : search],
                as: [PeerContact].self)
            guard search == query.trimmingCharacters(in: .whitespaces) else { return }  // the rerun publishes
            contacts = result
        } catch {
            // The list keeps what it showed.
        }
        isLoaded = true
    }

    /// Opens (creating if needed) the 1:1 chat with a contact.
    func chatId(for contact: PeerContact) async throws -> Int {
        try await client.request("create_chat_by_contact_id", [accountId, contact.id], as: Int.self)
    }
}

enum ContactStatus {
    /// The "last seen …" line; Delta Chat knows only when a contact last sent something.
    /// Like the profile's, but today drops the word and a contact never seen gets no line.
    static func text(
        lastSeen: Int64, now: Date = .now, calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        guard lastSeen > 0 else { return nil }
        return PeerStatus.lastSeen(lastSeen, now: now, calendar: calendar, locale: locale, namesToday: false)
    }
}
