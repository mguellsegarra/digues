import Chatmail
import Foundation
import Testing

@testable import Digues

@MainActor @Suite(.timeLimit(.minutes(1)))
struct ChatStoreTests {
    @Test func pageStartKeepsAJumpTargetAndContextLoaded() {
        let ids = Array(1...300)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: nil) == 200)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 250) == 200)  // already in the newest page
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 50) == 29)  // 20 rows above id 50 (index 49)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 5) == 0)
        #expect(ChatStore.pageStart(ids, pageSize: 100, including: 999) == 200)  // unknown id: newest page
        #expect(ChatStore.pageStart([1, 2], pageSize: 100, including: nil) == 0)
    }

    @Test func recentlyUsedAppsAreOnlyTheOnesThisProfileSent() async {
        let core = FakeChatCore()
        core.setApp(1, file: "poll.xdc")
        core.setApp(2, file: "stranger.xdc")
        core.setApp(3, file: "poll.xdc")
        core.setIncoming([2])
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let apps = await store.appsInChats()
        #expect(apps.map(\.id) == [3])  // the stranger's app is left out, the repeat counts once
    }

    @Test(arguments: [("aGVsbG8", 5, "hello"), ("aGVsbG8", 4, nil), ("", 5, nil)] as [(String, Int, String?)])
    func fetchDecodesCoreBlobsWithinTheCap(blob: String, maxBytes: Int, expected: String?) async throws {
        let core = FakeChatCore()
        core.setHTTPBlob(blob)  // unpadded, as core sends it
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let url = try #require(URL(string: "https://apps.digues.me/x"))
        let data = try? await store.fetch(url, maxBytes: maxBytes)
        #expect(data.map { String(decoding: $0, as: UTF8.self) } == expected)
    }

    @Test func aVisibleChatMarksItsIncomingMessagesSeen() async {
        let core = FakeChatCore()
        core.setIds([1, 2, 3])
        core.setIncoming([1, 2])
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(core.seen.isEmpty)  // a chat in the background sends no read receipts

        store.isVisible = true
        await store.loadNow()
        #expect(core.seen == [1, 2])
    }

    @Test func theUnreadSeparatorStaysWhereTheChatOpened() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...10))
        core.setIncoming(Set(6...10))
        core.setFresh(10, 5)
        core.setFirstUnread(6)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.opensAtFirstUnread = true
        await store.loadNow()
        #expect(store.unreadBoundaryId == 6)
        let ids = store.historyItems.map(\.id)
        let separator = try #require(ids.firstIndex(of: HistoryItem.unread.id))
        let before = try #require(ids.firstIndex(of: "msg-5")), after = try #require(ids.firstIndex(of: "msg-6"))
        #expect(before < separator && separator < after)

        // Seen on screen now: core has nothing unread left, the separator keeps its place.
        store.isVisible = true
        core.setFirstUnread(nil)
        store.reload()
        await store.loadNow()
        #expect(store.unreadBoundaryId == 6)
        #expect(store.historyItems.contains(.unread))
        #expect(core.calls("get_first_unread_message_of_chat") == 1)
    }

    @Test func aLongBacklogOpensOnThePageAroundTheFirstUnread() async {
        let core = FakeChatCore()
        core.setIds(Array(1...300))
        core.setFresh(10, 251)
        core.setFirstUnread(50)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.opensAtFirstUnread = true
        await store.loadNow()
        #expect(store.messages.first?.id == 30)  // 20 rows of context above it
        #expect(store.hasNewer)
    }

    @Test func theNotifiedMessageArrivingAfterTheFirstLoadStillGetsTheSeparator() async {
        let core = FakeChatCore()
        core.setIds(Array(1...10))
        core.setFresh(10, 0)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.opensAtFirstUnread = true
        await store.loadNow()  // the preload, before the screen shows
        core.setIds(Array(1...11))
        core.setIncoming([11])
        core.setFresh(10, 1)
        core.setFirstUnread(11)
        store.isVisible = true
        store.reload()
        await store.loadNow()
        #expect(store.unreadBoundaryId == 11)
        #expect(store.historyItems.contains(.unread))
    }

    @Test func aFailedUnreadLookupIsAskedAgain() async {
        let core = FakeChatCore()
        core.setIds(Array(1...10))
        core.setFresh(10, 5)
        core.setFirstUnread(6)
        core.failFirstUnread(true)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.opensAtFirstUnread = true
        await store.loadNow()
        #expect(store.unreadBoundaryId == nil)
        core.failFirstUnread(false)
        store.reload()
        await store.loadNow()
        #expect(store.unreadBoundaryId == 6)
    }

    @Test func aBacklogThatFitsTheNewestPageStaysOnIt() async {
        let core = FakeChatCore()
        core.setIds(Array(1...95))
        core.setFresh(10, 85)
        core.setFirstUnread(11)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.opensAtFirstUnread = true
        await store.loadNow()
        #expect(store.messages.first?.id == 1)
        #expect(!store.hasNewer)
    }

    @Test(arguments: [(true, 0), (false, 5)])
    func noUnreadLookupWithoutFreshMessagesOrWhenNotAsked(opens: Bool, fresh: Int) async {
        let core = FakeChatCore()
        core.setIds(Array(1...10))
        core.setFresh(10, fresh)
        core.setFirstUnread(6)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        store.opensAtFirstUnread = opens
        await store.loadNow()
        #expect(core.calls("get_first_unread_message_of_chat") == 0)
        #expect(store.unreadBoundaryId == nil)
        #expect(!store.historyItems.contains(.unread))
    }

    @Test func shortenedTextsShowTheWholeTextCoreKept() async {
        let core = FakeChatCore()
        core.setIds([1, 2, 3])
        core.setText(2, "Long answer [...]", summary: "Long answer, all of it")
        core.setText(3, "Legacy row [...]", summary: "Legacy row")  // stored shortened by an older core
        let store = ChatStore(client: core, accountId: 77, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.text) == ["m1", "Long answer, all of it", "Legacy row [...]"])
        let asked = core.calls("get_message_summary_text")
        #expect(asked == 2)

        store.reload()
        await store.loadNow()
        #expect(store.messages.map(\.text) == ["m1", "Long answer, all of it", "Legacy row [...]"])
        #expect(core.calls("get_message_summary_text") == asked)  // cached for the first frame
    }

    @Test(arguments: [
        (nil, #"forward_messages ["1", "[2, 3]", "20"]"#),
        (1, #"forward_messages ["1", "[2, 3]", "20"]"#),
        (4, #"forward_messages_to_account ["1", "[2, 3]", "4", "20"]"#),
    ])
    func forwardingToAnotherProfileGoesThroughCore(target: Int?, expected: String) async {
        let core = FakeChatCore()
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        #expect(await store.forward([2, 3], to: 20, in: target))
        #expect(core.forwards == [expected])
    }

    @Test func reactionChipsShowUpToThreeReactorsAndReadThemOncePerReactionSet() async throws {
        let core = FakeChatCore()
        core.setIds([1, 2])
        core.setReactions(1, [7: ["👍", "❤️"], 5: ["👍"], 1: ["❤️"], 6: ["❤️"], 8: ["❤️"]])
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        let message = try #require(store.messages.first { $0.id == 1 })
        let reactors = try #require(store.reactors[1])
        let reactions = try #require(message.reactions?.reactions)
        let thumbs = try #require(reactions.first { $0.emoji == "👍" })
        let heart = try #require(reactions.first { $0.emoji == "❤️" })
        #expect(reactors.avatars(for: thumbs)?.map(\.id) == [5, 7])  // in contact order
        #expect(reactors.avatars(for: heart) == nil)  // four reactors: the count
        #expect(store.reactors[2] == nil)
        #expect(core.calls("get_message_reactions") == 1)
        #expect(core.calls("get_contacts_by_ids") == 1)

        store.reload()
        await store.loadNow()
        #expect(store.reactors[1] == reactors)
        #expect(core.calls("get_message_reactions") == 1)  // unchanged reactions reuse the read

        core.setReactions(1, [7: ["👍"], 5: ["👍"], 6: ["👍"]])
        store.reload()
        await store.loadNow()
        let three = try #require(store.messages.first { $0.id == 1 }?.reactions?.reactions.first)
        #expect(store.reactors[1]?.avatars(for: three)?.map(\.displayName) == ["C5", "C6", "C7"])
        #expect(core.calls("get_message_reactions") == 2)
    }

    @Test func aFailedReactorsReadLeavesTheChipsShowingCounts() async throws {
        let core = FakeChatCore()
        core.setIds([1])
        core.setReactions(1, [7: ["👍"], 5: ["👍"]])
        core.failContactsByIds()
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        #expect(store.messages.first { $0.id == 1 }?.reactions != nil)
        #expect(store.reactors[1] == nil)
        #expect(core.calls("get_contacts_by_ids") == 1)
    }

    @Test func partialAttachmentSendReturnsOnlyTheUnsentOnes() async throws {
        let core = FakeChatCore()
        core.failSend(call: 2)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let items = (1...3).map {
            OutgoingAttachment(url: URL(fileURLWithPath: "/tmp/\($0).jpg"), viewtype: "Image", filename: "\($0).jpg")
        }

        let unsent = await store.send(items, caption: "hi")
        #expect(unsent.map(\.id) == items.dropFirst().map(\.id))
        #expect(core.calls("send_msg") == 2)

        let retry = await store.send(unsent, caption: "hi")
        #expect(retry.isEmpty)
        #expect(core.calls("send_msg") == 4)  // items 2 and 3 only
    }

    @Test func removedLinkPreviewStaysOffTheSentMessageOnly() async throws {
        let suite = "ChatStoreTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ChatStore(client: FakeChatCore(), accountId: 1, chatId: 10, linkPreviewDefaults: defaults)
        #expect(await store.send("https://example.org", hidesLinkPreview: true))
        let sent = try #require(store.messages.last?.id)

        #expect(LinkPreviewStore.isHidden(accountId: 1, messageId: sent, in: defaults))
        #expect(!LinkPreviewStore.isHidden(accountId: 2, messageId: sent, in: defaults))
        #expect(!LinkPreviewStore.isHidden(accountId: 1, messageId: -1, in: defaults))  // the pending row's entry is gone
    }

    @Test func aSentLinkPreviewGoesAsThePictureWithTheTextAsCaption() async throws {
        let core = FakeChatCore()
        core.hold("send_msg#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let preview = LinkPreview(
            url: URL(string: "https://example.org")!, site: "example.org", title: "Example", imageFile: "abc.jpg",
            imageWidth: 600, imageHeight: 300)
        let send = Task { await store.send("look https://example.org", linkPreview: preview) }
        try await core.waitUntilHeld("send_msg#1")

        let pending = try #require(store.messages.last)
        #expect(pending.viewType == "Image")
        #expect(pending.file == LinkPreviewStore.directory.appendingPathComponent("abc.jpg").path)
        #expect(pending.dimensionsWidth == 600 && pending.dimensionsHeight == 300)

        core.release("send_msg#1")
        #expect(await send.value)
        let data = try #require(core.sent.first)
        #expect(data.viewtype == "Image")
        #expect(data.file == pending.file)
        #expect(data.text == "look https://example.org")
    }

    @Test func aFailedContactRefreshKeepsTheLoadedProfile() async throws {
        let core = FakeChatCore(singleContactId: 7, failingContactReads: [2])
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        let peer = try #require(store.peer)
        await store.loadNow()
        #expect(core.calls("get_contact") == 2)
        #expect(store.peer == peer)
    }

    @Test func staleReloadDoesNotDropAShownSentMessage() async throws {
        let core = FakeChatCore()
        core.hold("get_messages#1")
        core.hold("get_message_ids#2")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)

        store.reload()
        try await core.waitUntilHeld("get_messages#1")  // the load has read ids [1]
        #expect(await store.send("new"))
        #expect(store.messages.map(\.id) == [2])

        core.release("get_messages#1")
        // The reload queued by the send starts after the stale load ended; the sent message must still be there.
        try await core.waitUntilHeld("get_message_ids#2")
        #expect(store.messages.map(\.id) == [2])
        core.release("get_message_ids#2")
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1, 2])
    }

    @Test func messageSentDuringMediaPreparationSurvivesTheStaleLoad() async throws {
        let core = FakeChatCore()
        core.hold("prepare_media#1")
        core.hold("get_message_ids#2")
        let store = ChatStore(
            client: core, accountId: 1, chatId: 10,
            prepareMedia: { _ in await core.checkpoint("prepare_media") })

        store.reload()
        try await core.waitUntilHeld("prepare_media#1")  // the load has its messages [1] but hasn't assigned them
        #expect(await store.send("new"))
        #expect(store.messages.map(\.id) == [2])
        core.release("prepare_media#1")
        // The stale load must not overwrite the sent message before the follow-up reload runs.
        try await core.waitUntilHeld("get_message_ids#2")
        #expect(store.messages.map(\.id) == [2])
        core.release("get_message_ids#2")
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1, 2])
    }

    @Test func sentTextShowsAsPendingRowThatBecomesTheCoreMessageInPlace() async throws {
        let core = FakeChatCore()
        core.hold("send_msg#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1])

        let send = Task { await store.send("hi") }
        try await core.waitUntilHeld("send_msg#1")
        // Shown before core answers, with the pending (clock) state.
        #expect(store.messages.map(\.id) == [1, -1])
        #expect(store.messages.last?.text == "hi")
        #expect(store.messages.last?.state == 20)
        let pendingKey = HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id

        // A reload while core is still sending keeps the row.
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1, -1])

        core.release("send_msg#1")
        #expect(await send.value)
        #expect(store.messages.map(\.id) == [1, 2])
        // Same row key, so the history reconfigures the cell instead of inserting a new one.
        #expect(HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id == pendingKey)
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1, 2])
        #expect(HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id == pendingKey)
    }

    @Test func aSentMessageAlreadyLoadedNeverSharesItsPendingRowKey() async throws {
        let core = FakeChatCore()
        core.hold("send_msg#1")
        core.hold("get_message#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        let send = Task { await store.send("m2") }
        try await core.waitUntilHeld("send_msg#1")
        let pendingKey = HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id
        // Core stored the message and a load showed it before the send returned: one row, in the pending row's place.
        core.setIds([1, 2])
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1, 2])
        #expect(HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).last?.id == pendingKey)
        core.setIds([1])
        core.release("send_msg#1")

        try await core.waitUntilHeld("get_message#1")
        let keys = HistoryItem.build(store.messages, isGroup: true, rowKeys: store.rowKeys).map(\.id)
        #expect(Set(keys).count == keys.count)
        core.release("get_message#1")
        #expect(await send.value)
        #expect(store.messages.map(\.id) == [1, 2])
    }

    @Test func aDistantJumpLoadsOnePageAndReturningLoadsTheNewestOne() async {
        let core = FakeChatCore()
        core.setIds(Array(1...500))
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(401...500))

        store.include(50)
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(30...129))
        #expect(store.hasNewer)

        // The end of the page moves it on, keeping the rows above the end.
        store.reachedEnd()
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(109...208))

        store.showNewest()
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(401...500))
        #expect(!store.hasNewer)
        core.setIds(Array(1...501))
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(402...501))
    }

    @Test func olderPagesKeepTheirOrderAndProtectTheVisibleMessageWhenTrimming() async {
        let core = FakeChatCore()
        let ids = (1...510).map { $0 * 3 }
        core.setIds(ids)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.hasOlder)
        store.loadOlder()
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(ids.suffix(200)))
        store.protectVisible([ids[250]])
        store.loadOlder()
        await store.loadNow()
        store.loadOlder()
        await store.loadNow()
        #expect(store.messages.map(\.id) == Array(ids[110..<410]))
        #expect(store.hasNewer)
        core.setIds(ids + [2000])
        await store.loadNow()
        #expect(store.messages.last?.id == ids[409])
        store.showNewest()
        await store.loadNow()
        #expect(store.messages.count == 100)
        #expect(store.messages.last?.id == 2000)
    }

    @Test func sendingFromAJumpShowsTheNewestPage() async {
        let core = FakeChatCore()
        core.setIds(Array(1...500))
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        store.include(50)
        await store.loadNow()

        #expect(await store.send("hi"))
        await store.loadNow()
        #expect(!store.hasNewer)
        #expect(store.messages.last?.id == 501)
        #expect(store.messages.first?.id ?? 0 > 400)
    }

    @Test func eventDuringPreloadEndsWithTheNewerState() async throws {
        let core = FakeChatCore()
        core.hold("get_messages#1")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        let preload = Task { await store.loadNow() }
        try await core.waitUntilHeld("get_messages#1")  // the preload has read ids [1]
        core.setIds([1, 2])
        store.reload()
        core.release("get_messages#1")
        await preload.value
        #expect(store.messages.map(\.id) == [1, 2])
        #expect(core.calls("get_message_ids") == 2)  // one trailing refresh
    }

    @Test func draftSeedsOnceAndIsRemovedAfterASend() async {
        let core = FakeChatCore()
        core.setDraft("from a link")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.draft == "from a link")
        await store.loadNow()
        #expect(core.calls("get_draft") == 1)

        core.failSend(call: 1)
        #expect(await store.send("lost") == false)
        #expect(core.calls("remove_draft") == 0)
        #expect(await store.send("from a link"))
        #expect(core.calls("remove_draft") == 1)
        #expect(store.draft == nil)
    }

    @Test func legacyPendingDraftMovesOutOfTheInjectedDefaults() async throws {
        let suite = "ChatStoreTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let drafts = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: drafts)
        }
        defaults.set(Data("{}".utf8), forKey: "pending-draft.1.10")
        let core = FakeChatCore()
        core.setDraft("from core")
        let store = ChatStore(client: core, accountId: 1, chatId: 10, linkPreviewDefaults: defaults, draftDirectory: drafts)
        await store.loadNow()
        #expect(defaults.data(forKey: "pending-draft.1.10") == nil)
        #expect(FileManager.default.fileExists(atPath: drafts.appending(path: "1.10.json").path))
        #expect(store.draft == "from core")
    }

    @Test func missingSenderStillShowsAnAddressOnlyChatAndItsMultilineDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let core = FakeChatCore(singleContactId: 2)
        core.setIds([1])
        core.setSummary(1, "Previous message")
        core.setMissingSender(true)
        let draft = "First line\n" + String(repeating: "A longer draft. ", count: 25) + "Last line"
        core.setDraft(draft)
        let drafts = directory.appending(path: "drafts")
        let store = ChatStore(client: core, accountId: 1, chatId: 10, draftDirectory: drafts)
        await store.loadNow()
        #expect(store.chat?.name == "G")
        #expect(store.hasReadDraft && store.draft == draft)
        #expect(store.draftReadError == nil && store.historyReadError == nil)
        #expect(
            store.historyItems.contains { item in
                guard case .recovered(let message) = item else { return false }
                return message.id == 1 && message.text == "Previous message" && message.outgoing
            })
        #expect(!store.historyItems.contains(.unread))  // nothing unread, not even after a recovered row
        let edited = draft + "!"
        #expect(await store.saveDraft(edited, replyingTo: nil))
        // The edit waiting for core stays out of backups.
        #expect(try drafts.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let reopened = ChatStore(client: core, accountId: 1, chatId: 10, draftDirectory: drafts)
        await reopened.loadNow()
        #expect(reopened.draft == edited)
        core.setMissingSender(false)
        await reopened.loadNow()
        #expect(reopened.messages.first?.id == 1)
        #expect(try await core.getDraft(accountId: 1, chatId: 10)?.text == edited)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: drafts.path))?.isEmpty != false)
    }

    @Test(arguments: ["", "typed before retry"])
    func failedDraftReadKeepsTheOriginalUntilRetry(_ typed: String) async {
        let core = FakeChatCore(failingDraftRead: true)
        core.setDraft("still here")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(!store.hasReadDraft && store.draftReadError != nil)
        #expect(await !store.saveDraft(typed, replyingTo: nil))
        #expect(core.calls("get_draft") == 1)
        #expect(core.calls("misc_set_draft") == 0 && core.calls("remove_draft") == 0)
        await store.loadNow()
        #expect(store.hasReadDraft && store.draft == "still here")
        #expect(store.draftReadError == nil)
    }

    @Test func leavingSavesTheDraftOnlyWhenItChanged() async {
        let core = FakeChatCore()
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        await store.saveDraft("  ", replyingTo: nil)
        #expect(core.calls("misc_set_draft") == 0 && core.calls("remove_draft") == 0)
        await store.saveDraft("half typed ", replyingTo: nil)
        await store.saveDraft("half typed", replyingTo: nil)
        #expect(core.calls("misc_set_draft") == 1)
        #expect(store.draft == "half typed")

        await store.saveDraft("", replyingTo: nil)
        #expect(core.calls("remove_draft") == 1)
        #expect(store.draft == nil)
    }

    @Test func failedSendRemovesThePendingRow() async throws {
        let core = FakeChatCore()
        core.failSend(call: 1)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.id) == [1])

        #expect(await store.send("lost") == false)
        #expect(store.messages.map(\.id) == [1])
        #expect(store.error != nil)
    }

    @Test func sendingRequestsScrollToNewestButEditingDoesNot() async throws {
        let core = FakeChatCore()
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        let existing = try #require(store.messages.first)
        #expect(store.scrollToNewestRevision == 0)

        #expect(await store.send("edited", mode: .edit(existing)))
        #expect(store.scrollToNewestRevision == 0)

        #expect(await store.send("new message"))
        #expect(store.scrollToNewestRevision == 1)

        #expect(await store.sendLocation(latitude: 41.387, longitude: 2.17))
        #expect(store.scrollToNewestRevision == 2)
    }

    @Test func saveAndUnsaveTrackOriginalLinkAndCrossChatQuoteDraftLoads() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = try CoreSession(directory: directory).client
        let account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "demo@example.invalid"], as: CoreNull.self)
        let alice = try await PeerInfoTests.makeKeyContact(
            client, into: account, address: "alice@example.invalid", name: "Alice")
        let group = try await client.request("create_group_chat", [account, "Team", false], as: Int.self)
        _ = try await client.request("add_contact_to_chat", [account, group, alice], as: CoreNull.self)
        _ = try? await client.miscSendTextMessage(accountId: account, chatId: group, text: "Remember this")

        let groupStore = ChatStore(
            client: client, accountId: account, chatId: group, draftDirectory: directory.appending(path: "d1"))
        await groupStore.loadNow()
        let message = try #require(groupStore.messages.first(where: { $0.text == "Remember this" }))
        let msgId = message.id
        #expect(groupStore.saveLinks[msgId] == nil)

        await groupStore.save(message)
        await groupStore.loadNow()
        let savedId = try #require(groupStore.saveLinks[msgId]?.savedMessageId)

        let selfChat = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)
        let savedStore = ChatStore(
            client: client, accountId: account, chatId: selfChat, draftDirectory: directory.appending(path: "d2"))
        await savedStore.loadNow()
        #expect(savedStore.saveLinks[savedId]?.originalMsgId == msgId)

        await groupStore.unsave(message)
        await groupStore.loadNow()
        #expect(groupStore.saveLinks[msgId]?.savedMessageId == nil)
        #expect(groupStore.messages.contains(where: { $0.id == msgId }))
        await savedStore.loadNow()
        #expect(!savedStore.messages.contains(where: { $0.id == savedId }))

        let privateChat = try await client.request("create_chat_by_contact_id", [account, alice], as: Int.self)
        try await client.setDraft(accountId: account, chatId: privateChat, text: "Keep this text", quotedMessageId: nil)
        #expect(
            await ChatStore.preparePrivateReplyDraft(
                client: client, accountId: account, privateChatId: privateChat, quotedMessageId: msgId))
        let privateStore = ChatStore(
            client: client, accountId: account, chatId: privateChat, draftDirectory: directory.appending(path: "d3"))
        await privateStore.loadNow()
        #expect(privateStore.draft == "Keep this text")
        #expect(privateStore.draftReply?.id == msgId)
        #expect(privateStore.draftReply?.chatId == group)

        let failingCore = FakeChatCore(failingDraftRead: true)
        failingCore.setDraft("must survive")
        #expect(
            await !ChatStore.preparePrivateReplyDraft(
                client: failingCore, accountId: 1, privateChatId: 10, quotedMessageId: msgId))
        #expect(failingCore.calls("misc_set_draft") == 0)

        let pending = try #require(ChatMessage.pending(id: -1, chatId: privateChat, text: "Private reply", replyingTo: message))
        #expect(pending.quote?.chatId == group)
    }

    @Test(arguments: [
        ("Image", "\"file\":\"/tmp/a.jpg\",", "📷 Image", "/tmp/a.jpg"),
        ("Gif", "\"file\":\"/tmp/a.gif\",", "GIF", "/tmp/a.gif"),
        ("File", "\"fileName\":\"notes.pdf\",", "📎 notes.pdf", nil),
        ("Image", "\"isForwarded\":true,", "Forwarded: 📷 Image", nil),
    ])
    func aSendingReplyQuotesWhatCoreWill(viewType: String, extra: String, text: String, image: String?) throws {
        let quoted = try quotable(viewType: viewType, extra: extra)
        let pending = try #require(ChatMessage.pending(id: -1, chatId: 1, text: "Nice", replyingTo: quoted))
        // Core's English stock strings: the test host runs in English.
        #expect(pending.quote?.text == text)
        #expect(pending.quote?.image == image)
    }

    @Test(arguments: [
        ("Vcard", "", "Unknown", nil, "👤 Alice"),
        ("Call", "", "Unknown", CallInfo(hasVideo: false, state: .completed(seconds: 3)), "📞 Outgoing audio call"),
        ("Call", "", "Unknown", CallInfo(hasVideo: true, state: .missed), "🎥 Missed call"),
        ("Call", "", "Unknown", nil, "📞 Outgoing audio call"),
        ("Text", "", "LocationOnly", nil, "Location"),
    ])
    func aQuotedContactCallOrLocationReadsLikeCoresSummary(
        viewType: String, extra: String, system: String, call: CallInfo?, text: String
    ) throws {
        let quoted = try quotable(viewType: viewType, extra: extra, system: system)
        #expect(quoted.quotedText(contactName: "Alice", call: call) == text)
    }

    @Test func chunkedMessageFetchPreservesPageOrder() async {
        let core = FakeChatCore()
        let ids = Array(1...65)
        core.setIds(ids)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.messages.map(\.id) == ids)
        #expect(core.calls("get_messages") == 3)
    }

    @Test func malformedMessageInBatchFallsBackWithoutFailingThePage() async {
        let core = FakeChatCore()
        core.setIds([1, 2, 3])
        core.setMalformed([2])
        core.setSummary(2, "Recovered text")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()
        #expect(store.historyReadError == nil)
        #expect(store.messages.map(\.id) == [1, 3])
        #expect(
            store.historyItems.contains { item in
                guard case .recovered(let message) = item else { return false }
                return message.id == 2 && message.text == "Recovered text"
            })
    }

    @Test func loadingAnAvailableAttachmentLeavesAutoDownloadToCore() async throws {
        let core = FakeChatCore()
        core.setDownloadState(1, "Available")
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        let message = try #require(store.messages.first)
        #expect(message.downloadState == "Available")
        #expect(core.calls("download_full_message") == 0)

        await store.download(message)
        #expect(core.calls("download_full_message") == 1)
    }

    @Test func deleteForAllWherePossibleSplitsMixedBatchAndSkipsUnencryptedAndUnloaded() async {
        let core = FakeChatCore()
        core.setIds([1, 2, 3, 4])
        core.setIncoming([2])
        core.setUnencrypted([3])
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        let byId = Dictionary(uniqueKeysWithValues: store.messages.map { ($0.id, $0) })
        #expect(byId[1].map(store.canDeleteForAll) == true)
        #expect(byId[2].map(store.canDeleteForAll) == false)
        #expect(byId[3].map(store.canDeleteForAll) == false)
        #expect(byId[4].map(store.canDeleteForAll) == true)

        // Id 99 is not loaded, so it falls back to local deletion alongside incoming and unencrypted rows.
        // Negative pending ids are ignored rather than sent to core's u32 RPC.
        let ok = await store.deleteForAllWherePossible([1, 2, 3, 4, 99, -1])
        #expect(ok)
        #expect(core.deletedForAll == [[1, 4]])
        #expect(core.deletedForMe == [[2, 3, 99]])
    }

    @Test func deleteForAllWherePossibleSkipsLocalBatchWhenDeleteForAllFails() async {
        let core = FakeChatCore()
        core.setIds([1, 2])
        core.setIncoming([2])
        core.failDeleteForAll(true)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        let ok = await store.deleteForAllWherePossible([1, 2])
        #expect(!ok)
        #expect(core.deletedForAll.isEmpty)
        #expect(core.deletedForMe.isEmpty)
    }

    @Test(arguments: [
        (true, false, true),
        (false, true, true),
        (false, false, false),
    ])
    func privateOrReadOnlyChatsNeverCallDeleteMessagesForAll(
        isSelfTalk: Bool, isDeviceChat: Bool, canSend: Bool
    ) async throws {
        let core = FakeChatCore()
        core.setIds([1])
        core.setChatFlags(isSelfTalk: isSelfTalk, isDeviceChat: isDeviceChat, canSend: canSend)
        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        let message = try #require(store.messages.first)
        #expect(!store.canDeleteForAll(message))
        #expect(store.isPrivateChat == (isSelfTalk || isDeviceChat))

        let ok = await store.deleteForAllWherePossible([1])
        #expect(ok)
        #expect(core.deletedForAll.isEmpty)
        #expect(core.deletedForMe == [[1]])
    }

    private func quotable(viewType: String, extra: String, system: String = "Unknown") throws -> ChatMessage {
        try JSONDecoder().decode(
            ChatMessage.self,
            from: Data(
                """
                {"id":7,"chatId":1,"fromId":1,"text":"","state":26,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
                 "sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},"viewType":"\(viewType)",
                 \(extra)"dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"\(system)"}
                """.utf8))
    }
}
