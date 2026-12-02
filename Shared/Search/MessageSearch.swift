import Chatmail
import SwiftUI

enum MessageSearch {
    private static let globalLimit = 1_000  // search_messages caps only the account-wide query.

    /// Global results arrive newest first. A chat's results arrive in history order.
    @concurrent static func ids(
        _ client: any CoreClient, accountId: Int, query: String, chatId: Int? = nil
    ) async throws -> [Int] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        try Task.checkCancellation()
        var ids = try await client.request(
            "search_messages", [accountId, query, chatId] as [any Encodable & Sendable], as: [Int].self)
        try Task.checkCancellation()
        if chatId != nil { ids.reverse() }
        guard query.contains("%") || query.contains("_") else { return ids }

        // Core uses SQL LIKE. Verify these two characters literally before exposing a count or a destination.
        var exact = try await literalMatches(in: ids, client: client, accountId: accountId, query: query)
        if chatId == nil, ids.count == globalLimit, exact.count < globalLimit, let oldest = ids.last {
            // False positives may have filled the global limit. The chat-scoped API can reach older candidates.
            let chats = try await client.getChatlistEntries(accountId: accountId, queryString: "%")
            var older: [Int] = []
            for chat in chats {
                try Task.checkCancellation()
                let candidates = try await client.request("search_messages", [accountId, query, chat], as: [Int].self)
                older.append(contentsOf: candidates.filter { $0 < oldest })
            }
            exact += try await literalMatches(
                in: older.sorted(by: >), client: client, accountId: accountId, query: query, limit: globalLimit - exact.count)
        }
        return exact
    }

    @concurrent private static func literalMatches(
        in ids: [Int], client: any CoreClient, accountId: Int, query: String, limit: Int = .max
    ) async throws -> [Int] {
        var matches: [Int] = []
        var remaining = ids[...]
        while !remaining.isEmpty, matches.count < limit {
            let page = remaining.prefix(100)
            let loaded = try await messages(client, accountId: accountId, ids: Array(page))
            matches += loaded.filter { $0.text.range(of: query, options: .caseInsensitive) != nil }.map(\.id)
            remaining = remaining.dropFirst(page.count)
        }
        return Array(matches.prefix(limit))
    }

    @concurrent static func messages(_ client: any CoreClient, accountId: Int, ids: [Int]) async throws -> [ChatMessage] {
        guard !ids.isEmpty else { return [] }
        try Task.checkCancellation()
        let found = try await client.getMessages(accountId: accountId, messageIds: ids)
        try Task.checkCancellation()
        return ids.compactMap { id in
            guard case .message(let message) = found[id] else { return nil }
            return message
        }
    }

    /// Leave room for the hit even in a two-line preview of a long message.
    static func snippet(_ text: String, query: String, highlight: Color = .primary) -> AttributedString {
        let plain = MessageMarkup.preview(text)
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let first = query.isEmpty ? nil : plain.range(of: query, options: options)
        var start = plain.startIndex
        if let position = first?.lowerBound,
            plain.index(position, offsetBy: -40, limitedBy: start) != nil
        {
            let context = plain.index(position, offsetBy: -18)
            if let space = plain[context..<position].firstIndex(where: \.isWhitespace) {
                start = plain.index(after: space)
            } else {
                start = context
            }
        }
        let end = plain.index(start, offsetBy: 144, limitedBy: plain.endIndex) ?? plain.endIndex
        let excerpt = plain[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = AttributedString(start == plain.startIndex ? "" : "…")
        var rest = excerpt[...]
        while !query.isEmpty, let match = rest.range(of: query, options: options), !match.isEmpty {
            result += AttributedString(String(rest[..<match.lowerBound]))
            var hit = AttributedString(String(rest[match]))
            hit.inlinePresentationIntent = .stronglyEmphasized
            hit.foregroundColor = highlight
            result += hit
            rest = rest[match.upperBound...]
        }
        result += AttributedString(String(rest))
        if end != plain.endIndex { result += AttributedString("…") }
        return result
    }
}
