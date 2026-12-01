import Foundation
import Testing
import UIKit

@testable import Digues

@MainActor
struct ChatWallpaperGalleryTests {
    @Test(arguments: DiguesThemePreset.allCases)
    func themeDefaultIsMarkedInPlace(preset: DiguesThemePreset) {
        let gallery = ChatBackgroundView.gallery(AppearanceSettings(), preset, chat: nil)
        #expect(gallery.selected == ChatBackground(preset.theme.wallpaper))
        #expect(gallery.tiles.filter { $0 == gallery.selected }.count == 1)
        #expect(Set(gallery.tiles).count == gallery.tiles.count)
    }

    @Test func customWallpaperLeadsTheGalleryAndChatsFollowTheThemes() {
        var settings = AppearanceSettings()
        let photo = ChatBackground.photo(file: "a.jpg", blurred: true, dimmed: false)
        settings.setBackground(photo, .classic, chat: nil)
        let chat = AppearanceSettings.chatKey(accountId: 1, chatId: 10)

        let inherited = ChatBackgroundView.gallery(settings, .classic, chat: chat)
        #expect(inherited.selected == photo)
        #expect(inherited.tiles.first == photo)

        settings.setBackground(.solid(0x123456), .classic, chat: chat)
        let own = ChatBackgroundView.gallery(settings, .classic, chat: chat)
        #expect(own.tiles.first == .solid(0x123456))
        #expect(!own.tiles.contains(photo))
        // The same chat id in another profile is another conversation.
        let other = AppearanceSettings.chatKey(accountId: 2, chatId: 10)
        #expect(ChatBackgroundView.gallery(settings, .classic, chat: other).selected == photo)
    }

    @Test func appliedCustomWallpapersStayUntilRemovedAndBuiltInsAreNotSaved() throws {
        var settings = AppearanceSettings()
        let chat = AppearanceSettings.chatKey(accountId: 1, chatId: 10)
        let legacy = ChatBackground.solid(0x123456)
        let custom = ChatBackground.solid(0x654321)
        let builtIn = ChatBackground.scenery(.forest, blurred: false, dimmed: false)
        settings.setBackground(legacy, .classic, chat: chat)

        ChatBackgroundView.apply(custom, to: &settings, .classic, chat: chat)
        ChatBackgroundView.apply(builtIn, to: &settings, .classic, chat: chat)
        ChatBackgroundView.apply(custom, to: &settings, .classic, chat: chat)
        let gallery = ChatBackgroundView.gallery(settings, .classic, chat: chat)
        #expect(gallery.custom == [custom, legacy])
        #expect(Set(gallery.tiles).count == gallery.tiles.count)
        #expect(ChatBackgroundView.gallery(settings, .classic, chat: nil).custom.isEmpty)
        #expect(try JSONDecoder().decode(AppearanceSettings.self, from: JSONEncoder().encode(settings)) == settings)

        ChatBackgroundView.remove([legacy], from: &settings, .classic, chat: chat)
        #expect(settings.background(.classic, chat: chat) == custom)
        ChatBackgroundView.remove([custom], from: &settings, .classic, chat: chat)
        #expect(settings == AppearanceSettings())
    }

    @Test func resetAndStyleRemovalClearOnlyTheirOwnGallery() throws {
        var settings = AppearanceSettings()
        let chat = AppearanceSettings.chatKey(accountId: 1, chatId: 10)
        let custom = ChatBackground.solid(0x123456)
        ChatBackgroundView.apply(custom, to: &settings, .classic, chat: chat)
        ChatBackgroundView.apply(custom, to: &settings, .classic, chat: nil)
        settings.saveStyle(named: "Mine")
        let style = try #require(settings.savedStyles?.first)
        ChatBackgroundView.apply(.solid(0x654321), to: &settings, .classic, chat: nil)

        settings.removeStyle(style)
        #expect(settings.savedWallpapers(.classic, chat: nil) == [custom])
        #expect(settings.wallpaperGallery?.count == 2)

        ChatBackgroundView.reset(&settings, .classic, chat: nil)
        #expect(settings.background(.classic, chat: nil) == nil)
        #expect(settings.savedWallpapers(.classic, chat: nil).isEmpty)
        #expect(settings.savedWallpapers(.classic, chat: chat) == [custom])
    }

    @Test func aSavedPhotoIsLoadedWhileAnyGalleryKeepsIt() async throws {
        let id = "ChatWallpaperGalleryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: id))
        let directory = FileManager.default.temporaryDirectory.appending(path: id)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        try #require(image.jpegData(compressionQuality: 1)).write(to: directory.appending(path: "a.jpg"))
        var settings = AppearanceSettings()
        settings.setSavedWallpapers([.photo(file: "a.jpg", blurred: false, dimmed: false)], .classic, chat: nil)
        defaults.set(try JSONEncoder().encode(settings), forKey: AppearanceStore.defaultsKey)
        let store = AppearanceStore(defaults: defaults, photoDirectory: directory)

        await store.prepareWallpapers()
        store.discardPhotos(["a.jpg"])

        #expect(store.photo(named: "a.jpg") != nil)
    }

    @Test func aPickedPhotoReachesDiskOnlyWhenApplied() async throws {
        let id = "DraftWallpaper-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: id))
        let directory = FileManager.default.temporaryDirectory.appending(path: id)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = AppearanceStore(defaults: defaults, photoDirectory: directory)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        let data = try #require(image.pngData())
        let discarded = try await store.importPhoto(data)
        store.discardPhotos([discarded])
        #expect(store.photo(named: discarded) == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.path))

        let file = try await store.importPhoto(data)
        let background = ChatBackground.photo(file: file, blurred: false, dimmed: true)
        try await store.persistPhoto(in: background)
        ChatBackgroundView.apply(background, to: &store.settings, .classic, chat: "1:10")
        let reopened = AppearanceStore(defaults: defaults, photoDirectory: directory)
        await reopened.prepareWallpapers()
        #expect(reopened.settings.background(.classic, chat: "1:10") == background)
        #expect(reopened.photo(named: file) != nil)
    }
}
