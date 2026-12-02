import Foundation
import Testing
import UIKit

@testable import Digues

/// Removing a profile forgets what this device kept about it, and nothing about the others.
@MainActor struct ProfilePurgeTests {
    @Test func appearanceForgetsOnlyTheRemovedProfileAndPrunesItsUnsharedPhotos() async throws {
        let id = "ProfilePurgeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: id))
        let directory = FileManager.default.temporaryDirectory.appending(path: id)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let jpeg = try #require(
            UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }.jpegData(compressionQuality: 1))
        for file in ["own.jpg", "shared.jpg"] { try jpeg.write(to: directory.appending(path: file)) }
        let own = ChatBackground.photo(file: "own.jpg", blurred: false, dimmed: false)
        let shared = ChatBackground.photo(file: "shared.jpg", blurred: false, dimmed: false)
        var settings = AppearanceSettings()
        settings.setBackground(own, .classic, chat: "1:10")
        settings.setSavedWallpapers([own, shared], .classic, chat: "1:10")
        settings.setChatAccent("blue", chat: "1:11")
        settings.setBackground(shared, .classic, chat: "11:10")  // "1:" must not match profile 11
        settings.setSavedWallpapers([shared], .classic, chat: nil)
        defaults.set(try JSONEncoder().encode(settings), forKey: AppearanceStore.defaultsKey)
        let store = AppearanceStore(defaults: defaults, photoDirectory: directory)
        await store.prepareWallpapers()

        store.settings.forget(accountId: 1)

        #expect(store.settings.chats.keys.sorted() == ["11:10"])
        #expect(store.settings.savedWallpapers(.classic, chat: "1:10").isEmpty)
        #expect(store.settings.savedWallpapers(.classic, chat: nil) == [shared])
        #expect(store.photo(named: "own.jpg") == nil)
        #expect(store.photo(named: "shared.jpg") != nil)
    }

    @Test func defaultsForgetOnlyTheRemovedProfile() throws {
        let suite = "ProfilePurgeTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for account in [1, 11] {
            defaults.set(true, forKey: ChatListStore.archiveHiddenKey(account))
            defaults.set([5], forKey: ChatListSearch.recentKey(account))
            LinkPreviewStore.setHidden(true, accountId: account, messageId: 7, in: defaults)
        }

        ChatListStore.forget(accountId: 1, in: defaults)
        LinkPreviewStore.forget(accountId: 1, in: defaults)

        #expect(defaults.object(forKey: ChatListStore.archiveHiddenKey(1)) == nil)
        #expect(defaults.object(forKey: ChatListSearch.recentKey(1)) == nil)
        #expect(!LinkPreviewStore.isHidden(accountId: 1, messageId: 7, in: defaults))
        #expect(defaults.bool(forKey: ChatListStore.archiveHiddenKey(11)))
        #expect(defaults.array(forKey: ChatListSearch.recentKey(11)) as? [Int] == [5])
        #expect(LinkPreviewStore.isHidden(accountId: 11, messageId: 7, in: defaults))
    }
}
