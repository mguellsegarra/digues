import Foundation
import Security
import Testing

@testable import Digues

struct PrivacyKeychainTests {
    @Test func aKeyInTheFileBasedKeychainMovesToTheDataProtectionOneOnce() throws {
        let suite = "PrivacyKeychainTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let legacy = PrivacyPreferences.legacyItem(PrivacyPreferences.klipyKeyKey, service: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            PrivacyPreferences.setKlipyKey("", in: defaults, service: suite)
            SecItemDelete(legacy as CFDictionary)
        }
        var old = legacy
        old[kSecValueData as String] = Data("old-klipy".utf8)
        try #require(SecItemAdd(old as CFDictionary, nil) == errSecSuccess)

        #expect(PrivacyPreferences.klipyKey(in: defaults, service: suite) == "old-klipy")
        var query = legacy
        query[kSecReturnData as String] = true
        #expect(SecItemCopyMatching(query as CFDictionary, nil) == errSecItemNotFound)
        // Read again from the data protection keychain alone.
        #expect(PrivacyPreferences.klipyKey(in: defaults, service: suite) == "old-klipy")

        PrivacyPreferences.setKlipyKey("", in: defaults, service: suite)
        #expect(PrivacyPreferences.klipyKey(in: defaults, service: suite).isEmpty)
    }
}
