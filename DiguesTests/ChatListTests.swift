import Chatmail
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct ChatListTests {
    private func chat(_ id: Int, pinned: Bool, updated: Int = 0, fresh: Int = 0, archived: Bool = false) throws
        -> ChatListStore.Row
    {
        let json = """
            {"id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single","summaryText1":"","summaryText2":"",
             "summaryStatus":0,"freshMessageCounter":\(fresh),"lastUpdated":\(updated),"isGroup":false,"isDeviceTalk":false,"isSelfTalk":false,
             "isArchived":\(archived),"isPinned":\(pinned),"isMuted":false,"isContactRequest":false}
            """
        return .chat(try JSONDecoder().decode(ChatListItem.self, from: Data(json.utf8)))
    }

    @Test func archivedChatsViewDoesNotOverwriteChatsTabReselectHandler() throws {
        let model = AppModel()
        let router = TabRouter(model: model, appearance: AppearanceStore())
        var homeReselectCalls = 0
        router.onReselect = {
            homeReselectCalls += 1
            return true
        }

        let store = ChatListStore(client: ListCore(ids: [], failing: 0), accountId: 1, archived: true)
        let dir = FileManager.default.temporaryDirectory.appending(path: "reselect-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = try CoreSession(directory: dir)
        let host = UIHostingController(
            rootView: ArchivedChatsView(session: session, store: store)
                .environment(\.tabRouter, router)
                .environment(model)
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        #expect(router.onReselect?() == true)
        #expect(homeReselectCalls == 1)
    }

    @Test func unarchiveSwipeUsesUnifiedTrayIcon() throws {
        let store = ChatListStore(client: ListCore(ids: [], failing: 0), accountId: 1)
        let active = try #require(chat(1, pinned: false, archived: false).chat)
        let archived = try #require(chat(2, pinned: false, archived: true).chat)

        let activeSwipes = ChatListRowMenuBuilder.trailingSwipes(for: active, store: store, theme: .classic) { _ in }
        let archivedSwipes = ChatListRowMenuBuilder.trailingSwipes(for: archived, store: store, theme: .classic) { _ in }

        #expect(activeSwipes.first?.systemImage == "archivebox.fill")
        #expect(archivedSwipes.first?.systemImage == "tray.and.arrow.up.fill")
    }

    @Test(
        arguments: [
            (1000, ChatListStore.Connection.waitingForNetwork), (2000, .connecting), (3000, .updating), (4000, nil),
        ] as [(Int, ChatListStore.Connection?)])
    func headerFollowsCoreConnectivity(value: Int, expected: ChatListStore.Connection?) {
        #expect(ChatListStore.Connection(connectivity: value) == expected)
    }

    @Test(
        arguments: [
            (nil, .updating, nil, .seconds(1)), (.connecting, .updating, .milliseconds(100), .zero),
            (.connecting, nil, .milliseconds(300), .milliseconds(700)), (.updating, nil, .seconds(3), .zero),
            (nil, nil, nil, .zero),
        ] as [(ChatListStore.Connection?, ChatListStore.Connection?, Duration?, Duration)])
    func headerSettlesBeforeShowingAndKeepsAStatusReadable(
        current: ChatListStore.Connection?, next: ChatListStore.Connection?, shownFor: Duration?, expected: Duration
    ) {
        #expect(ChatListStore.headerDelay(from: current, to: next, shownFor: shownFor) == expected)
    }

    @Test func hiddenArchiveIsRememberedPerProfile() {
        let key = ChatListStore.archiveHiddenKey(-7)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        ChatListStore(client: ListCore(ids: [], failing: 0), accountId: -7).archiveHidden = true
        #expect(ChatListStore(client: ListCore(ids: [], failing: 0), accountId: -7).archiveHidden)
        #expect(!ChatListStore(client: ListCore(ids: [], failing: 0), accountId: -8).archiveHidden)
    }

    @Test func archivingUpdatesArchiveRowInPlace() throws {
        let old = try chat(9, pinned: false, updated: 5).chat!
        let rows = [
            ChatListStore.Row.archive(unread: 2, names: ["c9"]), try chat(1, pinned: false, updated: 10, fresh: 3),
            try chat(2, pinned: false, updated: 1),
        ]
        let archived = ChatListStore.removing(1, from: rows, archivedTop: [old], archiving: true)
        // Newest archived chat first; the unread count stays (core marks the chat noticed).
        #expect(archived.rows == [.archive(unread: 2, names: ["c1", "c9"]), try chat(2, pinned: false, updated: 1)])
        #expect(archived.archivedTop.map(\.id) == [1, 9])

        let first = ChatListStore.removing(2, from: Array(rows.dropFirst()), archivedTop: [], archiving: true)
        #expect(first.rows.first == .archive(unread: 0, names: ["c2"]))
        let deleted = ChatListStore.removing(2, from: rows, archivedTop: [old], archiving: false)
        #expect(deleted.rows == Array(rows.prefix(2)))
    }

    @Test func patchingChangesOnlyTheGivenChatAndField() throws {
        let rows = [try chat(1, pinned: false, fresh: 2), try chat(2, pinned: false, fresh: 3)]
        let muted = ChatListStore.patching([1], in: rows, ["isMuted": true])
        #expect(muted[0].chat?.isMuted == true)
        #expect(muted[1] == rows[1])
        #expect(ChatListStore.patching([1], in: muted, ["isMuted": false]) == rows)
        #expect(ChatListStore.patching([1, 2], in: rows, ["freshMessageCounter": 0]).map(\.chat?.freshMessageCounter) == [0, 0])
    }

    @Test func aPlaceSentWithoutTextReadsLocationInTheList() async {
        let store = ChatListStore(client: PlaceCore(), accountId: 7)
        await store.load()
        // Chat 1's last message is a place; chat 2's is an empty non-place, which stays as core gave it.
        #expect(store.rows.map(\.chat?.summaryText2) == [String(localized: "Location"), ""])
    }

    @Test(
        arguments: [
            ("File", "", "/tmp/a.tgs", "Animated Emoji__❤️__000.tgs", 4096, String(localized: "Sticker ❤️")),
            ("File", "", "/tmp/b.tgs", "plain.tgs", 4096, String(localized: "Sticker")),
            ("File", "caption", "/tmp/c.tgs", "Duck__😂__000.tgs", 4096, nil),
            ("File", "", "/tmp/d.tgs", "Duck__😂__000.tgs", Int64(StickerSummary.lottieMaxFileBytes + 1), nil),
            ("File", "", "/tmp/e.tgs", "Duck__😂__000.tgs", 0, nil),
            ("Sticker", "", "/tmp/f.webp", "Duck__😂__000.webp", 2048, String(localized: "Sticker 😂")),
            ("Sticker", "caption", "/tmp/f.webp", "Duck__😂__000.webp", 2048, nil),
            ("Sticker", "", "/tmp/g.webp", "000.webp", 2048, String(localized: "Sticker")),
            ("File", "", "/tmp/i.tgs", "Pack__tap here__000.tgs", 4096, String(localized: "Sticker")),
            ("File", "", "/tmp/h.pdf", "doc.pdf", 2048, nil),
        ] as [(String, String, String, String, Int64, String?)])
    func stickerSummaryFormatsAnimatedAndStaticStickers(
        viewType: String, text: String, file: String, fileName: String, fileBytes: Int64, expected: String?
    ) {
        let result = StickerSummary.summary(
            viewType: viewType, text: text, file: file, fileName: fileName, fileMime: nil, fileBytes: fileBytes)
        #expect(result == expected)
    }

    @Test func stickerSummariesAreEnrichedInOneBatchAndCached() async {
        let core = StickerListCore()
        let store = ChatListStore(client: core, accountId: 7)
        await store.load()
        #expect(
            store.rows.map(\.chat?.summaryText2) == [
                String(localized: "Sticker ❤️"),
                String(localized: "Sticker"),
                String(localized: "Sticker 😂"),
                "📎 Duck__😂__000.tgs – caption",
                "📎 Duck__😂__000.tgs",
                "📎 Big__🔥__000.tgs",
            ])
        #expect(core.getMessagesCalls == 1)

        await store.load()
        #expect(core.getMessagesCalls == 1)
    }

    @Test func mediaPreviewEnrichesPhotosVideosGifsAndImageFiles() async {
        let core = MediaPreviewListCore()
        let store = ChatListStore(client: core, accountId: 7)
        await store.load()

        #expect(
            store.rows.map(\.chat?.summaryText2) == [
                String(localized: "Photo"),
                "Cotxe Carrer 66%",
                String(localized: "Video"),
                "Clip caption",
                String(localized: "GIF"),
                "Forwarded: \(String(localized: "Photo"))",
                "photo.png",
                "Alice reacted 👍 to \"📷 Image\"",
                "📷 Image",  // draft
                "📎 notes.pdf",
            ])

        #expect(store.mediaPreview(for: 1) == ChatListMediaPreview(file: "/tmp/p1.jpg", isVideo: false, showsPlayIcon: false))
        #expect(store.mediaPreview(for: 2) == ChatListMediaPreview(file: "/tmp/p2.jpg", isVideo: false, showsPlayIcon: false))
        #expect(store.mediaPreview(for: 3) == ChatListMediaPreview(file: "/tmp/v1.mp4", isVideo: true, showsPlayIcon: true))
        #expect(store.mediaPreview(for: 4) == ChatListMediaPreview(file: "/tmp/v2.mp4", isVideo: true, showsPlayIcon: true))
        #expect(store.mediaPreview(for: 5) == ChatListMediaPreview(file: "/tmp/g1.gif", isVideo: false, showsPlayIcon: false))
        #expect(store.mediaPreview(for: 6) == ChatListMediaPreview(file: "/tmp/p3.jpg", isVideo: false, showsPlayIcon: false))
        #expect(store.mediaPreview(for: 7) == ChatListMediaPreview(file: "/tmp/f1.png", isVideo: false, showsPlayIcon: false))
        // Reaction overlay, draft, and non-image PDF get no thumbnail.
        #expect(store.mediaPreview(for: 8) == nil)
        #expect(store.mediaPreview(for: 9) == nil)
        #expect(store.mediaPreview(for: 10) == nil)
        #expect(core.getMessagesCalls == 1)

        // Second reload uses the cache without hitting get_messages again.
        await store.load()
        #expect(core.getMessagesCalls == 1)

        // When a reaction arrives on the same lastMessageId, the cached media preview is invalidated.
        core.chat1Summary = "Bob reacted ❤️ to \"📷 Image\""
        await store.load()
        #expect(store.rows.first?.chat?.summaryText2 == "Bob reacted ❤️ to \"📷 Image\"")
        #expect(store.mediaPreview(for: 1) == nil)
    }

    @Test(
        arguments: [
            ("Gif", "funny cat", "/tmp/a.gif", "a.gif", "image/gif", false, "Done", "GIF – funny cat", "funny cat"),
            ("File", "my scan", "/tmp/a.png", "photo.png", "image/png", false, "Done", "📎 photo.png – my scan", "my scan"),
            ("File", "", "/tmp/a.svg", "icon.svg", "image/svg+xml", false, "Done", "📎 icon.svg", nil),
            ("Image", "", "/tmp/a.jpg", "a.jpg", "image/jpeg", false, "Available", "📷 Image", nil),
            ("Image", "", "/tmp/a.jpg", "a.jpg", "image/jpeg", true, "Done", "📷 Image", nil),
        ] as [(String, String, String, String, String, Bool, String, String, String?)])
    func mediaSummaryHandlesEdgeCases(
        viewType: String, text: String, file: String, fileName: String, mime: String, forwarded: Bool,
        downloadState: String, coreSummary: String, expectedText: String?
    ) throws {
        let json = """
            {"id":1,"chatId":1,"fromId":1,"text":"\(text)","state":20,"timestamp":1,"sortTimestamp":1,\
            "receivedTimestamp":1,"file":"\(file)","fileName":"\(fileName)","fileMime":"\(mime)",\
            "isForwarded":\(forwarded),"downloadState":"\(downloadState)",\
            "sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},\
            "viewType":"\(viewType)","dimensionsWidth":100,"dimensionsHeight":100,"isInfo":false,\
            "systemMessageType":"Unknown"}
            """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        let result = ChatListMediaSummary.preview(for: message, coreSummary: coreSummary)
        #expect(result?.text == expectedText)
    }

    @Test func pinningMovesTheChatWhereCoreListsIt() throws {
        let rows = [
            ChatListStore.Row.archive(unread: 0, names: []), try chat(1, pinned: true, updated: 5),
            try chat(2, pinned: false, updated: 9), try chat(3, pinned: false, updated: 4),
        ]
        let pinned = try #require(ChatListStore.pinning(3, true, in: rows))
        #expect(pinned.map(\.id) == ["archive", "chat-1", "chat-3", "chat-2"])
        #expect(pinned[2].chat?.isPinned == true)
        let unpinned = try #require(ChatListStore.pinning(1, false, in: rows))
        #expect(unpinned.map(\.id) == ["archive", "chat-2", "chat-1", "chat-3"])
    }

    @Test func pinnedChatsFollowTheDraggedOrderAndNewPinsGoFirst() throws {
        let rows = [
            ChatListStore.Row.archive(unread: 0, names: []), try chat(1, pinned: true), try chat(2, pinned: true),
            try chat(3, pinned: true), try chat(4, pinned: false),
        ]
        #expect(ChatListStore.ordering(rows, pinnedBy: []) == rows)
        // 3 is not in the saved order (pinned on another device), 9 is no longer pinned.
        let ordered = ChatListStore.ordering(rows, pinnedBy: [2, 9, 1])
        #expect(ordered.map(\.id) == ["archive", "chat-3", "chat-2", "chat-1", "chat-4"])
    }

    @Test func dateFormatTodayWeekYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_GB")
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        func format(daysAgo: Int) -> String {
            ChatListDate.format(
                calendar.date(byAdding: .day, value: -daysAgo, to: now)!, now: now, calendar: calendar, locale: locale)
        }
        #expect(format(daysAgo: 0) == "12:00")
        #expect(format(daysAgo: 1) == "Sun")
        #expect(format(daysAgo: 30) == "31/10")
        #expect(format(daysAgo: 400) == "26/10/25")
    }

    @Test func contactStatus() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12, minute: 0))!
        let locale = Locale(identifier: "en_GB")
        let stamp = Int64(now.timeIntervalSince1970)
        #expect(ContactStatus.text(lastSeen: 0, now: now, calendar: calendar, locale: locale) == nil)
        #expect(ContactStatus.text(lastSeen: stamp - 30, now: now, calendar: calendar, locale: locale) == "last seen just now")
        #expect(
            ContactStatus.text(lastSeen: stamp - 120, now: now, calendar: calendar, locale: locale) == "last seen 2 minutes ago")
        #expect(
            ContactStatus.text(lastSeen: stamp - 3 * 3600, now: now, calendar: calendar, locale: locale)
                == "last seen today at 9:00")
    }

    @Test func contactStatusAroundMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 0, minute: 10))!
        func status(minutesAgo: Int) -> String? {
            ContactStatus.text(
                lastSeen: Int64(now.timeIntervalSince1970) - Int64(minutesAgo * 60), now: now,
                calendar: calendar, locale: Locale(identifier: "en_GB"))
        }
        #expect(status(minutesAgo: 20) == "last seen 20 minutes ago")
        #expect(status(minutesAgo: 70) == "last seen yesterday at 23:00")
        #expect(status(minutesAgo: 25 * 60) == "last seen 28/11/2026")
    }

    @Test(.timeLimit(.minutes(1))) func replacingHomeSearchRejectsStaleHitsAndKeepsOlderMatchesReachable() async throws {
        let suite = "HomeSearchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let core = HomeSearchCore()
        let search = ChatListSearch(client: core, accountId: 7, defaults: defaults)
        core.messages.hold("oldSearch#1")
        search.query = "old"
        let old = Task { await search.load() }
        try await core.messages.waitUntilHeld("oldSearch#1")
        defer { core.messages.release("oldSearch#1") }

        search.query = "new"
        await search.load()
        let first = try #require(search.hits.first)
        #expect(first.id == 40)
        #expect(first.chat.id == first.message.chatId)
        #expect(search.chats?.map(\.id) == [10])
        #expect(!search.remaining.isEmpty)
        await search.loadNextPage()
        core.messages.release("oldSearch#1")
        await old.value
        #expect(search.failure == nil)
        #expect(search.remaining.isEmpty)
        #expect(search.hits.map(\.id) == Array((1...40).reversed()))
    }

    @Test(arguments: ["new@example.org", "peer10@example.org", "blocked@example.org", "shared"])
    func homeSearchNeverOffersUnencryptedNewChatsAndResolvesKnownContacts(query: String) async throws {
        let suite = "HomeSearchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let search = ChatListSearch(client: HomeSearchCore(), accountId: 7, defaults: defaults)
        search.query = query
        await search.load()
        #expect(search.failure == nil)
        #expect(search.newAddress == nil)
        if query == "peer10@example.org" { #expect(search.contacts.map(\.id) == [10]) }
    }

    @Test func openingAnAddressRechecksBlocksAndUsesTheExistingContactID() async throws {
        let core = HomeSearchCore()
        let store = ContactsStore(client: core, accountId: 7)
        #expect(try await store.chatId(forAddress: "BLOCKED@example.org") == nil)
        #expect(core.messages.calls("create_chat_by_contact_id") == 0)
        #expect(try await store.chatId(forAddress: "peer10@example.org") == 42)
        #expect(core.messages.calls("create_chat_by_contact_id") == 1)
    }

    @Test func refiningHomeSearchKeepsVerifiedRowsAndTheSelectedScope() async throws {
        let suite = "HomeSearchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let search = ChatListSearch(client: HomeSearchCore(), accountId: 7, defaults: defaults)
        search.query = "1"
        await search.load()
        search.scope = .messages

        search.query = "10"
        #expect(search.hits.map(\.id) == [10])
        #expect(search.chats?.map(\.id) == [10])
        #expect(search.scope == .messages)
        #expect(!search.finished)
        await search.load()
        #expect(search.hits.map(\.id) == [10])
        #expect(search.scope == .messages)
        search.query = "unrelated"
        #expect(search.hits.isEmpty && search.scope == .messages)
        search.query = ""
        #expect(search.scope == .messages)
    }

    @Test func homeSearchDeduplicatesPeople() async throws {
        let suite = "HomeSearchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let core = HomeSearchCore()
        let home = ChatListStore(client: core, accountId: 7)
        let search = ChatListSearch(client: core, accountId: 7, defaults: defaults)
        search.remember(try #require(chat(10, pinned: false).chat))
        _ = try #require(search.recents(in: home).first)
        search.query = "shared"
        await search.load()
        #expect(search.failure == nil)
        #expect(search.chats?.map(\.id) == [10])
        #expect(search.contacts.map(\.id) == [10])
        #expect(search.hits.map(\.id) == [10])
    }

    @Test func aContactAndItsChatUseTheSameAvatarGradientDespiteDifferentLocalIDs() {
        let contact = DiguesAvatarPalette.gradient(for: 11, coreColor: "#2a9ef1")
        let chat = DiguesAvatarPalette.gradient(for: 12, coreColor: "#2A9EF1")
        #expect(contact.top == chat.top && contact.bottom == chat.bottom)
        #expect(contact.bottom == DiguesAvatarPalette.peerGradients[5].bottom)
        #expect(DiguesAvatarPalette.gradient(for: 11, coreColor: nil).bottom == DiguesAvatarPalette.gradient(for: 11).bottom)
    }

    @Test func changedMessagesRefreshOnlyTheProfileBeingSearched() async throws {
        let suite = "HomeSearchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let core = HomeSearchCore()
        let search = ChatListSearch(client: core, accountId: 7, defaults: defaults)
        func changed(account: Int) throws -> CoreEvent {
            let json = #"{"contextId":\#(account),"event":{"kind":"MsgsChanged","chatId":10,"msgId":1}}"#
            return try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8))
        }

        core.messages.setIds([1])
        search.query = "1"
        await search.load()
        try #require(search.hits.map(\.id) == [1])
        search.handle(try changed(account: 8))
        #expect(search.finished)
        core.messages.setIds([21])
        search.handle(try changed(account: 7))
        #expect(!search.finished)
        await search.load()
        #expect(search.hits.map(\.id) == [21])
    }

    @Test func recentSearchDestinationsStayInTheirProfileAndCanBeCleared() throws {
        let suite = "HomeSearchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let core = HomeSearchCore()
        func search(_ account: Int) -> ChatListSearch { ChatListSearch(client: core, accountId: account, defaults: defaults) }
        let first = search(1), other = search(2)
        let a = try #require(chat(7, pinned: false).chat)
        let b = try #require(chat(8, pinned: false).chat)
        first.remember(a)
        first.remember(b)
        first.remember(a)
        other.remember(b)
        #expect(search(1).recentIDs == [7, 8])
        first.clearRecent()
        #expect(search(1).recentIDs.isEmpty)
        #expect(search(2).recentIDs == [8])
    }

    @Test(.timeLimit(.minutes(1))) func aBatchHidesItsChatsAndRestoresOnlyWhatCoreKept() async throws {
        let store = ChatListStore(client: ListCore(ids: [1, 2, 3], failing: 2), accountId: 1)
        await store.load()
        store.delete([1, 2])
        #expect(store.rows.map(\.id) == ["chat-3"])
        await store.load()  // core still lists both: they stay hidden
        #expect(store.rows.map(\.id) == ["chat-3"])
        while store.rows.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.rows.map(\.id) == ["chat-2", "chat-3"])
    }

    /// Chats 11 and 12 (a group), the archive link (6) and archived chat 21.
    @Test func anEventReadsOnlyTheChatsItCanHaveChanged() async throws {
        let core = ItemReadsCore()
        let store = ChatListStore(client: core, accountId: 7)
        func send(_ kind: String, chatId: String? = nil, account: Int = 7) async throws -> Set<Int> {
            let fields = (chatId.map { ",\"chatId\":\($0),\"msgId\":0" } ?? "") + ",\"n\":1"
            let json = "{\"contextId\":\(account),\"event\":{\"kind\":\"\(kind)\"\(fields)}}"
            store.handle(try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8)))
            await store.refresh().value
            return await core.takeReads()
        }
        func unread(_ id: Int) -> Int? { store.item(id)?.freshMessageCounter }

        await store.reload().value
        #expect(await core.takeReads() == [6, 11, 12, 21])
        await core.setUnread(3)
        #expect(try await send("ChatlistItemChanged", chatId: "11") == [6, 11])
        #expect(unread(11) == 3 && unread(12) == 0)
        #expect(try await send("IncomingMsg", chatId: "21") == [6, 21])
        #expect(store.archivedChats.first?.freshMessageCounter == 3)
        #expect(try await send("ContactsChanged") == [6, 12])
        #expect(try await send("ChatlistChanged") == [6])
        await core.setActive([13, 11])
        #expect(try await send("ChatlistChanged") == [6, 13])
        await core.setActive([13, 11, 12])  // back after leaving the list: its old item is not reused
        #expect(try await send("ChatlistChanged") == [6, 12])

        let all: Set = [6, 11, 12, 13, 21]
        #expect(try await send("ChatlistItemChanged", chatId: "null") == all)
        #expect(try await send("MsgsChanged", chatId: "0") == all)
        #expect(try await send("EventChannelOverflow", account: 0) == all)
        await store.reload().value
        #expect(await core.takeReads() == all)

        // A failed load leaves its chats to be read by the next one.
        await core.setUnread(5)
        await core.setFailing(true)
        _ = try await send("MsgsNoticed", chatId: "11")
        #expect(store.error != nil && unread(11) == 3)
        await core.setFailing(false)
        #expect(try await send("ChatlistChanged") == [6, 11])
        #expect(store.error == nil && unread(11) == 5)
    }
}

/// Core double that records which chats' items are read. Chat 12 is a group, 21 is archived.
private actor ItemReadsCore: CoreClient {
    private var active = [11, 12]
    private var unread = 0
    private var failing = false
    private var reads: Set<Int> = []

    func setActive(_ ids: [Int]) { active = ids }
    func setUnread(_ count: Int) { unread = count }
    func setFailing(_ fails: Bool) { failing = fails }
    func takeReads() -> Set<Int> {
        defer { reads = [] }
        return reads
    }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        let json: String
        switch method {
        case "get_chatlist_entries":
            json = params[1] as? Int == 1 ? "[21]" : "\(active + [6])"
        case "get_chatlist_items_by_entries" where !failing:
            let ids = params[1] as? [Int] ?? []
            reads.formUnion(ids)
            json =
                "{"
                + ids.map { id in
                    id == 6
                        ? "\"6\":{\"kind\":\"ArchiveLink\",\"freshMessageCounter\":0}"
                        : """
                        "\(id)":{"kind":"ChatListItem","id":\(id),"name":"c\(id)","color":"#876492",\
                        "chatType":"\(id == 12 ? "Group" : "Single")","summaryText1":"","summaryText2":"hi","summaryStatus":0,\
                        "freshMessageCounter":\(unread),"lastUpdated":0,"isGroup":\(id == 12),"isDeviceTalk":false,\
                        "isSelfTalk":false,"isArchived":\(id == 21),"isPinned":false,"isMuted":false,"isContactRequest":false}
                        """
                }.joined(separator: ",") + "}"
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}

/// Core double for the list: deletes every chat but `failing`.
private actor ListCore: CoreClient {
    private var ids: [Int]
    private let failing: Int

    init(ids: [Int], failing: Int) {
        self.ids = ids
        self.failing = failing
    }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable],
        as: R.Type
    ) async throws -> R {
        let json: String
        switch method {
        case "get_chatlist_entries":
            json = "\(ids)"
        case "get_chatlist_items_by_entries":
            json =
                "{"
                + ids.map { id in
                    """
                    "\(id)":{"kind":"ChatListItem","id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single","dmChatContact":\(id + 4),\
                    "summaryText1":"","summaryText2":"","summaryStatus":0,"freshMessageCounter":0,"lastUpdated":0,"isGroup":false,\
                    "isDeviceTalk":false,"isSelfTalk":false,"isArchived":false,"isPinned":false,"isMuted":false,"isContactRequest":false}
                    """
                }.joined(separator: ",") + "}"
        case "delete_chat":
            try await Task.sleep(for: .milliseconds(50))  // the test reloads meanwhile
            let id = params[1] as? Int ?? -1
            guard id != failing else { throw CoreError.rpc(code: -1, message: "kept") }
            ids.removeAll { $0 == id }
            json = "null"
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}

private struct HomeSearchCore: CoreClient {
    let messages = FakeChatCore()
    let list = ListCore(ids: [10], failing: -1)
    let forcesEncryption: Bool

    init(forcesEncryption: Bool = false) {
        self.forcesEncryption = forcesEncryption
        messages.setIds(Array(1...40))
    }

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        switch method {
        case "get_contacts":
            let query = params[2] as? String
            let ids = query == "shared" ? [14, 10] : []
            let entries = ids.map { id in
                """
                {"id":\(id),"displayName":"Shared name","address":"peer\(id)@example.org","status":"","isBlocked":false,\
                "isBot":false,"e2eeAvail":true,"lastSeen":0}
                """
            }
            let json = "[" + entries.joined(separator: ",") + "]"
            return try JSONDecoder().decode(R.self, from: Data(json.utf8))
        case "create_chat_by_contact_id":
            guard params[1] as? Int == 10 else { throw CoreError.rpc(code: -1, message: method) }
            await messages.checkpoint(method)
            return try JSONDecoder().decode(R.self, from: Data("42".utf8))
        case "lookup_contact_id_by_addr":
            let id: Int? = params[1] as? String == "peer10@example.org" ? 10 : nil
            return try JSONDecoder().decode(R.self, from: JSONEncoder().encode(id))
        case "get_blocked_contacts", "get_contact":
            let blocked = method == "get_blocked_contacts"
            let peer = """
                {"id":10,"displayName":"Peer","address":"\(blocked ? "blocked" : "peer10")@example.org","status":"","isBlocked":\(blocked),\
                "isBot":false,"e2eeAvail":false,"lastSeen":0}
                """
            return try JSONDecoder().decode(R.self, from: Data((blocked ? "[" + peer + "]" : peer).utf8))
        case "check_email_validity":
            return try JSONDecoder().decode(R.self, from: JSONEncoder().encode((params[0] as? String)?.contains("@") == true))
        case "get_config":
            return try JSONDecoder().decode(R.self, from: JSONEncoder().encode(forcesEncryption ? "1" : "0"))
        case "search_messages":
            if params[1] as? String == "old" {
                await messages.checkpoint("oldSearch")
                throw CoreError.rpc(code: -1, message: "old failure")
            }
            let query = params[1] as? String ?? ""
            let all = try await messages.request("get_message_ids", [], as: [Int].self)
            let ids = query == "shared" ? [10] : all.reversed().filter { query == "new" || "m\($0)".contains(query) }
            return try JSONDecoder().decode(R.self, from: JSONEncoder().encode(ids))
        case "get_messages":
            return try await messages.request(method, params, as: R.self)
        default:
            return try await list.request(method, params, as: R.self)
        }
    }
}

/// Core double for two chats whose summaries are empty: chat 1 ends with a place (message 11), chat 2 with message 12.
private struct PlaceCore: CoreClient {
    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        let json: String
        switch method {
        case "get_chatlist_entries":
            json = "[1,2]"
        case "get_chatlist_items_by_entries":
            json =
                "{"
                + [1, 2].map { id in
                    """
                    "\(id)":{"kind":"ChatListItem","id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single",\
                    "summaryText1":"","summaryText2":"","summaryStatus":20,"freshMessageCounter":0,"lastUpdated":0,"isGroup":false,\
                    "isDeviceTalk":false,"isSelfTalk":true,"isArchived":false,"isPinned":false,"isMuted":false,\
                    "isContactRequest":false,"lastMessageId":\(id + 10)}
                    """
                }.joined(separator: ",") + "}"
        case "get_messages":
            json =
                "{"
                + (params[1] as? [Int] ?? []).map { id in
                    """
                    "\(id)":{"kind":"message","id":\(id),"chatId":\(id - 10),"fromId":1,"text":"","state":20,"timestamp":1,\
                    "sortTimestamp":1,"receivedTimestamp":1,"hasLocation":\(id == 11),\
                    "sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},\
                    "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                    """
                }.joined(separator: ",") + "}"
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}

/// Core double exercising `.tgs` stickers, static stickers, captions, drafts and oversized `.tgs` files.
private final class StickerListCore: CoreClient, @unchecked Sendable {
    var getMessagesCalls = 0

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        let json: String
        switch method {
        case "get_chatlist_entries":
            json = "[1,2,3,4,5,6]"
        case "get_chatlist_items_by_entries":
            let rows: [(Int, String, String, Int)] = [
                (1, "📎 Animated Emoji__❤️__000.tgs", "File", 20),
                (2, "📎 plain.tgs", "File", 20),
                (3, "Sticker", "Sticker", 20),
                (4, "📎 Duck__😂__000.tgs – caption", "File", 20),
                (5, "📎 Duck__😂__000.tgs", "File", 19),  // draft
                (6, "📎 Big__🔥__000.tgs", "File", 20),
            ]
            json =
                "{"
                + rows.map { id, summary, type, status in
                    """
                    "\(id)":{"kind":"ChatListItem","id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single",\
                    "summaryText1":"","summaryText2":"\(summary)","summaryStatus":\(status),"freshMessageCounter":0,\
                    "lastUpdated":0,"isGroup":false,"isDeviceTalk":false,"isSelfTalk":false,"isArchived":false,\
                    "isPinned":false,"isMuted":false,"isContactRequest":false,"lastMessageId":\(id + 100),\
                    "lastMessageType":"\(type)"}
                    """
                }.joined(separator: ",") + "}"
        case "get_messages":
            getMessagesCalls += 1
            let specs: [Int: (String, String, String, Int)] = [
                101: ("File", "/tmp/a.tgs", "Animated Emoji__❤️__000.tgs", 4096),
                102: ("File", "/tmp/b.tgs", "plain.tgs", 4096),
                103: ("Sticker", "/tmp/c.webp", "Duck__😂__000.webp", 2048),
                106: ("File", "/tmp/d.tgs", "Big__🔥__000.tgs", 200_000),
            ]
            json =
                "{"
                + (params[1] as? [Int] ?? []).compactMap { id -> String? in
                    guard let (type, file, name, bytes) = specs[id] else { return nil }
                    return """
                        "\(id)":{"kind":"message","id":\(id),"chatId":\(id - 100),"fromId":1,"text":"","state":20,\
                        "timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,"file":"\(file)","fileName":"\(name)",\
                        "fileBytes":\(bytes),"sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},\
                        "viewType":"\(type)","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                        """
                }.joined(separator: ",") + "}"
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}

/// Core double exercising photo, video, GIF, forwarded photo, image file, reaction overlay, draft, and PDF summaries.
private final class MediaPreviewListCore: CoreClient, @unchecked Sendable {
    var getMessagesCalls = 0
    var chat1Summary = "📷 Image"

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        let json: String
        switch method {
        case "get_chatlist_entries":
            json = "[1,2,3,4,5,6,7,8,9,10]"
        case "get_chatlist_items_by_entries":
            let rows: [(Int, String, String, Int)] = [
                (1, chat1Summary, "Image", 20),
                (2, "📷 Cotxe Carrer 66%", "Image", 20),
                (3, "🎥 Video", "Video", 20),
                (4, "🎥 Clip caption", "Video", 20),
                (5, "GIF", "Gif", 20),
                (6, "Forwarded: 📷 Image", "Image", 20),
                (7, "📎 photo.png", "File", 20),
                (8, "Alice reacted 👍 to \"📷 Image\"", "Image", 20),
                (9, "📷 Image", "Image", 19),  // draft
                (10, "📎 notes.pdf", "File", 20),
            ]
            json =
                "{"
                + rows.map { id, summary, type, status in
                    let escaped = summary.replacingOccurrences(of: "\"", with: "\\\"")
                    return """
                        "\(id)":{"kind":"ChatListItem","id":\(id),"name":"c\(id)","color":"#876492","chatType":"Single",\
                        "summaryText1":"","summaryText2":"\(escaped)","summaryStatus":\(status),"freshMessageCounter":0,\
                        "lastUpdated":0,"isGroup":false,"isDeviceTalk":false,"isSelfTalk":false,"isArchived":false,\
                        "isPinned":false,"isMuted":false,"isContactRequest":false,"lastMessageId":\(id + 200),\
                        "lastMessageType":"\(type)"}
                        """
                }.joined(separator: ",") + "}"
        case "get_messages":
            getMessagesCalls += 1
            let specs: [Int: (viewType: String, text: String, file: String, fileName: String, mime: String, forwarded: Bool)] = [
                201: ("Image", "", "/tmp/p1.jpg", "p1.jpg", "image/jpeg", false),
                202: ("Image", "Cotxe Carrer 66%", "/tmp/p2.jpg", "p2.jpg", "image/jpeg", false),
                203: ("Video", "", "/tmp/v1.mp4", "v1.mp4", "video/mp4", false),
                204: ("Video", "Clip caption", "/tmp/v2.mp4", "v2.mp4", "video/mp4", false),
                205: ("Gif", "", "/tmp/g1.gif", "g1.gif", "image/gif", false),
                206: ("Image", "", "/tmp/p3.jpg", "p3.jpg", "image/jpeg", true),
                207: ("File", "", "/tmp/f1.png", "photo.png", "image/png", false),
                208: ("Image", "", "/tmp/p4.jpg", "p4.jpg", "image/jpeg", false),
            ]
            json =
                "{"
                + (params[1] as? [Int] ?? []).compactMap { id -> String? in
                    guard let s = specs[id] else { return nil }
                    return """
                        "\(id)":{"kind":"message","id":\(id),"chatId":\(id - 200),"fromId":1,"text":"\(s.text)","state":20,\
                        "timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,"file":"\(s.file)","fileName":"\(s.fileName)",\
                        "fileMime":"\(s.mime)","isForwarded":\(s.forwarded),"downloadState":"Done",\
                        "sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},\
                        "viewType":"\(s.viewType)","dimensionsWidth":100,"dimensionsHeight":100,"isInfo":false,\
                        "systemMessageType":"Unknown"}
                        """
                }.joined(separator: ",") + "}"
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}
