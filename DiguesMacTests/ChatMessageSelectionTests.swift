import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor @Suite
struct ChatMessageSelectionTests {
    @Test func rangeUsesHistoryOrderAndCommandTogglesIndividualMessages() {
        let order = [18, 12, 21, 14, 23]
        var selection = ChatMessageSelection()
        selection.click(14, in: order, extending: false, adding: true)
        selection.click(12, in: order, extending: true, adding: false)
        #expect(selection.ids == [12, 21, 14])
        selection.click(21, in: order, extending: false, adding: true)
        #expect(selection.ids == [12, 14])
        selection.click(23, in: order, extending: true, adding: true)
        #expect(selection.ids == [12, 21, 14, 23])
        selection.retain([18, 14])
        #expect(selection.ids == [14])
    }

    @Test func remoteDeletionRequiresEveryMessageToBeOwnEncryptedAndInTheChat() {
        let records = [
            11: ChatDeletePermission(chatId: 5, fromId: 1, showPadlock: true),
            12: ChatDeletePermission(chatId: 5, fromId: 1, showPadlock: true),
            13: ChatDeletePermission(chatId: 5, fromId: 1, showPadlock: false),
            14: ChatDeletePermission(chatId: 5, fromId: 2, showPadlock: true),
            15: ChatDeletePermission(chatId: 6, fromId: 1, showPadlock: true),
        ]
        #expect(ChatDeletePermission.allowsEveryone([11, 12], chatId: 5, records: records))
        #expect(!ChatDeletePermission.allowsEveryone([11, 13], chatId: 5, records: records))
        #expect(!ChatDeletePermission.allowsEveryone([11, 14], chatId: 5, records: records))
        #expect(!ChatDeletePermission.allowsEveryone([11, 15], chatId: 5, records: records))
        #expect(!ChatDeletePermission.allowsEveryone([11, 16], chatId: 5, records: records))
        #expect(!ChatDeletePermission.allowsEveryone([], chatId: 5, records: records))
    }

    @Test func fragmentSurvivesAReopenedDraftAndIsTheOnlyTextCoreQuotes() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try CoreSession(directory: directory.appending(path: "accounts"))
        let client = session.client, account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "user@example.invalid"], as: CoreNull.self)
        let chat = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)
        let originalId = try await client.miscSendTextMessage(accountId: account, chatId: chat, text: "See you Saturday")
        let original = try await client.getMessage(accountId: account, messageId: originalId)
        func open() -> ChatStore { ChatStore(client: client, accountId: account, chatId: chat, draftDirectory: directory) }
        let first = open()
        await first.loadNow()
        try #require(await first.saveDraft("Yes", replyingTo: original, fragment: "Saturday"))
        let coreDraft = try #require(try await client.getDraft(accountId: account, chatId: chat))
        #expect(coreDraft.text == "> Saturday\n\nYes" && coreDraft.quote == nil)
        let reopened = open()
        await reopened.loadNow()
        #expect(reopened.draftReply?.id == original.id && reopened.draftFragment == "Saturday")
        try #require(await reopened.send("Yes", mode: .reply(original), fragment: reopened.draftFragment))
        let sentId = try #require(try await client.getMessageIds(accountId: account, chatId: chat).last)
        let sent = try await client.getMessage(accountId: account, messageId: sentId)
        #expect(sent.quote?.text == "Saturday" && sent.quote?.messageId == nil)
    }

    @Test func aRejectedDraftWriteKeepsTheSavedFragment() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try CoreSession(directory: directory.appending(path: "accounts"))
        let client = session.client, account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "user@example.invalid"], as: CoreNull.self)
        let chat = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)
        let originalId = try await client.miscSendTextMessage(accountId: account, chatId: chat, text: "See you Saturday")
        let original = try await client.getMessage(accountId: account, messageId: originalId)
        func open(_ core: any CoreClient) -> ChatStore {
            ChatStore(client: core, accountId: account, chatId: chat, draftDirectory: directory)
        }
        let first = open(client)
        await first.loadNow()
        try #require(await first.saveDraft("Yes", replyingTo: original, fragment: "Saturday"))
        let rejecting = open(RejectingDraftWrites(base: client))
        await rejecting.loadNow()
        #expect(await !rejecting.saveDraft("Yes", replyingTo: original, fragment: "See you"))
        let reopened = open(client)
        await reopened.loadNow()
        #expect(reopened.draftReply?.id == original.id && reopened.draftFragment == "Saturday" && reopened.draft == "Yes")
    }
}

/// Passes every call to core except draft writes, which fail.
private struct RejectingDraftWrites: CoreClient {
    let base: any CoreClient

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        if method == "misc_set_draft" { throw CoreError.rpc(code: -1, message: "draft write failed") }
        return try await base.request(method, params, as: R.self)
    }
}
