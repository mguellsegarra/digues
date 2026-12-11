import Chatmail
import Foundation
import Security

/// A profile's identity (name, relay logins and private keys) kept in iCloud Keychain, opt-in, so a new device signed
/// in to the same Apple Account can bring the profile back. Chats are not included.
nonisolated enum ICloudProfile {
    static let keychainService = "dev.ondori.Digues.icloud-profiles"

    struct Saved: Codable, Sendable, Identifiable {
        let address: String
        let name: String
        /// Armored private keys, the default one last: core makes the last imported key the default.
        let keys: [String]
        let transports: [TransportLogin]

        var id: String { address.lowercased() }
    }

    // MARK: Keychain

    /// Every profile saved under this Apple Account, newest first. Empty when there is none or iCloud Keychain is off.
    static func all(service: String = keychainService) -> [Saved] {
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
            .compactMap { ($0[kSecValueData as String] as? Data).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } }
    }

    static func isSaved(_ address: String, service: String = keychainService) -> Bool {
        var query = item(address, service: service)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    /// Writes the profile, or leaves the item alone when nothing changed so iCloud has nothing to sync.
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

    static func remove(_ address: String, service: String = keychainService) {
        SecItemDelete(item(address, service: service) as CFDictionary)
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

    // MARK: Core

    /// Reads the profile's identity from core. Throws when core can't export its keys or list its relays.
    static func snapshot(_ client: any CoreClient, accountId: Int) async throws -> Saved {
        guard let address = await RecoveryKey.profile(client, accountId: accountId) else { throw CoreError.invalidResponse }
        let name = (try await client.getConfig(accountId: accountId, key: "displayname")) ?? ""
        let transports = try await client.request("list_transports", [accountId], as: [TransportLogin].self)
        let keys = try await withKeyDirectory { directory in
            _ = try await client.request("export_self_keys", [accountId, directory.path, String?.none], as: CoreNull.self)
            return await privateKeys(in: directory)
        }
        guard !keys.isEmpty, !transports.isEmpty else { throw CoreError.invalidResponse }
        return Saved(address: address, name: name, keys: keys, transports: transports)
    }

    /// Saves the profile now. False when iCloud Keychain refused it.
    static func save(_ client: any CoreClient, accountId: Int, service: String = keychainService) async throws -> Bool {
        // Another device may restore it: the relay must keep messages for both, as after a backup export.
        try await client.setConfig(accountId: accountId, key: "bcc_self", value: "1")
        return store(try await snapshot(client, accountId: accountId), service: service)
    }

    /// Keeps saved profiles current: relays added after the first save would otherwise be missing on a new device.
    static func refresh(_ client: any CoreClient, service: String = keychainService) async {
        guard let ids = try? await client.getAllAccountIds() else { return }
        for id in ids {
            guard let address = await RecoveryKey.profile(client, accountId: id), isSaved(address, service: service),
                let saved = try? await snapshot(client, accountId: id)
            else { continue }
            _ = store(saved, service: service)
        }
    }

    /// Brings a saved profile into an unconfigured account: keys first, so core doesn't make new ones, then the relays.
    static func restore(
        _ saved: Saved, into accountId: Int, client: any CoreClient,
        confirm: () async throws -> Void = {
            try await DeviceOwner.confirm(String(localized: "Restore your profile from iCloud"))
        }
    ) async throws {
        try await confirm()
        try await withKeyDirectory { directory in
            for file in try await write(saved.keys, to: directory) {
                _ = try await client.request("import_self_keys", [accountId, file.path, String?.none], as: CoreNull.self)
            }
        }
        if !saved.name.isEmpty { try await client.setConfig(accountId: accountId, key: "displayname", value: saved.name) }
        // The first device may still be in use: without this, the relay deletes what either device downloads.
        try await client.setConfig(accountId: accountId, key: "bcc_self", value: "1")
        guard let first = saved.transports.first else { throw CoreError.invalidResponse }
        _ = try await client.request("add_or_update_transport", [accountId, first], as: CoreNull.self)
        // The profile works with its first relay; one that no longer answers is left out.
        for transport in saved.transports.dropFirst() {
            _ = try? await client.request("add_or_update_transport", [accountId, transport], as: CoreNull.self)
        }
    }

    /// Private keys in an export directory, the default one last.
    static func ordered(_ files: [(name: String, text: String)]) -> [String] {
        files.filter { $0.name.hasPrefix("private-key-") }
            .sorted { ($0.name.contains("-default-") ? 1 : 0, $0.name) < ($1.name.contains("-default-") ? 1 : 0, $1.name) }
            .map(\.text)
    }

    @concurrent private static func privateKeys(in directory: URL) async -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return ordered(
            files.compactMap { url in (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) } })
    }

    @concurrent private static func write(_ keys: [String], to directory: URL) async throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try keys.enumerated().map { index, key in
            let file = directory.appendingPathComponent("key-\(index).asc")
            try key.write(to: file, atomically: true, encoding: .utf8)
            return file
        }
    }

    /// Runs `body` with a fresh temporary directory and deletes it afterwards: the keys in it are not locked.
    private static func withKeyDirectory<T: Sendable>(_ body: (URL) async throws -> T) async throws -> T {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-keys-\(UUID().uuidString)")
        do {
            let result = try await body(directory)
            await remove(directory)
            return result
        } catch {
            await remove(directory)
            throw error
        }
    }

    @concurrent private static func remove(_ url: URL) async {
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
