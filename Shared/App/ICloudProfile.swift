import AppleArchive
import Chatmail
import CryptoKit
import Foundation
import Security
import System

#if os(iOS)
    import UIKit
#endif

/// An encrypted backup of a profile (chats, contacts, media and keys) kept in iCloud Drive, with its 32-byte key
/// synced through iCloud Keychain, so a new device on the same Apple Account can restore the whole profile.
nonisolated enum ICloudProfile {
    static let keychainService = "dev.ondori.Digues.icloud-backup-keys.v1"
    static let legacyKeychainService = "dev.ondori.Digues.icloud-profiles"
    static let containerIdentifier = "iCloud.dev.ondori.Digues"
    static let backgroundTaskIdentifier = "dev.ondori.Digues.icloud-backup"

    enum BackupError: LocalizedError {
        case iCloudUnavailable
        case insufficientSpace
        case archiveFailed
        case backupFileMissing
        case downloadTimedOut
        case legacyUnsupported
        case keychainUnavailable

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
            case .keychainUnavailable:
                String(localized: "iCloud Keychain isn't available right now. Try again in a moment.")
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
        let byteCount: Int64?
        let deviceName: String?

        var id: String { address.lowercased() }
        var hasValidBackupDate: Bool { !isLegacy && updatedAt > .distantPast }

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
            isLegacy: Bool = false, byteCount: Int64? = nil, deviceName: String? = nil
        ) {
            self.address = address
            self.name = name
            self.secret = secret
            self.fileName = fileName ?? ICloudProfile.backupFileName(for: address, secret: secret)
            self.updatedAt = updatedAt
            self.isLegacy = isLegacy
            self.byteCount = byteCount
            self.deviceName = deviceName
        }

        private enum CodingKeys: String, CodingKey {
            case address, name, secret, fileName, updatedAt, isLegacy, byteCount, deviceName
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
            byteCount = try c.decodeIfPresent(Int64.self, forKey: .byteCount)
            deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName)
        }
    }

    struct LocalStatus: Codable, Equatable, Sendable {
        var lastAttempt: Date?
        var lastError: String?
    }

    enum UploadState: Equatable, Sendable {
        case uploaded
        case uploading
        case storageFull
        case error(String)
        case missing
        case unavailable
    }

    static var isICloudDriveAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    static func formattedBackupDate(_ date: Date, includeTime: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = includeTime ? .short : .none
        return formatter.string(from: date)
    }

    static func formattedByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func statusKey(for address: String) -> String {
        "icloudBackup.status.\(address.lowercased())"
    }

    static func localStatus(for address: String, in defaults: UserDefaults = .standard) -> LocalStatus {
        guard let data = defaults.data(forKey: statusKey(for: address)),
            let status = try? JSONDecoder().decode(LocalStatus.self, from: data)
        else { return LocalStatus() }
        return status
    }

    static func recordSuccess(for address: String, at date: Date = .now, in defaults: UserDefaults = .standard) {
        let status = LocalStatus(lastAttempt: date, lastError: nil)
        if let data = try? JSONEncoder().encode(status) {
            defaults.set(data, forKey: statusKey(for: address))
        }
    }

    static func recordFailure(
        _ message: String, for address: String, at date: Date = .now, in defaults: UserDefaults = .standard
    ) {
        let status = LocalStatus(lastAttempt: date, lastError: message)
        if let data = try? JSONEncoder().encode(status) {
            defaults.set(data, forKey: statusKey(for: address))
        }
    }

    static func clearStatus(for address: String, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: statusKey(for: address))
    }

    @concurrent static func uploadState(for saved: Saved, backupDirectory: URL? = nil) async -> UploadState {
        let targetDir: URL
        if let backupDirectory {
            targetDir = backupDirectory
        } else {
            guard FileManager.default.ubiquityIdentityToken != nil else { return .unavailable }
            guard let resolved = defaultBackupDirectory() else { return .unavailable }
            targetDir = resolved
        }
        let file = targetDir.appendingPathComponent(saved.fileName)
        let placeholder = targetDir.appendingPathComponent(".\(saved.fileName).icloud")
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) || fm.fileExists(atPath: placeholder.path) else { return .missing }
        if !fm.fileExists(atPath: file.path) { return .uploaded }

        let keys: Set<URLResourceKey> = [
            .ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey, .ubiquitousItemUploadingErrorKey,
        ]
        let values: URLResourceValues
        do {
            values = try file.resourceValues(forKeys: keys)
        } catch {
            return .error(error.localizedDescription)
        }
        if let uploadError = values.ubiquitousItemUploadingError as NSError? {
            if uploadError.domain == NSCocoaErrorDomain,
                uploadError.code == NSUbiquitousFileNotUploadedDueToQuotaError
            {
                return .storageFull
            }
            return .error(uploadError.localizedDescription)
        }
        if values.ubiquitousItemIsUploading == true { return .uploading }
        if values.ubiquitousItemIsUploaded == false { return .uploading }
        return .uploaded
    }

    private struct LegacySaved: Decodable {
        let address: String
        let name: String
    }

    static func backupFileName(for address: String, secret: Data = Data(), version: String? = nil) -> String {
        let addrHash = SHA256.hash(data: Data(address.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        guard !secret.isEmpty else { return addrHash + ".aea" }
        let keyHash = SHA256.hash(data: secret).prefix(8).map { String(format: "%02x", $0) }.joined()
        if let version, !version.isEmpty {
            return "\(addrHash)-\(keyHash)-\(version).aea"
        }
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

    /// Every profile saved under this Apple Account (complete v1 encrypted backups first, then any unmigrated legacy entries).
    static func all(
        service: String = keychainService,
        legacyService: String? = legacyKeychainService
    ) -> [Saved] {
        let current = readItems(service: service) { data in
            guard let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.hasValidBackupDate else {
                return nil
            }
            return saved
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
        try? loadResult(address, service: service)
    }

    /// Distinguishes an absent Keychain item (`nil`) from transient Keychain errors (throws), so a backup never
    /// mistakes a locked/unavailable Keychain for a missing key and overwrites the real secret.
    static func loadResult(_ address: String, service: String = keychainService) throws -> Saved? {
        var query = item(address, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
            let decoded = try? JSONDecoder().decode(Saved.self, from: data)
        else {
            throw BackupError.keychainUnavailable
        }
        return decoded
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

    /// Inserts a brand-new Keychain item exclusively (`SecItemAdd`); fails with `errSecDuplicateItem` instead of
    /// overwriting an existing key.
    static func addOnly(_ saved: Saved, service: String = keychainService) -> OSStatus {
        guard let data = try? JSONEncoder().encode(saved) else { return errSecParam }
        var add = item(saved.address, service: service)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil)
    }

    /// Updates an existing Keychain entry without re-creating it if another device or "Turn Off & Delete" removed it.
    static func updateExistingStatus(_ saved: Saved, service: String = keychainService) -> OSStatus {
        guard let data = try? JSONEncoder().encode(saved) else { return errSecParam }
        let update = [kSecValueData as String: data] as CFDictionary
        return SecItemUpdate(item(saved.address, service: service) as CFDictionary, update)
    }

    static func updateExisting(_ saved: Saved, service: String = keychainService) -> Bool {
        updateExistingStatus(saved, service: service) == errSecSuccess
    }

    static func remove(
        _ address: String,
        service: String = keychainService,
        legacyService: String? = legacyKeychainService,
        backupDirectory: URL? = nil,
        deleteFile: Bool = true,
        defaults: UserDefaults = .standard
    ) {
        let existing = load(address, service: service)
        let fileName = existing?.fileName ?? backupFileName(for: address)
        SecItemDelete(item(address, service: service) as CFDictionary)
        if let legacyService {
            SecItemDelete(item(address, service: legacyService) as CFDictionary)
        }
        clearStatus(for: address, in: defaults)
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

    /// Exports an encrypted backup of `accountId`, wraps it in Apple Encrypted Archive, writes the `.aea` file into
    /// the iCloud container, and updates the key metadata in iCloud Keychain only after publication succeeds.
    /// Returns false if iCloud Keychain refused the key.
    static func save(
        _ client: any CoreClient,
        accountId: Int,
        service: String = keychainService,
        legacyService: String? = legacyKeychainService,
        backupDirectory: URL? = nil,
        defaults: UserDefaults = .standard,
        deviceName: String? = nil
    ) async throws -> Bool {
        guard let address = await RecoveryKey.profile(client, accountId: accountId) else { throw CoreError.invalidResponse }
        let name = (try await client.getConfig(accountId: accountId, key: "displayname")) ?? ""
        let targetDirectory: URL
        if let backupDirectory {
            targetDirectory = backupDirectory
        } else if let resolved = await resolveDefaultDirectory() {
            targetDirectory = resolved
        } else {
            recordFailure(BackupError.iCloudUnavailable.localizedDescription, for: address, in: defaults)
            throw BackupError.iCloudUnavailable
        }

        // Reuse the existing key for this address so a second device never invalidates an existing backup.
        // Fail loudly on transient Keychain errors instead of treating them as a missing key.
        let existing: Saved?
        do {
            existing = try loadResult(address, service: service)
        } catch {
            recordFailure(error.localizedDescription, for: address, in: defaults)
            throw error
        }
        let secret = try existing?.secret ?? randomSecret()
        let resolvedDevice =
            if let deviceName {
                deviceName
            } else {
                await currentDeviceName()
            }

        let blobDir = (try? await client.request("get_blob_dir", [accountId], as: String?.self)) ?? nil
        let requiredBytes = await requiredFreeSpace(blobDir: blobDir)
        guard await hasEnoughFreeSpace(minimumBytes: requiredBytes) else {
            recordFailure(BackupError.insufficientSpace.localizedDescription, for: address, in: defaults)
            throw BackupError.insufficientSpace
        }

        #if os(iOS)
            let bgGuard = await MainActor.run { BackgroundTaskGuard(client: client, accountId: accountId) }
            defer { Task { @MainActor in bgGuard.end() } }
        #endif

        // Publish under a fresh versioned filename so the previous backup stays intact until Keychain commits.
        let versionTag = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased())
        let newFileName = backupFileName(for: address, secret: secret, version: versionTag)
        let draft = Saved(
            address: address, name: name, secret: secret, fileName: newFileName,
            updatedAt: existing?.updatedAt ?? .distantPast, isLegacy: false,
            byteCount: existing?.byteCount, deviceName: existing?.deviceName)
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Digues-icloud-\(UUID().uuidString)", isDirectory: true)
        var createdKeychainItem = false
        do {
            try Task.checkCancellation()
            try await createDirectory(tempDirectory)
            // Intentionally runs without CoreIOLock: export_backup does not rewrite accounts.toml, and holding a
            // shared-container flock across a long export risks 0xdead10cc termination on iOS suspension.
            try await withTaskCancellationHandler {
                _ = try await client.request(
                    "export_backup", [accountId, tempDirectory.path, draft.passphrase], as: CoreNull.self)
            } onCancel: {
                Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) }
            }
            try Task.checkCancellation()
            guard let tarFile = await firstBackupFile(in: tempDirectory) else { throw CoreError.invalidResponse }
            let encryptedFile = tempDirectory.appendingPathComponent(newFileName)
            try await encryptArchive(from: tarFile, to: encryptedFile, key: draft.archiveKey)
            try Task.checkCancellation()
            try await verifyArchive(at: encryptedFile, key: draft.archiveKey)
            let byteCount = await fileSize(at: encryptedFile)
            try Task.checkCancellation()

            // Verify iCloud Keychain accepts a new key exclusively (`SecItemAdd`), never overwriting an existing key.
            if existing == nil {
                guard addOnly(draft, service: service) == errSecSuccess else {
                    await removeItem(tempDirectory)
                    recordFailure(refusedMessage, for: address, in: defaults)
                    return false
                }
                createdKeychainItem = true
            }

            let destination = targetDirectory.appendingPathComponent(newFileName)
            try await publishFile(from: encryptedFile, to: destination, in: targetDirectory)

            let finalSaved = Saved(
                address: address, name: name, secret: secret, fileName: newFileName, updatedAt: .now, isLegacy: false,
                byteCount: byteCount, deviceName: resolvedDevice)
            // Update only: if removed mid-export (`errSecItemNotFound`), drop only the new file and exit cleanly;
            // on any transient Keychain error, drop only the new file so the previous backup remains intact.
            let updateStatus = updateExistingStatus(finalSaved, service: service)
            if updateStatus == errSecItemNotFound {
                await deleteBackupFile(fileName: newFileName, directory: targetDirectory)
                await removeItem(tempDirectory)
                return false
            }
            guard updateStatus == errSecSuccess else {
                await deleteBackupFile(fileName: newFileName, directory: targetDirectory)
                await removeItem(tempDirectory)
                let err = BackupError.keychainUnavailable
                recordFailure(err.localizedDescription, for: address, in: defaults)
                throw err
            }
            if let oldFileName = existing?.fileName, oldFileName != newFileName {
                await deleteBackupFile(fileName: oldFileName, directory: targetDirectory)
            }
            if let legacyService {
                SecItemDelete(item(address, service: legacyService) as CFDictionary)
            }
            recordSuccess(for: address, in: defaults)
            await removeItem(tempDirectory)
            return true
        } catch {
            if createdKeychainItem {
                SecItemDelete(item(address, service: service) as CFDictionary)
            }
            if !(error is CancellationError) {
                recordFailure(error.localizedDescription, for: address, in: defaults)
            }
            await removeItem(tempDirectory)
            throw error
        }
    }

    /// Refreshes opted-in profiles at most once per `minimumInterval` and migrates legacy Keychain-only entries.
    static func refreshIfNeeded(
        _ client: any CoreClient,
        minimumInterval: TimeInterval = 24 * 60 * 60,
        retryBackoff: TimeInterval = 60 * 60,
        service: String = keychainService,
        legacyService: String? = legacyKeychainService,
        backupDirectory: URL? = nil,
        defaults: UserDefaults = .standard,
        performSave: ((Int) async throws -> Bool)? = nil
    ) async {
        guard let ids = try? await client.getAllAccountIds() else { return }
        for id in ids {
            guard !Task.isCancelled else { return }
            guard let address = await RecoveryKey.profile(client, accountId: id) else { continue }
            let status = localStatus(for: address, in: defaults)
            if let lastAttempt = status.lastAttempt, status.lastError != nil,
                Date.now.timeIntervalSince(lastAttempt) < retryBackoff
            {
                continue
            }
            let needsSave: Bool
            if let saved = load(address, service: service) {
                needsSave = Date.now.timeIntervalSince(saved.updatedAt) >= minimumInterval
            } else if let legacyService, hasLegacy(address, service: legacyService) {
                needsSave = true
            } else {
                needsSave = false
            }
            guard needsSave else { continue }
            if let performSave {
                _ = try? await performSave(id)
            } else {
                _ = try? await save(
                    client, accountId: id, service: service, legacyService: legacyService, backupDirectory: backupDirectory,
                    defaults: defaults)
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

    /// Streams the full `.aea` archive to EOF to verify every authenticated block and HMAC before publishing.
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
        var decClosed = false
        defer { if !decClosed { try? decStream.close() } }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            try Task.checkCancellation()
            let readCount = try buffer.withUnsafeMutableBytes { try decStream.read(into: $0) }
            if readCount == 0 { break }
        }
        try decStream.close()
        decClosed = true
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

    private static func currentDeviceName() async -> String? {
        #if os(iOS)
            let name = await MainActor.run { UIDevice.current.name }
            return name.isEmpty ? nil : name
        #else
            return await macDeviceName()
        #endif
    }

    #if os(macOS)
        @concurrent private static func macDeviceName() async -> String? {
            let name = Host.current().localizedName
            return name?.isEmpty == false ? name : nil
        }
    #endif

    /// Estimates space needed for `.tar` + `.aea` coexisting in tmp (~2.2× profile size, floor 64 MB).
    @concurrent private static func requiredFreeSpace(blobDir: String?) async -> Int64 {
        let floor: Int64 = 64 * 1024 * 1024
        guard let blobDir, !blobDir.isEmpty else { return floor }
        let accountDir = URL(fileURLWithPath: blobDir).deletingLastPathComponent()
        let total = directorySize(at: accountDir)
        return max(floor, Int64(Double(total) * 2.2))
    }

    private static func directorySize(at url: URL) -> Int64 {
        guard
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles])
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    @concurrent private static func fileSize(at url: URL) async -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize else { return nil }
        return Int64(size)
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

    /// Removes temporary directories left behind if the app was terminated mid-export or mid-restore.
    @concurrent static func sweepLeftovers(in directory: URL = FileManager.default.temporaryDirectory) async {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix("Digues-icloud-") {
                try? fm.removeItem(at: item)
            }
        }
    }
}

#if os(iOS)
    /// Ends the iOS background task exactly once, stopping any in-flight core export if iOS expires it.
    @MainActor
    private final class BackgroundTaskGuard {
        private var taskId: UIBackgroundTaskIdentifier = .invalid

        init(client: any CoreClient, accountId: Int) {
            taskId = UIApplication.shared.beginBackgroundTask(withName: "iCloudBackup") { [weak self] in
                Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) }
                self?.end()
            }
        }

        func end() {
            guard taskId != .invalid else { return }
            let id = taskId
            taskId = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
    }
#endif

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
