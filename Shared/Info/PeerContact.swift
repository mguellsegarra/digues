import Chatmail
import Foundation

/// Core's full Contact object; chatmail-swift's ContactInfo leaves out last-seen and blocking.
struct PeerContact: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let displayName: String
    let color: String?
    let address: String
    let status: String
    let profileImage: String?
    let isBlocked: Bool
    let isBot: Bool
    /// Unix seconds; 0 when core never saw the contact.
    let lastSeen: Int64
}

extension ChatListItem {
    var avatarContactColor: String? { chatType == "Single" ? color : nil }
}

extension ChatInfo {
    var avatarContactColor: String? { chatType == "Single" ? color : nil }
}

extension CoreClient {
    func chatMembers(accountId: Int, chatId: Int) async throws -> [PeerContact] {
        let ids = try await request("get_chat_contacts", [accountId, chatId], as: [Int].self)
        return await peerContacts(accountId: accountId, ids: ids)
    }

    func peerContacts(accountId: Int, ids: [Int]) async -> [PeerContact] {
        let contacts = await resolveContacts(accountId: accountId, ids: ids)
        return contacts.sorted {
            ($0.id == 1 ? 0 : 1, $0.displayName.lowercased()) < ($1.id == 1 ? 0 : 1, $1.displayName.lowercased())
        }
    }

    func pastChatMembers(accountId: Int, chatId: Int) async throws -> [PeerContact] {
        let ids = try await request("get_past_chat_contacts", [accountId, chatId], as: [Int].self)
        let contacts = await resolveContacts(accountId: accountId, ids: ids).filter { $0.id != 1 }
        return contacts.sorted { $0.displayName.lowercased() < $1.displayName.lowercased() }
    }

    private func resolveContacts(accountId: Int, ids: [Int]) async -> [PeerContact] {
        var seen: Set<Int> = []
        let unique = ids.filter { seen.insert($0).inserted }
        guard !unique.isEmpty else { return [] }
        if let found = try? await request("get_contacts_by_ids", [accountId, unique], as: [String: PeerContact].self) {
            return unique.compactMap { found[String($0)] }
        }
        var resolved: [PeerContact] = []
        for id in unique {
            if let member = try? await peerContact(accountId: accountId, contactId: id) {
                resolved.append(member)
            }
        }
        return resolved
    }

    func peerContact(accountId: Int, contactId: Int) async throws -> PeerContact {
        try await request("get_contact", [accountId, contactId], as: PeerContact.self)
    }
}

enum PeerStatus {
    /// "Last seen" strings, fed with core's last-seen time.
    static func lastSeen(
        _ timestamp: Int64, now: Date = .now, calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        guard timestamp > 0 else { return String(localized: "last seen a long time ago") }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return String(localized: "last seen just now") }
        if seconds < 3600 { return String(localized: "last seen \(Int(seconds / 60)) minutes ago") }
        let time = date.formatted(
            Date.FormatStyle(
                date: .omitted, time: .shortened, locale: locale,
                calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "last seen today at \(time)")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "last seen yesterday at \(time)")
        }
        let day = date.formatted(
            Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        return String(localized: "last seen \(day)", comment: "The value is a short date")
    }

    /// Compact "last seen" for narrow chat header pills (e.g. "Yesterday, 21:36", "5m ago").
    static func compactLastSeen(
        _ timestamp: Int64, now: Date = .now, calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        guard timestamp > 0 else { return String(localized: "Long ago") }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return String(localized: "Just now") }
        if seconds < 3600 { return String(localized: "\(Int(seconds / 60))m ago") }
        let time = date.formatted(
            Date.FormatStyle(
                date: .omitted, time: .shortened, locale: locale,
                calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Today, \(time)")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Yesterday, \(time)")
        }
        return date.formatted(
            Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    /// The chat header and peer info subtitle.
    static func subtitle(chat: ChatInfo, peer: PeerContact?, now: Date = .now, compact: Bool = false) -> String? {
        if chat.isDeviceChat { return String(localized: "Local system notices") }
        if chat.isSelfTalk { return nil }
        if chat.chatType == "Group" || chat.chatType == "OutBroadcast" {
            let count = chat.contactIds?.count ?? 0
            return String(localized: "\(count) members")
        }
        if peer?.isBot == true { return String(localized: "bot") }
        return peer.map { compact ? compactLastSeen($0.lastSeen, now: now) : lastSeen($0.lastSeen, now: now) }
    }
}

/// A JSON-RPC call whose result is `null`.
struct CoreNull: Decodable, Sendable {
    init(from decoder: Decoder) throws {}
}
