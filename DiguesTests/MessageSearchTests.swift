import Chatmail
import Foundation
import Testing

@testable import Digues

struct MessageSearchTests {
    @Test func bothScopesReturnNewestFirstFromTheRequestedProfile() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = try CoreSession(directory: directory).client
        let account = try await client.addAccount()
        let first = try #require(try await client.addDeviceMessage(accountId: account, label: "one", text: "First proof"))
        let second = try #require(try await client.addDeviceMessage(accountId: account, label: "two", text: "Latest proof_100%"))
        let chat = try await client.getMessage(accountId: account, messageId: first).chatId
        let other = try await client.addAccount()
        _ = try await client.addDeviceMessage(accountId: other, label: "other", text: "Private to this profile")

        #expect(try await MessageSearch.ids(client, accountId: account, query: " proof ") == [second, first])
        #expect(try await MessageSearch.ids(client, accountId: account, query: "proof", chatId: chat) == [second, first])
        #expect(try await MessageSearch.ids(client, accountId: other, query: "proof").isEmpty)
        #expect(try await MessageSearch.ids(client, accountId: account, query: "%") == [second])
        #expect(try await MessageSearch.ids(client, accountId: account, query: "_", chatId: chat) == [second])
        #expect(try await MessageSearch.messages(client, accountId: account, ids: [second, first]).map(\.id) == [second, first])
    }

    @Test func previewEmphasizesTheVisibleMatchAfterALongPrefixAndKeepsSpoilersHidden() {
        let message = String(repeating: "🌊 ", count: 100) + "a **Café** near ||the hotel||"
        let snippet = MessageSearch.snippet(message, query: "CAFE")
        #expect(String(snippet.characters).hasPrefix("…"))
        #expect(!String(snippet.characters).contains("hotel"))
        let hits = snippet.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }
        #expect(hits.map { String(snippet[$0.range].characters) } == ["Café"])
    }
}
