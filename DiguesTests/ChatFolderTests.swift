import Chatmail
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct ChatFolderTests {
    private func makeChat(
        id: Int,
        name: String = "Chat",
        chatType: String = "Single",
        unread: Int = 0,
        muted: Bool = false,
        archived: Bool = false,
        request: Bool = false,
        selfTalk: Bool = false,
        deviceTalk: Bool = false
    ) throws -> ChatListItem {
        let json = """
            {"id":\(id),"name":"\(name)","color":"#5A8DEE","chatType":"\(chatType)","summaryText1":"",\
            "summaryText2":"Hi","summaryStatus":13,"freshMessageCounter":\(unread),"isGroup":\(chatType == "Group"),\
            "isDeviceTalk":\(deviceTalk),"isSelfTalk":\(selfTalk),"isArchived":\(archived),"isPinned":false,\
            "isMuted":\(muted),"isContactRequest":\(request)}
            """
        return try JSONDecoder().decode(ChatListItem.self, from: Data(json.utf8))
    }

    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-folder-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func recommendedPresetsMatchExpectedChats() throws {
        let contactUnread = try makeChat(id: 1, name: "Marta", chatType: "Single", unread: 2, muted: false)
        let groupMutedUnread = try makeChat(id: 2, name: "Família", chatType: "Group", unread: 5, muted: true)
        let contactRead = try makeChat(id: 3, name: "Lluís", chatType: "Single", unread: 0, muted: false)
        let channelMuted = try makeChat(id: 4, name: "News", chatType: "InBroadcast", unread: 0, muted: true)

        let unread = RecommendedChatFolder.unread.makeFolder()
        #expect(unread.matches(contactUnread))
        #expect(unread.matches(groupMutedUnread))
        #expect(!unread.matches(contactRead))

        let personal = RecommendedChatFolder.personal.makeFolder()
        #expect(personal.matches(contactUnread))
        #expect(personal.matches(contactRead))
        #expect(!personal.matches(groupMutedUnread))
        #expect(!personal.matches(channelMuted))

        let unmuted = RecommendedChatFolder.unmuted.makeFolder()
        #expect(unmuted.matches(contactUnread))
        #expect(unmuted.matches(contactRead))
        #expect(!unmuted.matches(groupMutedUnread))
        #expect(!unmuted.matches(channelMuted))

        let muted = RecommendedChatFolder.muted.makeFolder()
        #expect(muted.matches(groupMutedUnread))
        #expect(muted.matches(channelMuted))
        #expect(!muted.matches(contactUnread))
        #expect(!muted.matches(contactRead))
    }

    @Test func explicitIncludeAndExcludeOverrideCategories() throws {
        let marta = try makeChat(id: 10, name: "Marta", chatType: "Single", unread: 0, muted: true)
        let group = try makeChat(id: 11, name: "Work", chatType: "Group", unread: 3, muted: false)

        var folder = ChatFolder(
            title: "Focus",
            includeCategories: [.groups],
            excludeCategories: [.muted]
        )
        #expect(!folder.matches(marta))
        #expect(folder.matches(group))

        // Explicitly including a muted chat overrides excluded category.
        folder.include(marta)
        #expect(folder.matches(marta))

        // Explicitly excluding a category-matched chat overrides included category.
        folder.exclude(group)
        #expect(!folder.matches(group))
    }

    @Test func crossDeviceChatKeysMatchDifferentLocalIds() throws {
        let onPhone = try makeChat(id: 14, name: "Marta Albiol", chatType: "Single")
        let onMac = try makeChat(id: 99, name: "Marta Albiol", chatType: "Single")

        var folder = ChatFolder(title: "Família")
        folder.include(onPhone)
        #expect(folder.matches(onMac))
    }

    @Test func storePersistsLocallyAndReordersAllChats() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))

        let store = ChatFolderStore(accountId: 7, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        #expect(!store.hasFolders)
        #expect(store.availableRecommended.count == 4)

        store.addRecommended(.unmuted)
        store.addRecommended(.muted)
        #expect(store.folders.count == 2)
        #expect(store.availableRecommended.count == 2)
        #expect(store.orderedTabs.first == .allChats)

        // Move All Chats to the end of the tab bar.
        store.moveTabs(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(store.orderedTabs.last == .allChats)

        store.showFolderTags = true
        let expectedOrder = store.orderedTabs
        let expectedFolders = store.folders

        // Write synchronously for deterministic reload test by encoding the snapshot.
        let file = dir.appendingPathComponent("folders-7.json")
        let data = try JSONEncoder().encode(store.snapshot)
        try data.write(to: file)

        let reloaded = ChatFolderStore(accountId: 7, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        #expect(reloaded.folders == expectedFolders)
        #expect(reloaded.orderedTabs == expectedOrder)
        #expect(reloaded.showFolderTags)
    }

    @Test(arguments: [nil, "marc@example.org"])
    func iCloudSyncWaitsForTheOwnerAndTheAddress(address: String?) throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
        defaults.set(true, forKey: ChatFolderStore.iCloudSyncKey(5))

        let store = ChatFolderStore(
            accountId: 5, profileAddress: address, defaults: defaults, localDirectory: dir,
            cloudDirectoryProvider: { nil })
        #expect(store.cloudStatus == .off)

        store.syncNow()
        #expect(store.cloudStatus == (address == nil ? .off : .syncing))
    }

    @Test func optInICloudSyncPushesAndPullsBetweenDevices() async throws {
        let deviceADir = tempDir()
        let deviceBDir = tempDir()
        let cloudDir = tempDir()
        defer {
            try? FileManager.default.removeItem(at: deviceADir)
            try? FileManager.default.removeItem(at: deviceBDir)
            try? FileManager.default.removeItem(at: cloudDir)
        }
        let defaultsA = try #require(UserDefaults(suiteName: "testA-\(UUID().uuidString)"))
        let defaultsB = try #require(UserDefaults(suiteName: "testB-\(UUID().uuidString)"))

        let storeA = ChatFolderStore(
            accountId: 1, profileAddress: "marc@example.org", defaults: defaultsA,
            localDirectory: deviceADir, cloudDirectoryProvider: { cloudDir })
        #expect(!storeA.syncWithICloud)

        storeA.create(ChatFolder(title: "Família", color: .blue, includeCategories: [.groups]))
        storeA.syncWithICloud = true

        // Wait briefly for the coordinated cloud write task to settle.
        for _ in 0..<20 where storeA.cloudStatus == .syncing {
            try await Task.sleep(for: .milliseconds(25))
        }
        if case .synced = storeA.cloudStatus {
            // Expected
        } else {
            Issue.record("Expected synced status on device A, got \(storeA.cloudStatus)")
        }

        let storeB = ChatFolderStore(
            accountId: 42, profileAddress: "marc@example.org", defaults: defaultsB,
            localDirectory: deviceBDir, cloudDirectoryProvider: { cloudDir })
        storeB.syncWithICloud = true

        for _ in 0..<20 where storeB.cloudStatus == .syncing {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(storeB.folders.count == 1)
        #expect(storeB.folders.first?.title == "Família")
        #expect(storeB.folders.first?.color == .blue)
    }

    @Test func iCloudSyncStripsDeviceLocalChatIdsOnPushAndPull() async throws {
        let deviceADir = tempDir()
        let deviceBDir = tempDir()
        let deviceCDir = tempDir()
        let cloudDir = tempDir()
        defer {
            try? FileManager.default.removeItem(at: deviceADir)
            try? FileManager.default.removeItem(at: deviceBDir)
            try? FileManager.default.removeItem(at: deviceCDir)
            try? FileManager.default.removeItem(at: cloudDir)
        }
        let defaultsA = try #require(UserDefaults(suiteName: "testStripA-\(UUID().uuidString)"))
        let defaultsB = try #require(UserDefaults(suiteName: "testStripB-\(UUID().uuidString)"))
        let defaultsC = try #require(UserDefaults(suiteName: "testStripC-\(UUID().uuidString)"))

        let martaOnA = try makeChat(id: 14, name: "Marta", chatType: "Single")
        let spamGroupOnA = try makeChat(id: 22, name: "Spam", chatType: "Group")

        let storeA = ChatFolderStore(
            accountId: 1, profileAddress: "marc@example.org", defaults: defaultsA,
            localDirectory: deviceADir, cloudDirectoryProvider: { cloudDir })
        var folder = ChatFolder(title: "Work", includeCategories: [.groups])
        folder.include(martaOnA)
        folder.exclude(spamGroupOnA)
        storeA.create(folder)
        storeA.syncWithICloud = true
        for _ in 0..<40 where storeA.cloudStatus == .syncing {
            try await Task.sleep(for: .milliseconds(25))
        }

        // Cloud file must not store device-local chat IDs, while Device A keeps its own local IDs.
        let cloudFiles = try FileManager.default.contentsOfDirectory(at: cloudDir, includingPropertiesForKeys: nil)
        let cloudFile = try #require(cloudFiles.first)
        let writtenCloud = try JSONDecoder().decode(ChatFolderSnapshot.self, from: Data(contentsOf: cloudFile))
        let cloudFolder = try #require(writtenCloud.folders.first)
        #expect(cloudFolder.includedChatIds.isEmpty)
        #expect(cloudFolder.excludedChatIds.isEmpty)
        #expect(cloudFolder.includedChatKeys == [martaOnA.folderSyncKey])
        #expect(cloudFolder.excludedChatKeys == [spamGroupOnA.folderSyncKey])
        #expect(storeA.folders.first?.includedChatIds == [14])
        #expect(storeA.folders.first?.excludedChatIds == [22])

        // Device B pulls and matches only by sync key, never by Device A's colliding numeric IDs.
        let storeB = ChatFolderStore(
            accountId: 2, profileAddress: "marc@example.org", defaults: defaultsB,
            localDirectory: deviceBDir, cloudDirectoryProvider: { cloudDir })
        storeB.syncWithICloud = true
        for _ in 0..<40 where storeB.cloudStatus == .syncing {
            try await Task.sleep(for: .milliseconds(25))
        }
        let pulledB = try #require(storeB.folders.first)
        #expect(pulledB.includedChatIds.isEmpty)
        #expect(pulledB.excludedChatIds.isEmpty)

        let unrelatedCollidingInclude = try makeChat(id: 14, name: "Unrelated", chatType: "Single")
        let martaOnB = try makeChat(id: 99, name: "Marta", chatType: "Single")
        let legitGroupCollidingExclude = try makeChat(id: 22, name: "Design Team", chatType: "Group")
        let spamGroupOnB = try makeChat(id: 88, name: "Spam", chatType: "Group")
        #expect(!pulledB.matches(unrelatedCollidingInclude))
        #expect(pulledB.matches(martaOnB))
        #expect(pulledB.matches(legitGroupCollidingExclude))
        #expect(!pulledB.matches(spamGroupOnB))

        // Legacy cloud snapshot written by an older client with local IDs intact: Device C strips them on pull.
        var legacySnapshot = storeA.snapshot
        legacySnapshot.updatedAt = Date().addingTimeInterval(60)
        try JSONEncoder().encode(legacySnapshot).write(to: cloudFile, options: .atomic)

        let storeC = ChatFolderStore(
            accountId: 3, profileAddress: "marc@example.org", defaults: defaultsC,
            localDirectory: deviceCDir, cloudDirectoryProvider: { cloudDir })
        storeC.syncWithICloud = true
        for _ in 0..<40 where storeC.cloudStatus == .syncing {
            try await Task.sleep(for: .milliseconds(25))
        }
        let pulledC = try #require(storeC.folders.first)
        #expect(pulledC.includedChatIds.isEmpty)
        #expect(pulledC.excludedChatIds.isEmpty)
        #expect(!pulledC.matches(unrelatedCollidingInclude))
        #expect(pulledC.matches(martaOnB))
        #expect(pulledC.matches(legitGroupCollidingExclude))
        #expect(!pulledC.matches(spamGroupOnB))
    }

    @Test func unreadBadgeReflectsUnmutedAndMutedChats() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))

        let store = ChatFolderStore(accountId: 3, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        let folder = ChatFolder(title: "Altres", color: .purple, includeCategories: [.groups])
        store.create(folder)

        let mutedGroup = try makeChat(id: 1, name: "G1", chatType: "Group", unread: 4, muted: true)
        let activeGroup = try makeChat(id: 2, name: "G2", chatType: "Group", unread: 2, muted: false)

        let mutedOnly = store.unreadBadge(in: [.chat(mutedGroup)], for: .folder(folder.id))
        #expect(mutedOnly.count == 1)
        #expect(!mutedOnly.hasUnmuted)

        let mixed = store.unreadBadge(in: [.chat(mutedGroup), .chat(activeGroup)], for: .folder(folder.id))
        #expect(mixed.count == 2)
        #expect(mixed.hasUnmuted)
    }

    @Test func allChatsUnreadBadgeCountsOnlyNonArchivedUnreadChats() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))

        let store = ChatFolderStore(accountId: 4, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })

        let mutedUnread = try makeChat(id: 1, name: "G1", chatType: "Group", unread: 3, muted: true)
        let activeUnread = try makeChat(id: 2, name: "G2", chatType: "Group", unread: 1, muted: false)
        let readChat = try makeChat(id: 3, name: "G3", chatType: "Single", unread: 0, muted: false)
        let archivedUnread = try makeChat(id: 4, name: "Archived", chatType: "Single", unread: 5, muted: false, archived: true)

        let mutedOnly = store.unreadBadge(
            in: [.archive(unread: 1, names: ["Archived"]), .chat(mutedUnread), .chat(readChat), .chat(archivedUnread)],
            archivedChats: [archivedUnread],
            for: .allChats
        )
        #expect(mutedOnly.count == 1)
        #expect(!mutedOnly.hasUnmuted)

        let mixed = store.unreadBadge(
            in: [.archive(unread: 1, names: ["Archived"]), .chat(mutedUnread), .chat(activeUnread), .chat(readChat)],
            archivedChats: [archivedUnread],
            for: .allChats
        )
        #expect(mixed.count == 2)
        #expect(mixed.hasUnmuted)

        let onlyArchivedUnread = store.unreadBadge(
            in: [.archive(unread: 1, names: ["Archived"]), .chat(readChat)],
            archivedChats: [archivedUnread],
            for: .allChats
        )
        #expect(onlyArchivedUnread.count == 0)
        #expect(!onlyArchivedUnread.hasUnmuted)
    }

    @Test func archivedChatStaysVisibleInCustomFolderWhenNotExcluded() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))

        let store = ChatFolderStore(accountId: 9, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        let archivedFamily = try makeChat(id: 50, name: "Marta", chatType: "Single", unread: 1, archived: true)
        let activeOther = try makeChat(id: 51, name: "Work", chatType: "Group", unread: 0, archived: false)

        var familia = ChatFolder(title: "Família", color: .blue)
        familia.include(archivedFamily)
        store.create(familia)

        let allRows = store.filteredRows(from: [.chat(activeOther)], archivedChats: [archivedFamily], for: .allChats)
        #expect(allRows.compactMap(\.chat?.id) == [51])

        let familiaRows = store.filteredRows(
            from: [.chat(activeOther)], archivedChats: [archivedFamily], for: .folder(familia.id))
        #expect(familiaRows.compactMap(\.chat?.id) == [50])

        let badge = store.unreadBadge(
            in: [.chat(activeOther)], archivedChats: [archivedFamily], for: .folder(familia.id))
        #expect(badge.count == 1)
        #expect(badge.hasUnmuted)
    }

    @Test func tagsFollowEveryFolderChangeInTabOrder() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
        let store = ChatFolderStore(accountId: 12, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        let chat = try makeChat(id: 60, name: "Marta")
        let sameChatElsewhere = try makeChat(id: 61, name: " MARTA ")
        let group = try makeChat(id: 62, name: "Work", chatType: "Group")
        func titles(_ item: ChatListItem) -> [String] { store.tags(for: item).map(\.title) }

        let contacts = ChatFolder(title: "Contacts", color: .blue, includeCategories: [.contacts])
        var plain = ChatFolder(title: "Plain", includeCategories: [.contacts])
        let picked = ChatFolder(title: "Picked", color: .red, includeCategories: [.groups])
        [contacts, plain, picked].forEach(store.create)
        #expect(titles(chat).isEmpty)
        store.showFolderTags = true
        #expect(titles(chat) == ["Contacts"])
        #expect(titles(group) == ["Picked"])

        // A view that only reads the tags must still redraw when a folder changes.
        var invalidated = false
        withObservationTracking {
            _ = store.tags(for: chat)
        } onChange: {
            MainActor.assumeIsolated { invalidated = true }
        }
        plain.color = .green
        store.update(plain)
        #expect(invalidated)
        #expect(titles(chat) == ["Contacts", "Plain"])

        // Picked by hand, and matched by id or by sync key.
        store.toggleChat(chat, in: picked.id)
        #expect(titles(chat) == ["Contacts", "Plain", "Picked"])
        #expect(titles(sameChatElsewhere) == ["Contacts", "Plain", "Picked"])

        store.moveTabs(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        #expect(titles(chat) == ["Picked", "Contacts", "Plain"])

        // Left out by hand, again by id and by sync key.
        store.removeChat(chat, from: contacts.id)
        #expect(titles(chat) == ["Picked", "Plain"])
        #expect(titles(sameChatElsewhere) == ["Picked", "Plain"])

        try JSONEncoder().encode(store.snapshot).write(to: dir.appendingPathComponent("folders-12.json"))
        let reloaded = ChatFolderStore(accountId: 12, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        #expect(reloaded.tags(for: chat).map(\.title) == ["Picked", "Plain"])

        plain.color = nil
        store.update(plain)
        #expect(titles(chat) == ["Picked"])
        store.delete(picked.id)
        #expect(titles(chat).isEmpty)
        #expect(titles(group).isEmpty)
    }

    @Test func pinnedFractionTracksVerticalScrollUnderHeader() {
        #expect(ChatListCollectionController.pinnedFraction(pinnedBottomInView: 280, headerHeight: 160) == 1)
        #expect(ChatListCollectionController.pinnedFraction(pinnedBottomInView: 80, headerHeight: 160) == 0.5)
        #expect(ChatListCollectionController.pinnedFraction(pinnedBottomInView: -10, headerHeight: 160) == 0)
    }

    @Test func headerColorBlendingInterpolatesEndpointsAndMidpoint() throws {
        let traits = UITraitCollection(userInterfaceStyle: .dark)
        let base = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
        let pinned = UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)

        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let mid = ChatFolderPagerController.blendColor(base, with: pinned, fraction: 0.5, traitCollection: traits)
        #expect(mid.getRed(&r, green: &g, blue: &b, alpha: &a))
        #expect(abs(r - 0.1) < 0.001)
        #expect(abs(g - 0.2) < 0.001)
        #expect(abs(b - 0.3) < 0.001)
        #expect(abs(a - 1) < 0.001)
    }

    @Test func pagerControllerExposesGestureDelegate() {
        let controller = ChatFolderPagerController()
        controller.loadViewIfNeeded()

        // The pager controller must expose shouldBeRequiredToFailBy to UIKit so center swipes beat row swipe actions.
        #expect(
            controller.responds(
                to: #selector(UIGestureRecognizerDelegate.gestureRecognizer(_:shouldBeRequiredToFailBy:))))
    }

    @Test func pagerClaimsCenterHorizontalSwipesAndYieldsEdgesToRowActions() {
        let width: CGFloat = 402

        // Center allows both directions on every page (ends rubber-band instead of triggering row swipes).
        #expect(
            ChatFolderPagerController.allowedDirections(
                startX: 200, containerWidth: width, pageCount: 3, hasSwipedRow: false, isPulledDown: false)
                == [.left, .right])
        #expect(
            ChatFolderPagerController.allowedDirections(
                startX: 340, containerWidth: width, pageCount: 3, hasSwipedRow: false, isPulledDown: false)
                == [.left, .right])

        // True edge touches (<40pt or >362pt) yield immediately to row swipe actions.
        #expect(
            ChatFolderPagerController.allowedDirections(
                startX: 20, containerWidth: width, pageCount: 3, hasSwipedRow: false, isPulledDown: false
            )
            .isEmpty)
        #expect(
            ChatFolderPagerController.allowedDirections(
                startX: 380, containerWidth: width, pageCount: 3, hasSwipedRow: false, isPulledDown: false
            )
            .isEmpty)

        // Open row swipe and pull-down always yield.
        #expect(
            ChatFolderPagerController.allowedDirections(
                startX: 200, containerWidth: width, pageCount: 3, hasSwipedRow: true, isPulledDown: false
            )
            .isEmpty)
        #expect(
            ChatFolderPagerController.allowedDirections(
                startX: 200, containerWidth: width, pageCount: 3, hasSwipedRow: false, isPulledDown: true
            )
            .isEmpty)
    }

    @Test func pagerTargetPageCommitsGentleFlicksAndCancelsReversals() {
        let width: CGFloat = 402

        // Gentle left flick (>10 pt/s) commits next page.
        #expect(
            ChatFolderPagerController.targetPage(
                startIndex: 0, translationX: -60, velocityX: -80, width: width, pageCount: 3, cancelled: false) == 1)
        // Reversing velocity back right cancels switch.
        #expect(
            ChatFolderPagerController.targetPage(
                startIndex: 0, translationX: -120, velocityX: 40, width: width, pageCount: 3, cancelled: false) == 0)
        // Zero velocity commits only past half-width.
        #expect(
            ChatFolderPagerController.targetPage(
                startIndex: 0, translationX: -220, velocityX: 0, width: width, pageCount: 3, cancelled: false) == 1)
        #expect(
            ChatFolderPagerController.targetPage(
                startIndex: 0, translationX: -120, velocityX: 0, width: width, pageCount: 3, cancelled: false) == 0)
    }

    @Test func cloudMergeKeepsAMatchingCopySoItsOwnWriteDoesNotLoop() {
        var local = ChatFolderSnapshot.empty
        local.updatedAt = Date(timeIntervalSinceReferenceDate: 1000)
        local.folders = [ChatFolder(title: "Família")]
        var older = local
        older.updatedAt = Date(timeIntervalSinceReferenceDate: 500)
        var newer = local
        newer.updatedAt = Date(timeIntervalSinceReferenceDate: 2000)

        #expect(ChatFolderStore.merge(local: local, remote: local) == .keep)
        #expect(ChatFolderStore.merge(local: local, remote: older) == .push)
        #expect(ChatFolderStore.merge(local: local, remote: newer) == .pull)
        #expect(ChatFolderStore.merge(local: local, remote: nil) == .push)
        #expect(ChatFolderStore.merge(local: .empty, remote: older) == .pull)
    }

    nonisolated private static let sampleWorkFolder = ChatFolderTabId.folder(
        UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)

    @Test(
        arguments: [
            (true, 0, sampleWorkFolder, [.allChats, sampleWorkFolder], ChatListReselect.Action.ignore),
            (false, SearchPill.bandHeight + 40, sampleWorkFolder, [.allChats, sampleWorkFolder], .scrollToTop),
            (false, SearchPill.bandHeight, sampleWorkFolder, [.allChats, sampleWorkFolder], .selectFirstFolder(.allChats)),
            (false, 0, sampleWorkFolder, [.allChats, sampleWorkFolder], .selectFirstFolder(.allChats)),
            (false, 0, .allChats, [.allChats, sampleWorkFolder], .scrollToTop),
            (false, 0, sampleWorkFolder, [sampleWorkFolder, .allChats], .scrollToTop),
            (false, 0, .allChats, [sampleWorkFolder, .allChats], .selectFirstFolder(sampleWorkFolder)),
            (false, 0, .allChats, [], .scrollToTop),
        ] as [(Bool, CGFloat, ChatFolderTabId, [ChatFolderTabId], ChatListReselect.Action)])
    func chatsTabReselectFollowsSettleTopAndFirstFolderOrder(
        isSettling: Bool,
        scrollOffset: CGFloat,
        selectedTab: ChatFolderTabId,
        tabs: [ChatFolderTabId],
        expected: ChatListReselect.Action
    ) {
        let action = ChatListReselect.action(
            isSettling: isSettling,
            scrollOffset: scrollOffset,
            searchBandHeight: SearchPill.bandHeight,
            selectedTab: selectedTab,
            tabs: tabs
        )
        #expect(action == expected)
    }

    @Test func forwardToastDistinguishesSingularPluralAndSavedMessages() {
        let single = ForwardToast(
            accountId: 1, chatId: 10, chatName: "Alice", isSavedMessages: false, messageCount: 1)
        let many = ForwardToast(
            accountId: 1, chatId: 10, chatName: "Alice", isSavedMessages: false, messageCount: 3)
        let saved = ForwardToast(
            accountId: 1, chatId: 2, chatName: "Ignored", isSavedMessages: true, messageCount: 1)

        #expect(single.announcement != many.announcement)
        #expect(single.announcement.contains("Alice"))
        #expect(many.announcement.contains("Alice"))
        #expect(saved.announcement.contains(String(localized: "Saved Messages")))
        #expect(!saved.announcement.contains("Ignored"))
    }

    @Test func localPersistenceKeepsChatIdsAcrossRename() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))

        let original = try makeChat(id: 77, name: "Marta", chatType: "Single")
        let renamed = try makeChat(id: 77, name: "Marta Nova", chatType: "Single")

        let store = ChatFolderStore(accountId: 21, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        var folder = ChatFolder(title: "Família")
        folder.include(original)
        store.create(folder)

        let localFile = dir.appendingPathComponent("folders-21.json")
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: localFile.path) {
            try await Task.sleep(for: .milliseconds(25))
        }

        let reopened = ChatFolderStore(accountId: 21, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        let savedFolder = try #require(reopened.folders.first)
        #expect(savedFolder.includedChatIds == [77])
        #expect(savedFolder.matches(renamed))
    }

    @Test func cloudPullPreservesLocalChatIdsForExistingFolders() throws {
        let chat = try makeChat(id: 88, name: "Equip", chatType: "Group")
        var local = ChatFolder(title: "Feina")
        local.include(chat)

        var remoteSame = local
        remoteSame.title = "Feina 2"
        let kept = ChatFolderStore.preservingLocalChatIds(
            in: ChatFolderSnapshot(
                updatedAt: .now, folders: [remoteSame], tabOrder: [.allChats, .folder(local.id)], showFolderTags: false
            ).strippingLocalChatIds(),
            from: [local]
        )
        #expect(kept.folders.first?.includedChatIds == [88])

        var remoteRemoved = local
        remoteRemoved.includedChatKeys = []
        let dropped = ChatFolderStore.preservingLocalChatIds(
            in: ChatFolderSnapshot(
                updatedAt: .now, folders: [remoteRemoved], tabOrder: [.allChats, .folder(local.id)], showFolderTags: false
            ).strippingLocalChatIds(),
            from: [local]
        )
        #expect(dropped.folders.first?.includedChatIds.isEmpty == true)
    }

    @Test func syncedV1LocalFileStripsForeignChatIdsOnUpgrade() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
        defaults.set(true, forKey: ChatFolderStore.iCloudSyncKey(31))

        let foreignChat = try makeChat(id: 99, name: "Alice on Device A", chatType: "Single")
        let collidingLocalChat = try makeChat(id: 99, name: "Unrelated Local Chat", chatType: "Single")
        var folder = ChatFolder(title: "Work")
        folder.include(foreignChat)
        let v1 = ChatFolderSnapshot(
            version: 1,
            updatedAt: .now,
            folders: [folder],
            tabOrder: [.allChats, .folder(folder.id)],
            showFolderTags: false
        )
        try JSONEncoder().encode(v1).write(to: dir.appendingPathComponent("folders-31.json"))

        let store = ChatFolderStore(accountId: 31, defaults: defaults, localDirectory: dir, cloudDirectoryProvider: { nil })
        let loaded = try #require(store.folders.first)
        #expect(loaded.includedChatIds.isEmpty)
        #expect(!loaded.matches(collidingLocalChat))
    }
}
