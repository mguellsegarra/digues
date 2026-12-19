import Chatmail
import Foundation

/// Mentions are plain text, as in the GTK client: `@Display Name` or `@local@domain`, at the start of the text or after
/// whitespace. Core has no mention feature, so a token only becomes a mention when this chat's members resolve it.
struct MentionRoster: Equatable, Sendable {
    struct Member: Identifiable, Hashable, Sendable {
        let id: Int
        let name: String
        let address: String
        let color: String?
        let avatarPath: String?

        /// What the composer inserts after "@": the name, or the address when there is none.
        var token: String { name.isEmpty ? address : name }
    }

    /// The chat's members; the own contact (id 1) carries the profile's name so mentions of it resolve.
    var members: [Member] = []

    /// The `@query` the caret is in: from the "@" to the caret, with no whitespace between.
    struct Query: Equatable, Sendable {
        let range: NSRange
        let text: String
    }

    nonisolated static func query(in text: String, caret: Int) -> Query? {
        let s = text as NSString
        guard caret <= s.length else { return nil }
        var i = caret
        while i > 0, caret - i < 64 {
            i -= 1
            let c = s.character(at: i)
            // An "@" inside a word is part of an address being typed: keep looking for the one that starts it.
            if c == 0x40, i == 0 || isSpace(s.character(at: i - 1)) {
                return Query(
                    range: NSRange(location: i, length: caret - i),
                    text: s.substring(with: NSRange(location: i + 1, length: caret - i - 1)))
            }
            if isSpace(c) { return nil }
        }
        return nil
    }

    /// Members to offer for `query`: name anywhere, address from its start; never yourself.
    func suggestions(for query: String) -> [Member] {
        members.filter { member in
            member.id != 1
                && (query.isEmpty || member.name.localizedCaseInsensitiveContains(query)
                    || member.address.lowercased().hasPrefix(query.lowercased()))
        }
    }

    /// Every mention in `text` a member resolves, in order; an address wins over a name, a longer name over a shorter.
    func spans(in text: String) -> [(range: NSRange, contactId: Int)] {
        guard !members.isEmpty, text.contains("@") else { return [] }
        let s = text as NSString
        let names = members.filter { !$0.name.isEmpty }.sorted { $0.name.utf16.count > $1.name.utf16.count }
        var result: [(NSRange, Int)] = []
        var i = 0
        while i < s.length {
            guard s.character(at: i) == 0x40, i == 0 || Self.isSpace(s.character(at: i - 1)),
                let (length, id) = resolve(s, after: i + 1, names: names)
            else {
                i += 1
                continue
            }
            result.append((NSRange(location: i, length: length + 1), id))
            i += length + 1
        }
        return result
    }

    private func resolve(_ s: NSString, after start: Int, names: [Member]) -> (Int, Int)? {
        let rest = s.substring(from: start) as NSString
        var end = rest.rangeOfCharacter(from: .whitespacesAndNewlines).location
        if end == NSNotFound { end = rest.length }
        let address = rest.substring(to: end).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}\"'>"))
        if address.contains("@"),
            let member = members.first(where: { $0.address.caseInsensitiveCompare(address) == .orderedSame })
        {
            return ((address as NSString).length, member.id)
        }
        for member in names {
            let match = rest.range(of: member.name, options: [.caseInsensitive, .anchored])
            if match.location == 0, Self.endsToken(rest, at: match.length) { return (match.length, member.id) }
        }
        return nil
    }

    /// The token ends at `pos`: the end, or a character that can't continue a name. A joiner (`-` `.` `+`) ends it
    /// only when no word follows, so "@ann-marie" doesn't match "Ann" while "@Ann." does.
    nonisolated static func endsToken(_ s: NSString, at pos: Int) -> Bool {
        func isWord(_ c: unichar) -> Bool {
            c == 0x5F || (UnicodeScalar(c).map(CharacterSet.alphanumerics.contains) ?? false)
        }
        func isJoiner(_ c: unichar) -> Bool { c == 0x2D || c == 0x2E || c == 0x2B }
        guard pos < s.length else { return true }
        let c = s.character(at: pos)
        if isWord(c) { return false }
        guard isJoiner(c), pos + 1 < s.length else { return true }
        let next = s.character(at: pos + 1)
        return !(isWord(next) || isJoiner(next))
    }

    private nonisolated static func isSpace(_ c: unichar) -> Bool {
        UnicodeScalar(c).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }
}

extension MentionRoster.Member {
    init(_ contact: PeerContact, name: String? = nil) {
        self.init(
            id: contact.id, name: name ?? contact.displayName, address: contact.address, color: contact.color,
            avatarPath: contact.profileImage)
    }
}
