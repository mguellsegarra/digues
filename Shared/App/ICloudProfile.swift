import AppleArchive
import Chatmail
import CryptoKit
import Foundation
import Security
import System

/// An encrypted backup of a profile (chats, contacts, media and keys) kept in iCloud Drive, with its 32-byte key
/// synced through iCloud Keychain, so a new device on the same Apple Account can restore the whole profile.
nonisolated enum ICloudProfile {
    static let keychainService = "dev.ondori.Digues.icloud-backup-keys.v1"
    static let legacyKeychainService = "dev.ondori.Digues.icloud-profiles"
    static let containerIdentifier = "iCloud.dev.ondori.Digues"

    enum BackupError: LocalizedError {
        case iCloudUnavailable
        case insufficientSpace
        case archiveFailed
        case backupFileMissing
        case downloadTimedOut
        case legacyUnsupported

        var errorDescription: String? {
            switch self {
            case .iCloudUnavailable:
                String(
                    localized:
                        "iCloud Drive isn't available. Check that you're signed in to iCloud and that iCloud Drive is turned on.")
            case .insufficientSpace:
                String(localized: "Not enough free storage on this device to prepare the iCloud backup.")
            case .archiveFailed:
                String(localized: "Couldn't encrypt or decrypt the iCloud backup archive.")
            case .backupFileMissing:
                String(localized: "The iCloud backup file couldn't be found yet. Try again in a moment.")
            case .downloadTimedOut:
                String(localized: "Downloading your backup from iCloud timed out. Check your connection and try again.")
            case .legacyUnsupported:
                String(
                    localized:
                        "This iCloud profile uses an older format. Open Digues on your other device and turn on iCloud Backup again, or link your device."
                )
            }
        }
    }

    struct Saved: Codable, Sendable, Identifiable {
        let address: String
        let name: String
        /// 32-byte random secret synced in iCloud Keychain; empty for legacy items that can no longer be restored.
        let secret: Data
        let fileName: String
        let updatedAt: Date
        let isLegacy: Bool

        var id: String { address.lowercased() }

        /// Passphrase passed to core's `export_backup` / `import_backup` (encrypts the SQLite database).
        var passphrase: String { secret.base64EncodedString() }

        /// Domain-separated 256-bit key for Apple Encrypted Archive (encrypts the entire tar including media blobs).
        var archiveKey: SymmetricKey {
            var material = Data("digues-icloud-aea-v1:".utf8)
            material.append(secret)
            return SymmetricKey(data: SHA256.hash(data: material))
        }

        init(
            address: String, name: String, secret: Data, fileName: String? = nil, updatedAt: Date = .now,
            isLegacy: Bool = false
        ) {
            self.address = address
            self.name = name
            self.secret = secret
            self.fileName = fileName ?? ICloudProfile.backupFileName(for: address, secret: secret)
            self.updatedAt = updatedAt
            self.isLegacy = isLegacy
        }

        private enum CodingKeys: String, CodingKey {
            case address, name, secret, fileName, updatedAt, isLegacy
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            address = try c.decode(String.self, forKey: .address)
            name = try c.decode(String.self, forKey: .name)
            secret = try c.decode(Data.self, forKey: .secret)
            fileName =
                try c.decodeIfPresent(String.self, forKey: .fileName)
                ?? ICloudProfile.backupFileName(for: address, secret: secret)
            updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
            isLegacy = try c.decodeIfPresent(Bool.self, forKey: .isLegacy) ?? false
        }
    }

    private struct LegacySaved: Decodable {
        let address: String
        let name: String
    }

    static func backupFileName(for address: String, secret: Data = Data()) -> String {
        let addrHash = SHA256.hash(data: Data(address.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        guard !secret.isEmpty else { return addrHash + ".aea" }
        let keyHash = SHA256.hash(data: secret).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(addrHash)-\(keyHash).aea"
    }

    /// Hidden `Backups/` directory inside the iCloud container (outside `Documents/`, so hidden from Files).
    static func defaultBackupDirectory() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier)?
            .appendingPathComponent("Backups", isDirectory: true)
            ?? FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Backups", isDirectory: true)
    }

    // MARK: Keychain

    /// Every profile saved under this Apple Account (v1 encrypted backups first, then any unmigrated legacy entries).
    static func all(
        service: String = keychainService,
        legacyService: String? = legacyKeychainService
    ) -> [Saved] {
        let current = readItems(service: service) { data in
            try? JSONDecoder().decode(Saved.self, from: data)
        }
        guard let legacyService else { return current }
        let seen = Set(current.map(\.id))
        let legacy = readItems(service: legacyService) { data in
            guard let old = try? JSONDecoder().decode(LegacySaved.self, from: data) else { return nil }
            let id = old.address.lowercased()
            guard !seen.contains(id) else { return nil }
            return Saved(address: old.address, name: old.name, secret: Data(), updatedAt: .distantPast, isLegacy: true)
        }
        return current + legacy
    }

    static func load(_ address: String, service: String = keychainService) -> Saved? {
        var query = item(address, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    static func isSaved(_ address: String, service: String = keychainService) -> Bool {
        var query = item(address, service: service)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func hasLegacy(_ address: String, service: String = legacyKeychainService) -> Bool {
        var query = item(address, service: service)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    /// Writes the profile key metadata, or leaves the item alone when nothing changed so iCloud has nothing to sync.
    static func store(_ saved: Saved, service: String = keychainService) -> Bool {
        guard let data = try? JSONEncoder().encode(saved) else { return false }
        var query = item(saved.address, service: service)
        query[kSecReturnData as String] = true
        var current: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &current) == errSecSuccess {
            if current as? Data == data { return true }
            let update = [kSecValueData as String: data] as CFDictionary
            return SecItemUpdate(item(saved.address, service: service) as CFDictionary, update) == errSecSuccess
        }
        var add = item(saved.address, service: service)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func remove(
        _ address: String,
        service: String = keychainService,
        legacyService: String? = legacyKeychainService,
        backupDirectory: URL? = nil,
        deleteFile: Bool = true
    ) {
        let existing = load(address, service: service)
        let fileName = existing?.fileName ?? backupFileName(for: address)
        SecItemDelete(item(address, service: service) as CFDictionary)
        if let legacyService {
            SecItemDelete(item(address, service: legacyService) as CFDictionary)
        }
        if deleteFile {
            Task(priority: .utility) {
                await deleteBackupFile(fileName: fileName, directory: backupDirectory)
            }
        }
    }

    @concurrent private static func deleteBackupFile(fileName: String, directory: URL?) async {
        guard let targetDir = directory ?? defaultBackupDirectory() else { return }
        let file = targetDir.appendingPathComponent(fileName)
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forDeleting, error: &coordError) { url in
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func readItems(service: String, decode: (Data) -> Saved?) -> [Saved] {
        var query = base(service: service)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let items = result as? [[String: Any]]
        else { return [] }
        return
            items
            .sorted {
                ($0[kSecAttrModificationDate as String] as? Date ?? .distantPast)
                    > ($1[kSecAttrModificationDate as String] as? Date ?? .distantPast)
            }
            .compactMap { ($0[kSecValueData as String] as? Data).flatMap(decode) }
    }

    private static func base(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrSynchronizable as String: true, kSecUseDataProtectionKeychain as String: true,
        ]
    }

    private static func item(_ address: String, service: String) -> [String: Any] {
        var item = base(service: service)
        item[kSecAttrAccount as String] = address.lowercased()
        return item
    }

    private static func randomSecret() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw BackupError.archiveFailed }
        return Data(bytes)
    }

    // MARK: Core + iCloud Drive

    /// Exports an encrypted backup of `accountId`, wraps it in Apple Encrypted Archive, saves its key in iCloud
    /// Keychain, and writes the `.aea` file into the iCloud container. Returns false if iCloud Keychain refused it.
    static func save(
        _ client: any CoreClient,
        accountId: Int,
        service: String = keychainService,
        legacyService: String? = legacyKeychainService,
        backupDirectory: URL? = nil
    ) async throws -> Bool {
        guard let address = await RecoveryKey.profile(client, accountId: accountId) else { throw CoreError.invalidResponse }
        let name = (try await client.getConfig(accountId: accountId, key: "displayname")) ?? ""
        let targetDirectory: URL
        if let backupDirectory {
            targetDirectory = backupDirectory
        } else if let resolved = await resolveDefaultDirectory() {
            targetDirectory = resolved
        } else {
            throw BackupError.iCloudUnavailable
        }

        // Reuse the existing key for this address so a second device never invalidates an existing backup.
        let secret = try load(address, service: service)?.secret ?? randomSecret()
        let saved = Saved(address: address, name: name, secret: secret, updatedAt: .now, isLegacy: false)

        guard await hasEnoughFreeSpace() else { throw BackupError.insufficientSpace }

        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Digues-icloud-\(UUID().uuidString)", isDirectory: true)
        do {
            try await createDirectory(tempDirectory)
            let tarFile = try await CoreIOLock.holding {
                _ = try await client.request(
                    "export_backup", [accountId, tempDirectory.path, saved.passphrase], as: CoreNull.self)
                guard let file = await firstBackupFile(in: tempDirectory) else { throw CoreError.invalidResponse }
                return file
            }
            let encryptedFile = tempDirectory.appendingPathComponent(saved.fileName)
            try await encryptArchive(from: tarFile, to: encryptedFile, key: saved.archiveKey)
            try await verifyArchive(at: encryptedFile, key: saved.archiveKey)

            guard store(saved, service: service) else {
                await removeItem(tempDirectory)
                return false
            }

            let destination = targetDirectory.appendingPathComponent(saved.fileName)
            try await publishFile(from: encryptedFile, to: destination, in: targetDirectory)
            if let legacyService {
                SecItemDelete(item(address, service: legacyService) as CFDictionary)
            }
            await removeItem(tempDirectory)
            return true
        } catch {
            await removeItem(tempDirectory)
            throw error
        }
    }

    /// Refreshes opted-in profiles at most once per `minimumInterval` and migrates legacy Keychain-only entries.
    static func refreshIfNeeded(
        _ client: any CoreClient,
        minimumInterval: TimeInterval = 24 * 60 * 60,
        service: String = keychainService,
        legacyService: String? = legacyKeychainService,
        backupDirectory: URL? = nil
    ) async {
        guard let ids = try? await client.getAllAccountIds() else { return }
        for id in ids {
            guard !Task.isCancelled else { return }
            guard let address = await RecoveryKey.profile(client, accountId: id) else { continue }
            if let saved = load(address, service: service) {
                guard Date.now.timeIntervalSince(saved.updatedAt) >= minimumInterval else { continue }
                _ = try? await save(
                    client, accountId: id, service: service, legacyService: legacyService, backupDirectory: backupDirectory)
            } else if let legacyService, hasLegacy(address, service: legacyService) {
                _ = try? await save(
                    client, accountId: id, service: service, legacyService: legacyService, backupDirectory: backupDirectory)
            }
        }
    }

    /// Restores a saved iCloud Drive backup into an unconfigured account: downloads if needed, decrypts into temp
    /// storage, imports via `import_backup`, and deletes the temp copy.
    static func restore(
        _ saved: Saved,
        into accountId: Int,
        client: any CoreClient,
        backupDirectory: URL? = nil,
        confirm: () async throws -> Void = {
            try await DeviceOwner.confirm(String(localized: "Restore your profile from iCloud"))
        }
    ) async throws {
        guard !saved.isLegacy, !saved.secret.isEmpty else { throw BackupError.legacyUnsupported }
        try await confirm()

        let sourceDirectory: URL
        if let backupDirectory {
            sourceDirectory = backupDirectory
        } else if let resolved = await resolveDefaultDirectory() {
            sourceDirectory = resolved
        } else {
            throw BackupError.iCloudUnavailable
        }

        let sourceFile = sourceDirectory.appendingPathComponent(saved.fileName)
        try await ensureDownloaded(sourceFile)

        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Digues-icloud-restore-\(UUID().uuidString)", isDirectory: true)
        do {
            try await createDirectory(tempDirectory)
            let localEncrypted = tempDirectory.appendingPathComponent(saved.fileName)
            try await copyCoordinated(from: sourceFile, to: localEncrypted)
            let decryptedTar = tempDirectory.appendingPathComponent("restore.tar")
            try await decryptArchive(from: localEncrypted, to: decryptedTar, key: saved.archiveKey)
            try await CoreIOLock.holding {
                _ = try await client.request(
                    "import_backup", [accountId, decryptedTar.path, saved.passphrase], as: CoreNull.self)
            }
            await removeItem(tempDirectory)
        } catch {
            await removeItem(tempDirectory)
            throw error
        }
    }

    // MARK: Streaming Apple Encrypted Archive

    @concurrent static func encryptArchive(from source: URL, to destination: URL, key: SymmetricKey) async throws {
        let context = ArchiveEncryptionContext(
            profile: .hkdf_sha256_aesctr_hmac__symmetric__none, compressionAlgorithm: .lzfse)
        try context.setSymmetricKey(key)

        guard
            let readStream = ArchiveByteStream.fileStream(
                path: FilePath(source.path), mode: .readOnly, options: [], permissions: FilePermissions(rawValue: 0o600)),
            let writeStream = ArchiveByteStream.fileStream(
                path: FilePath(destination.path), mode: .writeOnly, options: [.create, .truncate],
                permissions: FilePermissions(rawValue: 0o600))
        else {
            throw BackupError.archiveFailed
        }
        var writeClosed = false
        var encClosed = false
        defer {
            try? readStream.close()
            if !writeClosed { try? writeStream.close() }
        }
        guard let encStream = ArchiveByteStream.encryptionStream(writingTo: writeStream, encryptionContext: context) else {
            throw BackupError.archiveFailed
        }
        defer {
            if !encClosed { try? encStream.close() }
        }
        _ = try ArchiveByteStream.process(readingFrom: readStream, writingTo: encStream)
        try encStream.close()
        encClosed = true
        try writeStream.close()
        writeClosed = true
    }

    /// Confirms the written `.aea` header and HMAC can be opened with `key` before replacing any previous backup.
    @concurrent static func verifyArchive(at source: URL, key: SymmetricKey) async throws {
        guard
            let readStream = ArchiveByteStream.fileStream(
                path: FilePath(source.path), mode: .readOnly, options: [], permissions: FilePermissions(rawValue: 0o600))
        else {
            throw BackupError.archiveFailed
        }
        defer { try? readStream.close() }
        guard let context = ArchiveEncryptionContext(from: readStream) else {
            throw BackupError.archiveFailed
        }
        try context.setSymmetricKey(key)
        guard let decStream = ArchiveByteStream.decryptionStream(readingFrom: readStream, encryptionContext: context) else {
            throw BackupError.archiveFailed
        }
        defer { try? decStream.close() }
        var probe = [UInt8](repeating: 0, count: 4096)
        _ = try probe.withUnsafeMutableBytes { try decStream.read(into: $0) }
    }

    @concurrent static func decryptArchive(from source: URL, to destination: URL, key: SymmetricKey) async throws {
        guard
            let readStream = ArchiveByteStream.fileStream(
                path: FilePath(source.path), mode: .readOnly, options: [], permissions: FilePermissions(rawValue: 0o600))
        else {
            throw BackupError.archiveFailed
        }
        defer { try? readStream.close() }

        guard let context = ArchiveEncryptionContext(from: readStream) else {
            throw BackupError.archiveFailed
        }
        try context.setSymmetricKey(key)

        guard
            let decStream = ArchiveByteStream.decryptionStream(readingFrom: readStream, encryptionContext: context),
            let writeStream = ArchiveByteStream.fileStream(
                path: FilePath(destination.path), mode: .writeOnly, options: [.create, .truncate],
                permissions: FilePermissions(rawValue: 0o600))
        else {
            throw BackupError.archiveFailed
        }
        defer {
            try? decStream.close()
            try? writeStream.close()
        }
        _ = try ArchiveByteStream.process(readingFrom: decStream, writingTo: writeStream)
    }

    // MARK: File helpers

    @concurrent private static func resolveDefaultDirectory() async -> URL? {
        defaultBackupDirectory()
    }

    @concurrent private static func hasEnoughFreeSpace(minimumBytes: Int64 = 64 * 1024 * 1024) async -> Bool {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage else { return true }
        return available >= minimumBytes
    }

    @concurrent private static func createDirectory(_ url: URL) async throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    @concurrent private static func firstBackupFile(in directory: URL) async -> URL? {
        let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return items?.first {
            $0.pathExtension == "tar"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
            ?? items?.first { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    @concurrent private static func publishFile(from source: URL, to destination: URL, in directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var coordError: NSError?
        var moveError: Error?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordError) { url in
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    _ = try FileManager.default.replaceItemAt(url, withItemAt: source)
                } else {
                    try FileManager.default.moveItem(at: source, to: url)
                }
            } catch {
                moveError = error
            }
        }
        if let coordError { throw coordError }
        if let moveError { throw moveError }
    }

    @concurrent private static func ensureDownloaded(_ file: URL) async throws {
        let fm = FileManager.default
        let placeholder = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")

        // On a freshly set-up device, the ubiquitous listing may take a few seconds to appear.
        let appearDeadline = ContinuousClock.now + .seconds(20)
        while !fm.fileExists(atPath: file.path) && !fm.fileExists(atPath: placeholder.path) {
            guard ContinuousClock.now < appearDeadline else { throw BackupError.backupFileMissing }
            try await Task.sleep(for: .milliseconds(500))
        }

        if fm.fileExists(atPath: file.path) {
            let status = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                .ubiquitousItemDownloadingStatus
            if status == nil || status == .current {
                return
            }
        }

        try fm.startDownloadingUbiquitousItem(at: file)
        var lastProgress: Double = -1
        var stallDeadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < stallDeadline {
            try Task.checkCancellation()
            let values = try? file.resourceValues(
                forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey])
            if let downloadError = values?.ubiquitousItemDownloadingError {
                throw downloadError
            }
            let status = values?.ubiquitousItemDownloadingStatus
            if fm.fileExists(atPath: file.path), status == nil || status == .current {
                return
            }
            let size = Double((try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.doubleValue ?? 0)
            if size > lastProgress {
                lastProgress = size
                stallDeadline = ContinuousClock.now + .seconds(60)
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw BackupError.downloadTimedOut
    }

    @concurrent private static func copyCoordinated(from source: URL, to destination: URL) async throws {
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordError) { url in
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordError { throw coordError }
        if let copyError { throw copyError }
    }

    @concurrent private static func removeItem(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }
}

extension ICloudProfile {
    /// Shown when the Keychain refuses the item, usually because iCloud Keychain is off.
    static var refusedMessage: String {
        #if os(macOS)
            String(
                localized:
                    "Digues couldn't save your profile to iCloud. Check that you're signed in to iCloud and that Passwords is turned on in System Settings, then try again."
            )
        #else
            String(
                localized:
                    "Digues couldn't save your profile to iCloud. Check that you're signed in to iCloud and that Passwords is turned on in Settings, then try again."
            )
        #endif
    }
}
