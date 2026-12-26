import Chatmail
import CoreGraphics
import Foundation
import Testing

@testable import Digues

struct PeerInfoTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let locale = Locale(identifier: "en_GB")
    // 2026-11-30 12:00 UTC
    private let now = Date(timeIntervalSince1970: 1_796_040_000)

    private func lastSeen(_ secondsAgo: TimeInterval) -> String {
        PeerStatus.lastSeen(Int64(now.timeIntervalSince1970 - secondsAgo), now: now, calendar: calendar, locale: locale)
    }

    @Test func lastSeenWording() {
        #expect(PeerStatus.lastSeen(0, now: now) == "last seen a long time ago")
        #expect(lastSeen(20) == "last seen just now")
        #expect(lastSeen(60) == "last seen 1 minute ago")
        #expect(lastSeen(45 * 60) == "last seen 45 minutes ago")
        #expect(lastSeen(3 * 3600) == "last seen today at 9:00")
        #expect(lastSeen(20 * 3600) == "last seen yesterday at 16:00")
        #expect(lastSeen(5 * 86400).hasPrefix("last seen 25/11/2026"))
    }

    @Test func lastSeenAroundMidnight() {
        // 2026-11-30 00:10 UTC
        let now = self.now - (11 * 3600 + 50 * 60)
        func seen(minutesAgo: Double) -> String {
            PeerStatus.lastSeen(Int64(now.timeIntervalSince1970 - minutesAgo * 60), now: now, calendar: calendar, locale: locale)
        }
        #expect(seen(minutesAgo: 20) == "last seen 20 minutes ago")  // already yesterday, still under an hour
        #expect(seen(minutesAgo: 70) == "last seen yesterday at 23:00")
        #expect(seen(minutesAgo: 25 * 60) == "last seen 28/11/2026")
    }

    @Test func compactLastSeenWording() {
        func compact(_ secondsAgo: TimeInterval) -> String {
            PeerStatus.compactLastSeen(
                Int64(now.timeIntervalSince1970 - secondsAgo), now: now, calendar: calendar, locale: locale)
        }
        #expect(PeerStatus.compactLastSeen(0, now: now, calendar: calendar, locale: locale) == "Long ago")
        #expect(compact(20) == "Just now")
        #expect(compact(5 * 60) == "5m ago")
        #expect(compact(3 * 3600) == "Today, 9:00")
        #expect(compact(20 * 3600) == "Yesterday, 16:00")
        #expect(compact(5 * 86400).hasPrefix("25/11/2026"))
    }

    @Test func linksKeepOnlyWebURLs() {
        let urls = MessageLinks.webURLs(in: "see https://example.com/a and mailto:x@y.z or www.delta.chat")
        #expect(urls.map(\.host) == ["example.com", "www.delta.chat"])
    }

    @MainActor @Test func aFailedRefreshKeepsTheSharedFilesUntilTheirRemovalIsConfirmed() async throws {
        let core = ProfileFilesCore()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow(isGroup: false)
        try #require(store.media[.files]?.map(\.id) == [7])
        await core.setFiles([7], readable: false)
        store.handle(try Self.msgsChanged(7))
        await store.loadNow(isGroup: false)
        #expect(store.panes == [.files])
        #expect(store.media[.files]?.map(\.id) == [7])
        await core.setFiles([7])
        await store.loadNow(isGroup: false)
        #expect(await core.reads == [[7], [7]], "the failed read is retried")
        await core.setFiles([])
        await store.loadNow(isGroup: false)
        #expect(store.panes.isEmpty)
    }

    private static func msgsChanged(_ id: Int, chatId: Int = 10) throws -> CoreEvent {
        try JSONDecoder().decode(CoreEvent.self, from: Data(ProfileFilesCore.msgsChanged(id, chatId: chatId).utf8))
    }

    @MainActor @Test func aReloadReadsOnlyTheMessagesItLacksOrAnEventNamed() async throws {
        let core = ProfileFilesCore()
        await core.setFiles([5, 6, 7])
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow(isGroup: false)
        await store.loadNow(isGroup: false)
        store.handle(try Self.msgsChanged(6, chatId: 11))
        await store.loadNow(isGroup: false)
        #expect(await core.reads == [[5, 6, 7]])

        core.messages.setText(6, "edited", summary: "")
        store.handle(try Self.msgsChanged(6))
        await store.loadNow(isGroup: false)
        #expect(await core.reads == [[5, 6, 7], [6]])
        #expect(store.media[.files]?.map(\.text) == ["m7", "edited", "m5"])

        await core.setFiles([5, 7, 8])
        await store.loadNow(isGroup: false)
        #expect(store.media[.files]?.map(\.id) == [8, 7, 5])
        store.handle(try Self.msgsChanged(0))
        await store.loadNow(isGroup: false)
        #expect(await core.reads == [[5, 6, 7], [6], [8], [5, 7, 8]])
    }

    @MainActor @Test func aMessageChangedWhileNoScreenShowsTheProfileIsReadAgain() async throws {
        let core = ProfileFilesCore()
        await core.setFiles([6, 7])
        let events = EventDispatcher(client: core)
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10, events: events)
        await store.loadNow(isGroup: false)
        await withCheckedContinuation { continuation in
            events.register { _ in continuation.resume() }
            events.start()
        }
        await store.loadNow(isGroup: false)
        #expect(await core.reads == [[6, 7], [7]])
    }

    @MainActor @Test func aMessageEditedFromTheExtensionIsReadAgainOnceTheNetworkRestarts() async throws {
        let core = ProfileFilesCore()
        await core.setFiles([6, 7])
        let events = EventDispatcher(client: core)
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10, events: events)
        await store.loadNow(isGroup: false)
        core.messages.setText(7, "edited", summary: "")
        NotificationCenter.default.post(name: AppModel.networkStarted, object: events)
        await store.loadNow(isGroup: false)
        #expect(await core.reads == [[6, 7], [6, 7]])
        #expect(store.media[.files]?.map(\.text) == ["edited", "m6"])
    }

    @MainActor
    @Test(arguments: [
        (#""kind":"ContactsChanged","contactId":5"#, 1, true), (#""kind":"ContactsChanged","contactId":5"#, 2, false),
        (#""kind":"ChatlistItemChanged","chatId":null"#, 1, true), (#""kind":"ChatlistItemChanged","chatId":10"#, 1, false),
    ])
    func aChangeThatCanRenameASenderReadsTheKeptMessagesAgain(event: String, account: Int, readsAgain: Bool) async throws {
        let core = ProfileFilesCore()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow(isGroup: false)
        let json = #"{"contextId":\#(account),"event":{\#(event)}}"#
        store.handle(try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8)))
        await store.loadNow(isGroup: false)
        #expect(await core.reads == (readsAgain ? [[7], [7]] : [[7]]))
    }

    @MainActor @Test func aContactsProfileListsTheSharedGroupsAndTheDisappearingTimer() async {
        let store = PeerInfoStore(client: FakeChatCore(), accountId: 1, chatId: 10)
        await store.loadNow(isGroup: false, peerId: 5)
        #expect(store.commonGroups.map(\.id) == [101])
        #expect(store.panes == [.groups])
        #expect(store.ephemeralTimer == 604_800)
    }

    @MainActor @Test func aTimerChangeByAnotherMemberReloads() async throws {
        let core = FakeChatCore()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow(isGroup: true)
        core.hold("get_chat_ephemeral_timer#2")
        let json = #"{"contextId":1,"event":{"kind":"ChatEphemeralTimerModified","chatId":10,"timer":3600}}"#
        store.handle(try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8)))
        try await core.waitUntilHeld("get_chat_ephemeral_timer#2")
        core.release("get_chat_ephemeral_timer#2")
    }

    @Test(arguments: [
        (0, "Off"), (300, "5 minutes"), (86400, "1 day"), (3_024_000, "5 weeks"), (31_536_000, "1 year"),
        (90, "1 minute, 30 seconds"),
    ])
    func disappearingTimerLabels(seconds: Int, label: String) {
        #expect(DisappearingTimer.label(seconds, locale: Locale(identifier: "en_US")) == label)
    }

    @MainActor @Test func chatPhotoSendsThePathAndNullToRemoveIt() async throws {
        let core = FakeChatCore()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        try await store.setChatPhoto("/tmp/group.jpg")
        try await store.setChatPhoto(nil)
        #expect(core.chatPhotos == [#""/tmp/group.jpg""#, "null"])
    }

    @MainActor @Test func aPhotoChangeShowsWhileSavingAndStaysUntilTheNewPhotoHasLoaded() async throws {
        let core = FakeChatCore()
        core.hold("set_chat_profile_image#1")
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        let image = try #require(Self.pixel())
        let change = Task { try await store.changePhoto(image, path: "/tmp/group.jpg") }
        try await core.waitUntilHeld("set_chat_profile_image#1")
        #expect(store.photoChange?.image === image && store.photoChange?.isSaved == false)
        store.settlePhotoChange(path: "/blobs/new.jpg", loadedPath: "/blobs/new.jpg")
        #expect(store.photoChange != nil)
        core.release("set_chat_profile_image#1")
        try await change.value
        #expect(store.photoChange?.isSaved == true)
        store.settlePhotoChange(path: "/blobs/new.jpg", loadedPath: "/blobs/old.jpg")
        #expect(store.photoChange != nil)
        store.settlePhotoChange(path: "/blobs/new.jpg", loadedPath: "/blobs/new.jpg")
        #expect(store.photoChange == nil)
    }

    @MainActor @Test func anEarlierPhotoChangeFinishingLateLeavesTheNewerPreviewAlone() async throws {
        let core = FakeChatCore()
        core.hold("set_chat_profile_image#1")
        core.hold("set_chat_profile_image#2")
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        let first = Task { try await store.changePhoto(Self.pixel(), path: "/tmp/first.jpg") }
        try await core.waitUntilHeld("set_chat_profile_image#1")
        let image = try #require(Self.pixel())
        let second = Task { try await store.changePhoto(image, path: "/tmp/second.jpg") }
        try await core.waitUntilHeld("set_chat_profile_image#2")

        core.release("set_chat_profile_image#1")
        try await first.value
        #expect(store.photoChange?.image === image && store.photoChange?.isSaved == false)
        core.release("set_chat_profile_image#2")
        try await second.value
        #expect(store.photoChange?.isSaved == true)
    }

    @MainActor @Test func aRemovedPhotoStaysUntilTheChatHasNoPhoto() async throws {
        let store = PeerInfoStore(client: FakeChatCore(), accountId: 1, chatId: 10)
        try await store.changePhoto(nil, path: nil)
        store.settlePhotoChange(path: "/blobs/old.jpg", loadedPath: "/blobs/old.jpg")
        #expect(store.photoChange != nil)
        store.settlePhotoChange(path: nil, loadedPath: "/blobs/old.jpg")
        #expect(store.photoChange == nil)
    }

    @MainActor @Test func aFailedPhotoChangeBringsThePreviousAvatarBack() async throws {
        let core = FakeChatCore()
        core.failChatPhoto()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        await #expect(throws: CoreError.self) { try await store.changePhoto(Self.pixel(), path: "/tmp/group.jpg") }
        #expect(store.photoChange == nil)
    }

    static func makeKeyContact(
        _ client: any CoreClient, into account: Int, address: String, name: String
    ) async throws -> Int {
        let peer = try await client.addAccount()
        let vcard: String
        do {
            _ = try await client.request("add_pseudo_transport", [peer, address], as: CoreNull.self)
            try await client.setConfig(accountId: peer, key: "displayname", value: name)
            vcard = try await client.request("make_vcard", [peer, [1]], as: String.self)
        } catch {
            try? await client.removeAccount(accountId: peer)
            throw error
        }
        try? await client.removeAccount(accountId: peer)
        let imported = try await client.request("import_vcard_contents", [account, vcard], as: [Int].self)
        return try #require(imported.first)
    }

    @MainActor @Test func groupDescriptionAndPastMembersLoadAndUpdate() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = try CoreSession(directory: directory).client
        let account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "demo@example.invalid"], as: CoreNull.self)
        let alice = try await Self.makeKeyContact(client, into: account, address: "alice@example.invalid", name: "Alice")
        let bob = try await Self.makeKeyContact(client, into: account, address: "bob@example.invalid", name: "Bob")
        let group = try await client.request("create_group_chat", [account, "Design", false], as: Int.self)
        _ = try await client.request("add_contact_to_chat", [account, group, alice], as: CoreNull.self)
        _ = try await client.request("add_contact_to_chat", [account, group, bob], as: CoreNull.self)
        // Promoting the group records removed contacts as past members.
        _ = try? await client.miscSendTextMessage(accountId: account, chatId: group, text: "Hello team")
        _ = try await client.request("remove_contact_from_chat", [account, group, bob], as: CoreNull.self)

        let store = PeerInfoStore(client: client, accountId: account, chatId: group)
        await store.loadNow(isGroup: true, hasDescription: true)
        #expect(store.members.contains(where: { $0.id == alice }))
        #expect(store.pastMembers.map(\.id) == [bob])

        // Removing/re-adding in an unencrypted promoted group under pseudo-transport updates membership even if SMTP fails.
        try? await store.addMember(bob)
        await store.loadNow(isGroup: true, hasDescription: true)
        #expect(store.pastMembers.isEmpty)
        #expect(store.members.contains(where: { $0.id == bob }))

        // Encrypted groups and channels support descriptions.
        let encryptedGroup = try await client.request("create_group_chat", [account, "Encrypted Team", false], as: Int.self)
        let descStore = PeerInfoStore(client: client, accountId: account, chatId: encryptedGroup)
        await descStore.loadNow(isGroup: true, hasDescription: true)
        #expect(descStore.description == "")
        try await descStore.setDescription("Weekly design notes")
        #expect(descStore.description == "Weekly design notes")
        await descStore.loadNow(isGroup: true, hasDescription: true)
        #expect(descStore.description == "Weekly design notes")
    }

    @Test(arguments: [
        (
            "End-to-end encryption preferred.\nFingerprints:\n\nMe:\nAAAA\n\nAlice:\nBBBB\n\nRelays:\na@one.test\nb@two.test\nc@three.test",
            ["a@one.test", "b@two.test", "c@three.test"]
        ),
        ("No encryption.", []),
        (
            "End-to-end encryption preferred.\nFingerprints:\n\nRelays:\nAAAA\n\nRelays:\nreal@relay.test",
            ["real@relay.test"]
        ),
        (
            "End-to-end encryption preferred.\r\n\r\nRelays:\r\nfirst@one.test\r\nnot an address\r\nsecond@two.test\r\n\r\nOther:\r\nignored@three.test",
            ["first@one.test", "second@two.test"]
        ),
    ])
    func parsesRelayAddressesFromEncryptionInfo(report: String, expected: [String]) {
        #expect(PeerInfoStore.relayAddresses(inEncryptionInfo: report) == expected)
    }

    @Test func mergesPrimaryAddressFirstWithoutCaseInsensitiveDuplicates() {
        #expect(
            PeerInfoStore.addresses(
                primary: "Alice@One.test", relays: ["b@two.test", "alice@one.test", "c@three.test", "B@TWO.TEST"])
                == ["Alice@One.test", "b@two.test", "c@three.test"]
        )
        #expect(
            PeerInfoStore.addresses(primary: "primary@main.test", relays: ["r1@one.test", "r2@two.test"])
                == ["primary@main.test", "r1@one.test", "r2@two.test"]
        )
        #expect(PeerInfoStore.addresses(primary: "only@one.test", relays: []) == ["only@one.test"])
    }

    @MainActor @Test func relayAddressesLoadKeepPreviousOnFailureAndSkipSpecialContacts() async throws {
        let core = RelayInfoCore()
        let store = PeerInfoStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow(isGroup: false, peerId: 1)
        #expect(await core.encryptionInfoRequests == 0)
        #expect(store.relayAddresses.isEmpty)

        await store.loadNow(isGroup: false, peerId: 10)
        #expect(await core.encryptionInfoRequests == 1)
        #expect(store.addresses(primary: "a@one.test") == ["a@one.test", "b@two.test", "c@three.test"])

        await core.setShouldFail(true)
        await store.loadNow(isGroup: false, peerId: 10)
        #expect(store.relayAddresses == ["a@one.test", "b@two.test", "c@three.test"])
    }

    private static func pixel() -> CGImage? {
        CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
}

private actor ProfileFilesCore: CoreClient {
    private var files = [7]
    private var readable = true
    private(set) var reads: [[Int]] = []
    private var sentEvent = false
    nonisolated let messages = FakeChatCore()

    static func msgsChanged(_ id: Int, chatId: Int = 10) -> String {
        #"{"contextId":1,"event":{"kind":"MsgsChanged","chatId":\#(chatId),"msgId":\#(id)}}"#
    }

    func setFiles(_ files: [Int], readable: Bool = true) {
        self.files = files
        self.readable = readable
    }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        if method == "get_chat_media" {
            let listing = params[2] as? String == "File" ? files : []
            return try JSONDecoder().decode(R.self, from: JSONEncoder().encode(listing))
        }
        if method == "get_next_event_batch" {
            defer { sentEvent = true }
            return try JSONDecoder().decode(R.self, from: Data((sentEvent ? "[]" : "[\(Self.msgsChanged(7))]").utf8))
        }
        if method == "get_messages" {
            if !readable { throw CoreError.rpc(code: -1, message: "Read failed") }
            reads.append(params[1] as? [Int] ?? [])
        }
        return try await messages.request(method, params, as: R.self)
    }
}

private actor RelayInfoCore: CoreClient {
    private var shouldFail = false
    private(set) var encryptionInfoRequests = 0
    private let base = FakeChatCore()

    func setShouldFail(_ fail: Bool) { shouldFail = fail }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        if method == "get_contact_encryption_info" {
            encryptionInfoRequests += 1
            if shouldFail { throw CoreError.rpc(code: -1, message: "Read failed") }
            let report = "End-to-end encryption preferred.\n\nRelays:\na@one.test\nb@two.test\nc@three.test"
            let data = try JSONEncoder().encode(report)
            return try JSONDecoder().decode(R.self, from: data)
        }
        return try await base.request(method, params, as: R.self)
    }
}
