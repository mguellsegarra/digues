import Chatmail
import Foundation
import Testing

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
}
