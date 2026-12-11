import Chatmail
import Foundation
import Security

/// A profile's backup key: 24 base32 characters in groups of 4, kept in this device's Keychain only.
nonisolated enum RecoveryKey {
    static let keychainService = "dev.ondori.Digues.recovery-keys"
    /// RFC 4648 base32: no 0, 1, 8 or 9 to mistake for O, I or B.
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    /// A new random key such as `K7QD-2M4X-…`; nil only if the system RNG fails.
    static func generate() -> String? {
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        return grouped(String(bytes.map { alphabet[Int($0 & 31)] }))
    }

    /// The canonical key for typed or pasted text (any case, spaces, dashes, or 0, 1 and 8 for O, I and B), or nil.
    static func parse(_ text: String) -> String? {
        let typos: [Character: Character] = ["0": "O", "1": "I", "8": "B"]
        let characters = String(text.uppercased().compactMap { $0.isWhitespace || $0 == "-" ? nil : typos[$0, default: $0] })
        guard characters.count == 24, characters.allSatisfy(alphabet.contains) else { return nil }
        return grouped(characters)
    }

    private static func grouped(_ characters: String) -> String {
        stride(from: 0, to: characters.count, by: 4).map { start in
            let from = characters.index(characters.startIndex, offsetBy: start)
            return String(characters[from..<characters.index(from, offsetBy: 4)])
        }.joined(separator: "-")
    }

    /// The stored key for the profile with this address, or nil when there is none.
    static func stored(for profile: String, service: String = keychainService) -> String? {
        var query = item(profile, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The profile's key, made and stored on first use. Nil if the Keychain refused it: a key it can't keep would lock
    /// the user out of their own backup.
    static func key(for profile: String, service: String = keychainService) -> String? {
        if let key = stored(for: profile, service: service) { return key }
        guard let key = generate() else { return nil }
        return save(key, for: profile, service: service) ? key : nil
    }

    /// Keeps the key a backup was restored with, so later backups of that profile reuse it. Old free-form passphrases
    /// aren't keys and aren't kept.
    @discardableResult
    static func save(_ typed: String, for profile: String, service: String = keychainService) -> Bool {
        guard let key = parse(typed) else { return false }
        remove(for: profile, service: service)
        var add = item(profile, service: service)
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// After a restore with `passphrase`, keeps it as the restored profile's key when it is one.
    static func adopt(_ passphrase: String?, client: any CoreClient, accountId: Int) async {
        guard let passphrase, let address = await profile(client, accountId: accountId) else { return }
        adopt(passphrase, for: address)
    }

    /// A key already on this iPhone wins: a backup from someone else must not choose the key later backups use.
    @discardableResult
    static func adopt(_ passphrase: String, for profile: String, service: String = keychainService) -> Bool {
        guard stored(for: profile, service: service) == nil else { return false }
        return save(passphrase, for: profile, service: service)
    }

    /// Whether core refused a backup for its key: none given for an encrypted one, or the wrong one.
    /// SQLCipher reports a wrong key as "file is not a database"; older core versions name the passphrase.
    nonisolated static func isWrongKey(_ error: any Error) -> Bool {
        let message = error.localizedDescription
        return ["not a database", "passphrase", "decrypt"].contains { message.localizedCaseInsensitiveContains($0) }
    }

    /// Whether a profile left on this device has this address. Unknown counts as yes: the key stays.
    static func inUse(_ profile: String, client: any CoreClient) async -> Bool {
        guard let ids = try? await client.getAllAccountIds() else { return true }
        for id in ids {
            if await self.profile(client, accountId: id)?.lowercased() == profile.lowercased() { return true }
        }
        return false
    }

    /// Drops the profile's key and backup date once the profile is deleted, so a later restore of it can adopt its key.
    static func forget(_ profile: String, service: String = keychainService, in defaults: UserDefaults = .standard) {
        remove(for: profile, service: service)
        defaults.removeObject(forKey: "lastBackup." + profile.lowercased())
    }

    static func remove(for profile: String, service: String = keychainService) {
        SecItemDelete(item(profile, service: service) as CFDictionary)
    }

    private static func item(_ profile: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: profile.lowercased(), kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// The Keychain and defaults key for a profile: its address, which, unlike the account id, survives a restore.
    // shortcut: an address change moves the key out of reach, switch to the self fingerprint when core exposes it.
    static func profile(_ client: any CoreClient, accountId: Int) async -> String? {
        guard let address = (try? await client.getContact(accountId: accountId, contactId: 1))?.address, !address.isEmpty
        else { return nil }
        return address
    }

    /// When this profile last exported a backup, per address.
    static func lastBackup(for profile: String, in defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: "lastBackup." + profile.lowercased()) as? Date
    }

    static func setLastBackup(_ date: Date, for profile: String, in defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: "lastBackup." + profile.lowercased())
    }
}
