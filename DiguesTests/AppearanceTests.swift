import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct AppearanceTests {
    @Test func settingsSurviveAnEncodeDecodeRoundTrip() throws {
        let settings = AppearanceSettings(
            mode: .dark,
            accentId: "purple",
            customAccentHex: nil,
            wallpaper: .preset("plum-dust"),
            chatStyles: [
                "1:10": NewDesignChatStyle(accentId: "teal", wallpaper: .photo(file: "a.jpg", blurred: true, dimmed: false)),
                "1:11": NewDesignChatStyle(wallpaper: .plain),
            ]
        )
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppearanceSettings.self, from: data) == settings)
    }

    @Test func storePersistsAndFallsBackOnUnreadableData() throws {
        let domain = "AppearanceTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        let photos = FileManager.default.temporaryDirectory.appending(path: domain)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: photos)
        }
        func open() -> AppearanceStore { AppearanceStore(defaults: defaults, photoDirectory: photos) }
        let store = open()
        store.update { $0.accentId = "teal" }
        #expect(open().settings.accentId == "teal")

        defaults.set(Data("nonsense".utf8), forKey: AppearanceStore.defaultsKey)
        #expect(open().settings == AppearanceSettings())
    }

    @Test func systemModeFollowsTheAppearanceAndFixedModeDoesNot() {
        var settings = AppearanceSettings()
        #expect(settings.colorScheme == nil)
        #expect(settings.resolvedFlavour(systemIsDark: false) == .light)
        #expect(settings.resolvedFlavour(systemIsDark: true) == .dark)

        settings.mode = .dark
        #expect(settings.colorScheme == .dark)
        #expect(settings.resolvedFlavour(systemIsDark: false) == .dark)

        settings.mode = .light
        #expect(settings.colorScheme == .light)
        #expect(settings.resolvedFlavour(systemIsDark: true) == .light)
    }

    @Test func corruptCleanValuesFallBackToDefaults() throws {
        let corruptClean = Data(
            """
            {
              "mode": "unknown-mode",
              "pureBlack": "yes",
              "accentId": "no-such-accent",
              "wallpaper": {"preset": {"_0": "no-such-preset"}},
              "chatStyles": "invalid"
            }
            """.utf8)
        let decodedCorrupt = try JSONDecoder().decode(AppearanceSettings.self, from: corruptClean)
        #expect(decodedCorrupt.mode == .system)
        #expect(decodedCorrupt.accentId == nil)
        #expect(decodedCorrupt.wallpaper == .plain)
        #expect(decodedCorrupt.chatStyles.isEmpty)
    }

    @Test @MainActor func pruneOrphanedPhotosDeletesUnreferencedFilesOnly() async throws {
        let suiteName = "digues.tests.pruneOrphans.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-orphans-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let keptURL = tempDir.appending(path: "kept.jpg")
        let orphanURL = tempDir.appending(path: "orphan.jpg")
        try Data("kept".utf8).write(to: keptURL)
        try Data("orphan".utf8).write(to: orphanURL)

        var settings = AppearanceSettings()
        settings.wallpaper = .photo(file: "kept.jpg", blurred: false, dimmed: false)
        defaults.set(try JSONEncoder().encode(settings), forKey: AppearanceStore.defaultsKey)

        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        await store.pruneOrphanedPhotos()

        #expect(FileManager.default.fileExists(atPath: keptURL.path))
        #expect(!FileManager.default.fileExists(atPath: orphanURL.path))
    }

    @Test @MainActor func corruptSettingsDoNotPruneWallpaperPhotos() async throws {
        let suiteName = "digues.tests.corruptNoPrune.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-corrupt-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let photoURL = tempDir.appending(path: "private.jpg")
        try Data("photo".utf8).write(to: photoURL)
        defaults.set(Data("not-json".utf8), forKey: AppearanceStore.defaultsKey)

        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        await store.pruneOrphanedPhotos()

        #expect(FileManager.default.fileExists(atPath: photoURL.path))
    }
}
