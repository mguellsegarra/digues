import Foundation
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct AppearanceTests {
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

    @Test func classicGlobalAndPerChatCustomPhotoSurviveMigration() async throws {
        let domain = "AppearanceTests-photo-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        let photos = FileManager.default.temporaryDirectory.appending(path: domain)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: photos)
        }
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let jpeg = try #require(
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }.jpegData(compressionQuality: 1))
        try jpeg.write(to: photos.appending(path: "global-night.jpg"))
        try jpeg.write(to: photos.appending(path: "chat-photo.jpg"))

        let json = Data(
            """
            {
              "followsSystem": true,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "classic",
              "accents": {"classic": 31487},
              "backgrounds": {
                "night": {"photo": {"file": "global-night.jpg", "blurred": true, "dimmed": false}}
              },
              "chats": {
                "1:10": {
                  "accent": "terracotta",
                  "background": {"photo": {"file": "chat-photo.jpg", "blurred": false, "dimmed": true}}
                }
              }
            }
            """.utf8)
        defaults.set(json, forKey: AppearanceStore.defaultsKey)
        let store = AppearanceStore(defaults: defaults, photoDirectory: photos)
        await store.prepareWallpapers()

        #expect(store.settings.mode == .system)
        #expect(store.settings.accentId == "blue")
        #expect(store.settings.wallpaper == .photo(file: "global-night.jpg", blurred: true, dimmed: false))
        #expect(store.photo(named: "global-night.jpg") != nil)
        #expect(store.settings.chatStyles["1:10"]?.accentId == "amber")
        #expect(store.settings.chatStyles["1:10"]?.wallpaper == .photo(file: "chat-photo.jpg", blurred: false, dimmed: true))
        #expect(store.photo(named: "chat-photo.jpg") != nil)
    }

    @Test func classicDefaultsFixedModeScenerySolidGradientPatternAndSavedThemesMigrate() throws {
        // Default Classic -> .system, Digues Magenta, default wallpaper.
        let defaultClassic = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","accents":{},"backgrounds":{},"chats":{}}"#
                .utf8)
        let migratedDefault = try JSONDecoder().decode(AppearanceSettings.self, from: defaultClassic)
        #expect(migratedDefault.mode == .system)
        #expect(migratedDefault.accentId == nil)
        #expect(migratedDefault.wallpaper == nil)
        #expect(migratedDefault.resolvedAccentPair() == NewDesignThemeCatalog.defaultAccentPair)

        // Fixed Dark Classic with scenery nebula -> .dark + synthwave-dusk.
        let fixedDark = Data(
            """
            {"followsSystem":false,"lightTheme":"day","darkTheme":"nightBlue","fixedTheme":"nightBlue",
             "accents":{},"backgrounds":{"nightBlue":{"scenery":{"_0":"nebula","blurred":false,"dimmed":true}}},"chats":{}}
            """.utf8)
        let migratedDark = try JSONDecoder().decode(AppearanceSettings.self, from: fixedDark)
        #expect(migratedDark.mode == .dark)
        #expect(migratedDark.wallpaper == .preset("synthwave-dusk"))

        // Fixed Light Classic with white solid -> .light + .plain.
        let whiteSolid = Data(
            """
            {"followsSystem":false,"lightTheme":"day","darkTheme":"night","fixedTheme":"day",
             "accents":{},"backgrounds":{"day":{"solid":{"_0":16777215}}},"chats":{}}
            """.utf8)
        let migratedWhite = try JSONDecoder().decode(AppearanceSettings.self, from: whiteSolid)
        #expect(migratedWhite.mode == .light)
        #expect(migratedWhite.wallpaper == .plain)

        // Colored gradient + Classic built-in theme with custom messageColors.
        let customSaved = Data(
            """
            {
              "followsSystem": true,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "classic",
              "selectedStyle": "style-1",
              "savedStyles": [{"id": "style-1", "name": "My Ocean", "base": "snow"}],
              "accents": {},
              "backgrounds": {"style-1/classic": {"gradient": {"colors": [13034229, 13428458]}}},
              "messageColors": {"style-1/classic": [11141120]},
              "chats": {
                "2:4": {"accent": "violet", "background": {"pattern": {"id": "botanical", "colors": [15199964], "intensity": 0.5}}},
                "2:5": {"accent": "graphite", "background": {"scenery": {"_0": "forest", "blurred": false, "dimmed": false}}},
                "2:6": {"background": {"scenery": {"_0": "coffee", "blurred": false, "dimmed": false}}}
              }
            }
            """.utf8)
        let migratedCustom = try JSONDecoder().decode(AppearanceSettings.self, from: customSaved)
        #expect(migratedCustom.customAccentHex == 11_141_120)
        #expect(migratedCustom.wallpaper == .preset("ocean-mist"))
        #expect(migratedCustom.chatStyles["2:4"]?.accentId == "purple")
        #expect(migratedCustom.chatStyles["2:4"]?.wallpaper != nil)
        #expect(migratedCustom.chatStyles["2:5"]?.accentId == "indigo")
        #expect(migratedCustom.chatStyles["2:5"]?.wallpaper == .preset("sage-dust"))
        #expect(migratedCustom.chatStyles["2:6"]?.wallpaper == .preset("warm-sand"))

        // Built-in Classic studio theme without overrides -> teal + ocean-mist.
        let studio = Data(
            #"{"followsSystem":true,"lightTheme":"classic","darkTheme":"night","fixedTheme":"classic","selectedStyle":"studio","accents":{},"backgrounds":{},"chats":{}}"#
                .utf8)
        let migratedStudio = try JSONDecoder().decode(AppearanceSettings.self, from: studio)
        #expect(migratedStudio.accentId == "teal")
        #expect(migratedStudio.wallpaper == .preset("ocean-mist"))
    }

    @Test func modernFlagWithoutNewDesignFallsThroughToClassicAndToleratesCorruptValues() throws {
        let modernEmpty = Data(
            """
            {
              "designMode": "modern",
              "followsSystem": false,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "night",
              "accents": {"night": 31487},
              "backgrounds": {"night": {"scenery": {"_0": "nebula", "blurred": false, "dimmed": false}}},
              "chats": {"1:2": {"accent": "violet"}}
            }
            """.utf8)
        let fromModernEmpty = try JSONDecoder().decode(AppearanceSettings.self, from: modernEmpty)
        #expect(fromModernEmpty.mode == .dark)
        #expect(fromModernEmpty.accentId == "blue")
        #expect(fromModernEmpty.wallpaper == .preset("synthwave-dusk"))
        #expect(fromModernEmpty.chatStyles["1:2"]?.accentId == "purple")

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

    @Test func migratedClassicPhotoIsNotPrunedOnUnrelatedUpdates() async throws {
        let domain = "AppearanceTests-keep-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        let photos = FileManager.default.temporaryDirectory.appending(path: domain)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: photos)
        }
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let jpeg = try #require(
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }.jpegData(compressionQuality: 1))
        try jpeg.write(to: photos.appending(path: "legacy-bg.jpg"))

        let json = Data(
            """
            {
              "followsSystem": true,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "classic",
              "backgrounds": {
                "classic": {"photo": {"file": "legacy-bg.jpg", "blurred": false, "dimmed": true}}
              }
            }
            """.utf8)
        defaults.set(json, forKey: AppearanceStore.defaultsKey)
        let store = AppearanceStore(defaults: defaults, photoDirectory: photos)
        await store.prepareWallpapers()
        store.update { $0.mode = .dark }
        #expect(FileManager.default.fileExists(atPath: photos.appending(path: "legacy-bg.jpg").path()))
        #expect(store.photo(named: "legacy-bg.jpg") != nil)
    }

    @Test func classicCustomGradientPureBlackExplicitMagentaAndBuiltInStyleWithPhotoMigrate() throws {
        // Multi-stop Classic messageColors preserves both gradient stops.
        let customGradient = Data(
            """
            {
              "followsSystem": true,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "classic",
              "accents": {},
              "backgrounds": {"classic": {"solid": {"_0": 0}}},
              "messageColors": {"classic": [11141120, 2236962]},
              "chats": {}
            }
            """.utf8)
        let migratedGradient = try JSONDecoder().decode(AppearanceSettings.self, from: customGradient)
        #expect(migratedGradient.customAccentHex == 11_141_120)
        #expect(migratedGradient.wallpaper == .plain)

        // Built-in Classic style (spring) + custom photo preserves BOTH the photo and spring's green accent.
        let springWithPhoto = Data(
            """
            {
              "followsSystem": true,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "classic",
              "selectedStyle": "spring",
              "accents": {},
              "backgrounds": {
                "spring/classic": {"photo": {"file": "spring-photo.jpg", "blurred": false, "dimmed": false}}
              },
              "chats": {}
            }
            """.utf8)
        let migratedSpring = try JSONDecoder().decode(AppearanceSettings.self, from: springWithPhoto)
        #expect(migratedSpring.wallpaper == .photo(file: "spring-photo.jpg", blurred: false, dimmed: false))
        #expect(migratedSpring.accentId == "green")

        // Explicit Digues Magenta accent over a migrated pattern wallpaper stays Magenta instead of adopting the wallpaper's accent.
        let magentaWithPattern = Data(
            """
            {
              "followsSystem": true,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "classic",
              "accents": {"classic": 11088026},
              "backgrounds": {
                "classic": {"pattern": {"id": "botanical", "colors": [14084020, 13428458], "intensity": 0.5}}
              },
              "chats": {}
            }
            """.utf8)
        let migratedMagenta = try JSONDecoder().decode(AppearanceSettings.self, from: magentaWithPattern)
        #expect(migratedMagenta.accentId == "magenta")
        #expect(migratedMagenta.wallpaper != nil)
        #expect(migratedMagenta.resolvedAccentPair() == NewDesignThemeCatalog.defaultAccentPair)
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

    @Test @MainActor func legacyClassicSettingsPersistCleanSchemaAndKeepPhotosOnDisk() async throws {
        let suiteName = "digues.tests.legacyPersist.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-legacy-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let globalURL = tempDir.appending(path: "global.jpg")
        let chatURL = tempDir.appending(path: "chat.jpg")
        try Data("global".utf8).write(to: globalURL)
        try Data("chat".utf8).write(to: chatURL)

        let legacyPayload = Data(
            """
            {
              "followsSystem": true,
              "lightTheme": "classic",
              "darkTheme": "night",
              "fixedTheme": "classic",
              "accents": {},
              "backgrounds": {
                "classic": {"photo": {"file": "global.jpg", "blurred": false, "dimmed": true}}
              },
              "chats": {
                "1:42": {"background": {"photo": {"file": "chat.jpg", "blurred": true, "dimmed": false}}}
              }
            }
            """.utf8)
        defaults.set(legacyPayload, forKey: AppearanceStore.defaultsKey)

        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        await store.pruneOrphanedPhotos()

        #expect(FileManager.default.fileExists(atPath: globalURL.path))
        #expect(FileManager.default.fileExists(atPath: chatURL.path))
        let rewritten = try #require(defaults.data(forKey: AppearanceStore.defaultsKey))
        #expect(AppearanceSettings.isCleanSchema(rewritten))
    }

    @Test @MainActor func unrecognizedSchemaDoesNotPruneWallpaperPhotos() async throws {
        let suiteName = "digues.tests.unknownSchema.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "digues-unknown-\(UUID().uuidString)")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let photoURL = tempDir.appending(path: "keep.jpg")
        try Data("photo".utf8).write(to: photoURL)
        defaults.set(Data(#"{"futureKey": 1}"#.utf8), forKey: AppearanceStore.defaultsKey)

        let store = AppearanceStore(defaults: defaults, photoDirectory: tempDir)
        await store.pruneOrphanedPhotos()

        #expect(FileManager.default.fileExists(atPath: photoURL.path))
    }
}
