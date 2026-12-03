import Chatmail
import Darwin
import Foundation

enum AccountsLocation {
    typealias Opened = (session: CoreSession, accountId: Int?)
    private static let configuredProfileKey = "DiguesHasConfiguredProfile"

    static func open() async throws -> Opened {
        let files = FileManager.default
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-DiguesTempStore") {
                let dir = files.temporaryDirectory.appending(
                    path: "digues-temp-\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)
                try files.createDirectory(at: dir, withIntermediateDirectories: true)
                return try await open(support: dir, group: nil, previouslyConfigured: false)
            }
        #endif
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        #if os(iOS)
            let group = files.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        #else
            // The Mac app keeps its profiles in its own sandbox container.
            let group: URL? = nil
        #endif
        let opened = try await open(
            support: support, group: group,
            previouslyConfigured: UserDefaults.standard.bool(forKey: configuredProfileKey))
        if opened.accountId != nil { rememberConfiguredProfile() }
        return opened
    }

    /// This flag stays in the app's own container if the shared container becomes unavailable.
    static func rememberConfiguredProfile() {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-DiguesTempStore") { return }
        #endif
        UserDefaults.standard.set(true, forKey: configuredProfileKey)
    }

    /// Clears the flag when the user intentionally deletes their last profile so relaunch offers onboarding.
    static func clearConfiguredProfile() {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-DiguesTempStore") { return }
        #endif
        UserDefaults.standard.removeObject(forKey: configuredProfileKey)
    }

    static func open(support: URL, group: URL?, previouslyConfigured: Bool = false) async throws -> Opened {
        let preferred = try resolve(support: support, group: group)
        let legacy = support.appending(path: "accounts", directoryHint: .isDirectory)
        let candidates = preferred == legacy ? [preferred] : [preferred, legacy]
        var newInstallation: Opened?
        for directory in candidates {
            // Core creates and caches an empty manager if its inventory is missing.
            // An established installation must wait for its existing store to be accessible.
            if previouslyConfigured {
                guard try exists(directory.appending(path: "accounts.toml")) else { continue }
            } else if directory != preferred, try !exists(directory) {
                continue
            }
            let opened = try await openStore(at: directory)
            if opened.accountId != nil { return opened }
            if directory == preferred { newInstallation = opened }
        }
        guard !previouslyConfigured, let newInstallation else { throw ProfileUnavailable() }
        return newInstallation
    }

    private static func openStore(at directory: URL) async throws -> Opened {
        let session = try CoreSession(directory: directory)
        #if os(iOS)
            // Profiles hold their private keys: they move to a new iPhone with Link a Device, never in an iCloud backup.
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        #endif
        let accountId = try await AccountSelection.restore(in: session.client)
        if accountId == nil {
            // Core enumerates its inventory, not the database folders on disk.
            // An incomplete inventory must not offer to start over.
            let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let databases = try entries.filter { folder in
                guard UUID(uuidString: folder.lastPathComponent) != nil else { return false }
                return try exists(folder.appending(path: "dc.db"))
            }
            if !databases.isEmpty, databases.count > (try await session.client.getAllAccountIds()).count {
                throw IncompleteInventory()
            }
        }
        return (session, accountId)
    }

    struct IncompleteInventory: LocalizedError {
        var errorDescription: String? {
            String(
                localized:
                    "Digues found message data that it couldn’t match to a profile. Keep the app installed to preserve that data."
            )
        }
    }

    struct ProfileUnavailable: LocalizedError {
        var errorDescription: String? {
            String(
                localized:
                    "Your previous profile is unavailable. Keep Digues installed and try opening it again after unlocking your device."
            )
        }
    }

    static func resolve(support: URL, group: URL?) throws -> URL {
        let old = support.appending(path: "accounts", directoryHint: .isDirectory)
        guard let group else { return old }
        let new = group.appending(path: "accounts", directoryHint: .isDirectory)
        guard try !exists(new), try exists(old) else { return new }

        // Rename the complete inventory, databases, journals and attachments in one
        // filesystem operation. A concurrently created group must never be replaced.
        if renamex_np(old.path, new.path, UInt32(RENAME_EXCL)) == 0 { return new }
        let failure = errno
        if failure == EEXIST || failure == ENOENT, try exists(new) { return new }
        if failure == EXDEV { return old }
        throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
    }

    /// fileExists also returns false for inaccessible data, which would look like a fresh install.
    private static func exists(_ url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }
}
