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

    /// Deletes a contact from core (or hides it if chats exist) and removes it from the list.
    func delete(_ contact: PeerContact) async throws {
        try await client.deleteContact(accountId: accountId, contactId: contact.id)
        contacts.removeAll { $0.id == contact.id }
    }

    /// Deletes several contacts in one sequential pass, keeping only failed ones and reloading once at the end.
    func delete(_ targets: [PeerContact]) async -> (deleted: Set<Int>, error: String?) {
        var deleted: Set<Int> = []
        var firstError: String?
        for contact in targets {
            do {
                try await client.deleteContact(accountId: accountId, contactId: contact.id)
                deleted.insert(contact.id)
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if !deleted.isEmpty {
            contacts.removeAll { deleted.contains($0.id) }
            _ = await reload().value
        }
        return (deleted, firstError)
    }

    /// Opens (creating the contact and chat if needed) the 1:1 chat with an email address.
    func chatId(forAddress address: String) async throws -> Int? {
        let resolution = try await client.resolveChatAddress(address, accountId: accountId)
        try Task.checkCancellation()
        let contactId: Int
        switch resolution {
        case .blocked: return nil
        case .known(let id): contactId = id
        case .unknown:
            contactId = try await client.request("create_contact", [accountId, address, nil as String?], as: Int.self)
        }
        try Task.checkCancellation()
        return try await client.request("create_chat_by_contact_id", [accountId, contactId], as: Int.self)
    }
}

enum ChatAddress {
    case blocked, known(Int), unknown
}

enum DeleteContactError: LocalizedError {
    case specialContact
    case rejected

    var errorDescription: String? {
        switch self {
        case .specialContact: String(localized: "This contact can't be deleted.")
        case .rejected: String(localized: "The contact couldn't be removed. Try again later.")
        }
    }
}

/// Core's `delete_contact` returns `null` on success; older builds may return a Bool.
struct DeleteContactResult: Decodable, Sendable {
    let succeeded: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            succeeded = true
        } else {
            succeeded = try container.decode(Bool.self)
        }
    }
}

extension CoreClient {
    func deleteContact(accountId: Int, contactId: Int) async throws {
        guard contactId > 9 else { throw DeleteContactError.specialContact }
        let result = try await request("delete_contact", [accountId, contactId], as: DeleteContactResult.self)
        guard result.succeeded else { throw DeleteContactError.rejected }
    }

    func resolveChatAddress(_ address: String, accountId: Int) async throws -> ChatAddress {
        if let id = try await request("lookup_contact_id_by_addr", [accountId, address], as: Int?.self) {
            return .known(id)
        }
        // The lookup omits blocked contacts, and create_contact would unblock them.
        let blocked = try await request("get_blocked_contacts", [accountId], as: [PeerContact].self)
        let normalized = address.lowercased()
        let mailbox = normalized.hasPrefix("mailto:") ? String(normalized.dropFirst(7)) : normalized
        return blocked.contains { $0.address.caseInsensitiveCompare(mailbox) == .orderedSame } ? .blocked : .unknown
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
