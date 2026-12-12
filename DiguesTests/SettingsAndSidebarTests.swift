import Chatmail
import Foundation
import Testing

@testable import Digues

struct SettingsAndSidebarTests {
    // MARK: - SettingsProfile

    @Test func changedConfigWritesOnlyModifiedFields() {
        #expect(
            SettingsProfile.changedConfig(
                originalName: "Ada", originalBio: "Hello", draftName: "Ada", draftBio: "Hello"
            ).isEmpty)

        let nameOnly = SettingsProfile.changedConfig(
            originalName: "Ada", originalBio: "Hello", draftName: "  Ada Lovelace ", draftBio: "Hello")
        #expect(nameOnly == ["displayname": "Ada Lovelace"])

        let bioOnly = SettingsProfile.changedConfig(
            originalName: "Ada", originalBio: "Hello", draftName: "Ada", draftBio: "  Hi there\n")
        #expect(bioOnly == ["selfstatus": "Hi there"])
    }

    @Test func changedConfigProtectsUnreadBioFromBeingCleared() {
        #expect(
            SettingsProfile.changedConfig(
                originalName: "Ada", originalBio: nil, draftName: "Ada", draftBio: "   \n"
            ).isEmpty)

        let entered = SettingsProfile.changedConfig(
            originalName: "Ada", originalBio: nil, draftName: "Ada", draftBio: "New bio")
        #expect(entered == ["selfstatus": "New bio"])
    }

    @Test func settingsProfileLoadKeepsBioNilOnReadFailure() async {
        let core = SettingsSpyCore(configValues: ["displayname": "Marc"], failingConfigKeys: ["selfstatus"])
        let profile = await SettingsProfile.load(core, accountId: 3)
        #expect(profile.name == "Marc")
        #expect(profile.bio == nil)
    }

    // MARK: - Privacy & Notification Preferences

    @Test func privacyAndNotificationPreferencesRoundTrip() throws {
        let suite = "SettingsAndSidebarTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            PrivacyPreferences.setKlipyKey("", in: defaults, service: suite)
            PrivacyPreferences.setGiphyKey("", in: defaults, service: suite)
        }

        #expect(!PrivacyPreferences.linkPreviewsEnabled(in: defaults))
        #expect(PrivacyPreferences.klipyKey(in: defaults, service: suite).isEmpty)
        // A key an older version kept in the defaults moves to the Keychain.
        defaults.set("old-giphy", forKey: PrivacyPreferences.giphyKeyKey)
        #expect(PrivacyPreferences.giphyKey(in: defaults, service: suite) == "old-giphy")
        #expect(defaults.string(forKey: PrivacyPreferences.giphyKeyKey) == nil)
        #expect(NotificationPreferences.isEnabled(in: defaults))
        #expect(NotificationPreferences.showsPreview(in: defaults))
        #expect(NotificationPreferences.playsSound(in: defaults))
        #expect(NotificationPreferences.showsBadge(in: defaults))

        PrivacyPreferences.setLinkPreviewsEnabled(true, in: defaults)
        PrivacyPreferences.setKlipyKey("k-123", in: defaults, service: suite)
        PrivacyPreferences.setGiphyKey("g-456", in: defaults, service: suite)
        NotificationPreferences.setEnabled(false, in: defaults)
        NotificationPreferences.setShowsPreview(false, in: defaults)
        NotificationPreferences.setPlaysSound(false, in: defaults)
        NotificationPreferences.setShowsBadge(false, in: defaults)

        #expect(PrivacyPreferences.linkPreviewsEnabled(in: defaults))
        #expect(PrivacyPreferences.klipyKey(in: defaults, service: suite) == "k-123")
        #expect(PrivacyPreferences.giphyKey(in: defaults, service: suite) == "g-456")
        #expect(defaults.string(forKey: PrivacyPreferences.klipyKeyKey) == nil)
        #expect(!NotificationPreferences.isEnabled(in: defaults))
        #expect(!NotificationPreferences.showsPreview(in: defaults))
        #expect(!NotificationPreferences.playsSound(in: defaults))
        #expect(!NotificationPreferences.showsBadge(in: defaults))
    }

    @Test func silentChatsAreScopedPerProfileAndCleanedUp() throws {
        let suite = "SilentChatsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(!NotificationPreferences.isSilent(accountId: 1, chatId: 10, in: defaults))
        NotificationPreferences.setSilent(true, accountId: 1, chatId: 10, in: defaults)
        NotificationPreferences.setSilent(true, accountId: 2, chatId: 10, in: defaults)
        #expect(NotificationPreferences.isSilent(accountId: 1, chatId: 10, in: defaults))
        #expect(NotificationPreferences.isSilent(accountId: 2, chatId: 10, in: defaults))
        #expect(!NotificationPreferences.isSilent(accountId: 1, chatId: 11, in: defaults))

        NotificationPreferences.forgetSilentChats(accountId: 1, in: defaults)
        #expect(!NotificationPreferences.isSilent(accountId: 1, chatId: 10, in: defaults))
        #expect(NotificationPreferences.isSilent(accountId: 2, chatId: 10, in: defaults))

        NotificationPreferences.setSilent(false, accountId: 2, chatId: 10, in: defaults)
        #expect(!NotificationPreferences.isSilent(accountId: 2, chatId: 10, in: defaults))
        #expect(defaults.string(forKey: NotificationPreferences.silentChatsKey) == nil)
    }

    @Test func readReceiptsGuardFailedReadAndSaveFlag() async throws {
        let failingCore = SettingsSpyCore(failingConfigKeys: ["mdns_enabled"])
        #expect(await PrivacyPreferences.loadReadReceipts(failingCore, accountId: 1) == nil)

        let core = SettingsSpyCore(configValues: ["mdns_enabled": "1"])
        #expect(await PrivacyPreferences.loadReadReceipts(core, accountId: 1) == true)
        try await PrivacyPreferences.saveReadReceipts(false, client: core, accountId: 1)
        #expect(await PrivacyPreferences.loadReadReceipts(core, accountId: 1) == false)
    }

    // MARK: - RelaysStore

    @MainActor @Test func relaysStorePreservesFailedReadAndFiltersCandidates() async {
        let failing = SettingsSpyCore(failTransports: true)
        let failingStore = RelaysStore(client: failing, accountId: 1)
        await failingStore.reload()
        #expect(failingStore.transports == nil)
        #expect(!failingStore.canRemoveTransport)

        let core = SettingsSpyCore(
            transports: ["me@nine.testrun.org", "me@custom.example"],
            contacts: [
                (1, "a@alpha.example"),
                (2, "b@alpha.example"),
                (3, "c@beta.example"),
                (4, "d@nine.testrun.org"),
            ])
        let store = RelaysStore(client: core, accountId: 1)
        await store.reload()
        #expect(store.transports == ["me@nine.testrun.org", "me@custom.example"])
        #expect(store.canRemoveTransport)
        #expect(
            store.statuses["me@nine.testrun.org"]
                == RelayStatus(
                    connection: .ok, state: "Connected", usage: "57.56 MiB of 700 MiB used", percent: 8, quotaLevel: .ok))
        #expect(store.statuses["me@custom.example"] == RelayStatus(connection: .warning, state: "Connecting&more"))
        #expect(store.statuses["me@nine.testrun.org"]?.detail == "57.56 MiB of 700 MiB used")
        #expect(store.statuses["me@custom.example"]?.detail == "Connecting&more")
        #expect(!store.candidates.contains { $0.domain == "nine.testrun.org" })

        await store.discover()
        #expect(store.discovery == .done(2))
        #expect(store.discovered.map(\.domain) == ["alpha.example", "beta.example"])
        #expect(store.candidates.prefix(2).map(\.domain) == ["alpha.example", "beta.example"])
    }

    // MARK: - ChatListStore Mute Durations & Contact Requests

    @MainActor
    @Test(
        .timeLimit(.minutes(1)),
        arguments: [
            (nil as Int64?, "Forever", nil as Int64?),
            (0 as Int64?, "NotMuted", nil as Int64?),
            (3600 as Int64?, "Until", 3600 as Int64?),
        ])
    func setMutedEncodesDurationKinds(seconds: Int64?, expectedKind: String, expectedDuration: Int64?) async throws {
        let core = SettingsSpyCore()
        var iterator = await core.recordedCalls().makeAsyncIterator()
        let store = ChatListStore(client: core, accountId: 2)
        let item = try makeChatListItem(id: 42)

        store.setMuted(item, seconds: seconds)
        let call = try #require(await nextCall(named: "set_chat_mute_duration", from: &iterator))
        #expect(call.params.contains("\"kind\":\"\(expectedKind)\""))
        if let expectedDuration {
            #expect(call.params.contains("\"duration\":\(expectedDuration)"))
        }
    }

    @MainActor @Test(.timeLimit(.minutes(1))) func acceptAndBlockContactRequestForwardToCore() async throws {
        let core = SettingsSpyCore()
        var iterator = await core.recordedCalls().makeAsyncIterator()
        let store = ChatListStore(client: core, accountId: 2)

        store.acceptContactRequest(17)
        let accept = try #require(await nextCall(named: "accept_chat", from: &iterator))
        #expect(accept.params == "[2,17]")

        store.blockChat(18)
        let block = try #require(await nextCall(named: "block_chat", from: &iterator))
        #expect(block.params == "[2,18]")
    }

    // MARK: - PeerInfoStore Actions

    @MainActor @Test func peerInfoStoreMutatorsCallCore() async throws {
        let core = SettingsSpyCore()
        let store = PeerInfoStore(client: core, accountId: 4, chatId: 99)

        try await store.addMember(12)
        try await store.removeMember(12)
        try await store.renameChat("Design Sync")
        try await store.renameContact(12, to: "Alice R.")
        let qr = try await store.inviteQR()

        #expect(qr == "OPENPGP4FPR:TEST#chat=99")
        let calls = await core.snapshotCalls()
        #expect(calls.contains { $0.method == "add_contact_to_chat" && $0.params == "[4,99,12]" })
        #expect(calls.contains { $0.method == "remove_contact_from_chat" && $0.params == "[4,99,12]" })
        #expect(calls.contains { $0.method == "set_chat_name" && $0.params == "[4,99,\"Design Sync\"]" })
        #expect(calls.contains { $0.method == "change_contact_name" && $0.params == "[4,12,\"Alice R.\"]" })
    }

    // MARK: - AppModel PendingChat & Sequence

    @MainActor @Test func requestOpenChatAdvancesSequenceEvenForSameChat() {
        let model = AppModel()
        let first = PendingChat(accountId: 1, chatId: 10, messageId: 500)
        let second = PendingChat(accountId: 1, chatId: 10, messageId: 501)
        #expect(first != second)

        model.requestOpenChat(first)
        #expect(model.openChatSequence == 1)
        #expect(model.lastRequestedChat == first)
        #expect(model.chatToOpen == first)

        model.chatToOpen = nil
        model.requestOpenChat(first)
        #expect(model.openChatSequence == 2)
        #expect(model.lastRequestedChat == first)
        #expect(model.chatToOpen == first)
    }

    // MARK: - Helpers

    private func makeChatListItem(id: Int) throws -> ChatListItem {
        let json = """
            {"id":\(id),"name":"Chat \(id)","color":"#5A8DEE","chatType":"Single","summaryText1":"","summaryText2":"",
             "summaryStatus":0,"freshMessageCounter":0,"lastUpdated":0,"isGroup":false,"isDeviceTalk":false,"isSelfTalk":false,
             "isArchived":false,"isPinned":false,"isMuted":false,"isContactRequest":false}
            """
        return try JSONDecoder().decode(ChatListItem.self, from: Data(json.utf8))
    }

    private func nextCall(
        named method: String,
        from iterator: inout AsyncStream<RecordedCall>.AsyncIterator
    ) async -> RecordedCall? {
        while let call = await iterator.next() {
            if call.method == method { return call }
        }
        return nil
    }
}

private struct RecordedCall: Sendable {
    let method: String
    let params: String
}

private actor SettingsSpyCore: CoreClient {
    /// Core's report shape: a relay with storage quota, one still connecting, then the outgoing section.
    static let connectivityHTML = """
        <html><body><h3>Incoming messages</h3><ul><li class="transport"><span class="green dot"></span> <b>nine.testrun.org:</b> \
        Connected<br /><ul class="quota-list"><li>57.56 MiB of 700 MiB used<div class="bar"><div class="progress grey" \
        style="width: 8%">8%</div></div></li></ul></li><li class="transport"><span class="yellow dot"></span> \
        <b>custom.example:</b> Connecting&amp;more<br /></li></ul><h3>Outgoing messages</h3><ul><li>\
        <span class="green dot"></span> Last message sent</li></ul></body></html>
        """

    private var configValues: [String: String]
    private let failingConfigKeys: Set<String>
    private let failTransports: Bool
    private let transports: [String]
    private let contacts: [(Int, String)]
    private var calls: [RecordedCall] = []
    private var continuation: AsyncStream<RecordedCall>.Continuation?

    init(
        configValues: [String: String] = [:],
        failingConfigKeys: Set<String> = [],
        failTransports: Bool = false,
        transports: [String] = [],
        contacts: [(Int, String)] = []
    ) {
        self.configValues = configValues
        self.failingConfigKeys = failingConfigKeys
        self.failTransports = failTransports
        self.transports = transports
        self.contacts = contacts
    }

    func recordedCalls() -> AsyncStream<RecordedCall> {
        AsyncStream { continuation in
            self.continuation = continuation
        }
    }

    func snapshotCalls() -> [RecordedCall] { calls }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        let encoded = Self.encodeParams(params)
        let call = RecordedCall(method: method, params: encoded)
        calls.append(call)
        continuation?.yield(call)

        let json: String
        switch method {
        case "get_config":
            let key = params[1] as? String ?? ""
            if failingConfigKeys.contains(key) {
                throw CoreError.rpc(code: -1, message: "config read failed")
            }
            if let value = configValues[key] {
                json = Self.jsonString(value)
            } else {
                json = "null"
            }
        case "set_config":
            let key = params[1] as? String ?? ""
            if let value = params[2] as? String {
                configValues[key] = value
            } else {
                configValues.removeValue(forKey: key)
            }
            json = "null"
        case "list_transports":
            if failTransports { throw CoreError.rpc(code: -1, message: "transports failed") }
            json =
                "["
                + transports.map { "{\"addr\":\(Self.jsonString($0))}" }.joined(separator: ",")
                + "]"
        case "get_connectivity_html":
            json = Self.jsonString(Self.connectivityHTML)
        case "get_all_account_ids":
            json = "[1]"
        case "is_configured":
            json = "true"
        case "get_contacts":
            json =
                "["
                + contacts.map { id, addr in
                    "{\"id\":\(id),\"displayName\":\"C\(id)\",\"address\":\(Self.jsonString(addr)),\"color\":\"#5A8DEE\",\"status\":\"\",\"isBlocked\":false,\"isBot\":false,\"e2eeAvail\":true,\"lastSeen\":0}"
                }.joined(separator: ",")
                + "]"
        case "get_contact":
            json =
                "{\"id\":1,\"displayName\":\"Self\",\"address\":\"self@example.org\",\"color\":\"#5A8DEE\",\"status\":\"\",\"isBlocked\":false,\"isBot\":false,\"e2eeAvail\":true,\"lastSeen\":0}"
        case "get_chat_securejoin_qr_code":
            let chatId = params.count > 1 ? (params[1] as? Int ?? 0) : 0
            json = Self.jsonString("OPENPGP4FPR:TEST#chat=\(chatId)")
        case "get_chatlist_entries", "get_chat_media":
            json = "[]"
        case "get_chatlist_items_by_entries", "get_messages":
            json = "{}"
        default:
            json = "null"
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }

    private static func jsonString(_ value: String) -> String {
        let data = (try? JSONEncoder().encode(value)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func encodeParams(_ params: [any Encodable & Sendable]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let items = params.map { param -> String in
            guard let data = try? encoder.encode(AnyEncodable(param)) else { return "null" }
            return String(decoding: data, as: UTF8.self)
        }
        return "[" + items.joined(separator: ",") + "]"
    }
}

private struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void

    init(_ value: any Encodable) {
        self.encodeValue = { try value.encode(to: $0) }
    }

    func encode(to encoder: Encoder) throws {
        try encodeValue(encoder)
    }
}
