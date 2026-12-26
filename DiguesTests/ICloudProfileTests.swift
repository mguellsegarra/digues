import Chatmail
import CryptoKit
import Foundation
import Testing

@testable import Digues

struct ICloudProfileTests {
    @Test func encryptedArchiveRoundTripsAndRejectsWrongKey() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-aea-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plain = dir.appendingPathComponent("plain.tar")
        let encrypted = dir.appendingPathComponent("backup.aea")
        let restored = dir.appendingPathComponent("restored.tar")
        let wrongOut = dir.appendingPathComponent("wrong.tar")
        let payload = Data("secret-chat-and-photo-bytes".utf8)
        try payload.write(to: plain)

        let key = SymmetricKey(size: .bits256)
        try await ICloudProfile.encryptArchive(from: plain, to: encrypted, key: key)
        let cipherBytes = try Data(contentsOf: encrypted)
        #expect(cipherBytes != payload)
        #expect(cipherBytes.range(of: payload) == nil)

        try await ICloudProfile.decryptArchive(from: encrypted, to: restored, key: key)
        #expect(try Data(contentsOf: restored) == payload)

        let wrongKey = SymmetricKey(size: .bits256)
        await #expect(throws: Error.self) {
            try await ICloudProfile.decryptArchive(from: encrypted, to: wrongOut, key: wrongKey)
        }
    }

    @Test func aSavedProfileIsFoundByAnyCaseAndGoesWhenRemoved() throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-ic-\(UUID().uuidString)")
        defer {
            ICloudProfile.remove("anna@example.org", service: service, legacyService: nil, backupDirectory: dir)
            try? FileManager.default.removeItem(at: dir)
        }
        let secret = Data(repeating: 0xAB, count: 32)
        let saved = ICloudProfile.Saved(address: "Anna@example.org", name: "Anna", secret: secret)
        #expect(ICloudProfile.store(saved, service: service))
        #expect(ICloudProfile.isSaved("anna@EXAMPLE.org", service: service))
        let found = try #require(ICloudProfile.all(service: service, legacyService: nil).first)
        #expect(found.name == "Anna" && found.secret == secret && !found.isLegacy)
        ICloudProfile.remove("ANNA@example.org", service: service, legacyService: nil, backupDirectory: dir)
        #expect(ICloudProfile.all(service: service, legacyService: nil).isEmpty)
    }

    @Test func saveAndRestoreRoundTripEncryptedBackupThroughCore() async throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let suiteName = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let backupDir = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-ic-dir-\(UUID().uuidString)")
        defer {
            ICloudProfile.remove(
                "guest@example.org", service: service, legacyService: nil, backupDirectory: backupDir, defaults: defaults)
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: backupDir)
        }

        let core = FakeChatCore(singleContactId: 1)
        core.setConfig("displayname", "Anna")

        let ok = try await ICloudProfile.save(
            core, accountId: 1, service: service, legacyService: nil, backupDirectory: backupDir, defaults: defaults,
            deviceName: "Test iPhone")
        #expect(ok)
        let saved = try #require(ICloudProfile.load("guest@example.org", service: service))
        #expect(saved.deviceName == "Test iPhone")
        #expect((saved.byteCount ?? 0) > 0)
        #expect(saved.hasValidBackupDate)
        let aeaURL = backupDir.appendingPathComponent(saved.fileName)
        #expect(FileManager.default.fileExists(atPath: aeaURL.path))

        var confirmedFirst = false
        try await ICloudProfile.restore(saved, into: 2, client: core, backupDirectory: backupDir) {
            confirmedFirst = core.setup.count == 1
        }
        #expect(confirmedFirst)
        #expect(
            core.setup == [
                "export_backup:\(saved.passphrase)",
                "import_backup:\(saved.passphrase):fake-backup-payload",
            ])
    }

    @Test func legacyProfileRefusesRestore() async throws {
        let legacy = ICloudProfile.Saved(
            address: "old@example.org", name: "Old", secret: Data(), updatedAt: .distantPast, isLegacy: true)
        let core = FakeChatCore()
        await #expect(throws: ICloudProfile.BackupError.self) {
            try await ICloudProfile.restore(legacy, into: 1, client: core) {}
        }
        #expect(core.setup.isEmpty)
    }

    @Test func refreshThrottlesFreshBackupsAndMigratesLegacyItems() async throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let legacyService = "dev.ondori.Digues.tests.legacy.\(UUID().uuidString)"
        let suiteName = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let backupDir = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-ic-ref-\(UUID().uuidString)")
        defer {
            ICloudProfile.remove(
                "guest@example.org", service: service, legacyService: legacyService, backupDirectory: backupDir,
                defaults: defaults)
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: backupDir)
        }

        // Seed a legacy item: refreshIfNeeded should migrate it automatically.
        let legacyItem = ICloudProfile.Saved(address: "guest@example.org", name: "Guest", secret: Data(), isLegacy: true)
        #expect(ICloudProfile.store(legacyItem, service: legacyService))

        let core = FakeChatCore(singleContactId: 1)
        core.setConfig("displayname", "Guest")
        await ICloudProfile.refreshIfNeeded(
            core, minimumInterval: 3600, service: service, legacyService: legacyService, backupDirectory: backupDir,
            defaults: defaults)
        #expect(core.setup.count == 1)
        #expect(ICloudProfile.isSaved("guest@example.org", service: service))
        #expect(!ICloudProfile.hasLegacy("guest@example.org", service: legacyService))

        // Running again within minimumInterval must not re-export.
        await ICloudProfile.refreshIfNeeded(
            core, minimumInterval: 3600, service: service, legacyService: legacyService, backupDirectory: backupDir,
            defaults: defaults)
        #expect(core.setup.count == 1)
    }

    @Test func allSkipsIncompleteDraftAndUpdateExistingNeverResurrectsDeletedItem() throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        defer {
            ICloudProfile.remove("draft@example.org", service: service, legacyService: nil, deleteFile: false)
        }
        let secret = Data(repeating: 0xCD, count: 32)
        let draft = ICloudProfile.Saved(
            address: "draft@example.org", name: "Draft", secret: secret, updatedAt: .distantPast, isLegacy: false)
        #expect(ICloudProfile.store(draft, service: service))
        #expect(ICloudProfile.all(service: service, legacyService: nil).isEmpty)

        ICloudProfile.remove("draft@example.org", service: service, legacyService: nil, deleteFile: false)
        let completed = ICloudProfile.Saved(
            address: "draft@example.org", name: "Draft", secret: secret, updatedAt: .now, isLegacy: false)
        #expect(ICloudProfile.updateExistingStatus(completed, service: service) == errSecItemNotFound)
        #expect(!ICloudProfile.isSaved("draft@example.org", service: service))
    }

    @Test func failedPublishRollsBackNewKeychainItemAndRecordsError() async throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let suiteName = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let blockerFile = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-ic-block-\(UUID().uuidString)")
        try Data("not-a-directory".utf8).write(to: blockerFile)
        defer {
            ICloudProfile.remove("guest@example.org", service: service, legacyService: nil, deleteFile: false, defaults: defaults)
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: blockerFile)
        }

        let core = FakeChatCore(singleContactId: 1)
        core.setConfig("displayname", "Anna")
        await #expect(throws: Error.self) {
            _ = try await ICloudProfile.save(
                core, accountId: 1, service: service, legacyService: nil, backupDirectory: blockerFile, defaults: defaults)
        }
        #expect(!ICloudProfile.isSaved("guest@example.org", service: service))
        let status = ICloudProfile.localStatus(for: "guest@example.org", in: defaults)
        #expect(status.lastError != nil)
        #expect(status.lastAttempt != nil)
    }

    @Test func saveRotatesVersionedFileAndAddOnlyNeverOverwritesExistingKey() async throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let suiteName = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let backupDir = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-ic-rot-\(UUID().uuidString)")
        defer {
            ICloudProfile.remove(
                "guest@example.org", service: service, legacyService: nil, backupDirectory: backupDir, defaults: defaults)
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: backupDir)
        }

        let core = FakeChatCore(singleContactId: 1)
        core.setConfig("displayname", "Anna")
        #expect(
            try await ICloudProfile.save(
                core, accountId: 1, service: service, legacyService: nil, backupDirectory: backupDir, defaults: defaults))
        let first = try #require(ICloudProfile.load("guest@example.org", service: service))
        #expect(FileManager.default.fileExists(atPath: backupDir.appendingPathComponent(first.fileName).path))

        let intruder = ICloudProfile.Saved(
            address: "guest@example.org", name: "Intruder", secret: Data(repeating: 0x11, count: 32))
        #expect(ICloudProfile.addOnly(intruder, service: service) == errSecDuplicateItem)
        #expect(ICloudProfile.load("guest@example.org", service: service)?.secret == first.secret)

        #expect(
            try await ICloudProfile.save(
                core, accountId: 1, service: service, legacyService: nil, backupDirectory: backupDir, defaults: defaults))
        let second = try #require(ICloudProfile.load("guest@example.org", service: service))
        #expect(second.fileName != first.fileName)
        #expect(second.secret == first.secret)
        #expect(FileManager.default.fileExists(atPath: backupDir.appendingPathComponent(second.fileName).path))
        #expect(!FileManager.default.fileExists(atPath: backupDir.appendingPathComponent(first.fileName).path))
    }

    @Test func verifyArchiveDetectsTailCorruptionPastFirst4KiB() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-aea-tail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plain = dir.appendingPathComponent("large.tar")
        let encrypted = dir.appendingPathComponent("large.aea")
        var payload = Data(count: 256 * 1024)
        payload.withUnsafeMutableBytes { buf in
            for i in 0..<buf.count { buf[i] = UInt8((i &* 31 ^ (i >> 3)) & 0xFF) }
        }
        try payload.write(to: plain)

        let key = SymmetricKey(size: .bits256)
        try await ICloudProfile.encryptArchive(from: plain, to: encrypted, key: key)
        try await ICloudProfile.verifyArchive(at: encrypted, key: key)

        var bytes = try Data(contentsOf: encrypted)
        bytes[bytes.count - 16] ^= 0xFF
        try bytes.write(to: encrypted)
        await #expect(throws: Error.self) {
            try await ICloudProfile.verifyArchive(at: encrypted, key: key)
        }
    }
}
