import Foundation
import Testing

@testable import Digues

struct RecoveryKeyTests {
    @Test func generatedKeysAreSixGroupsOfFourAndParseBack() throws {
        let key = try #require(RecoveryKey.generate())
        #expect(key.split(separator: "-").map(\.count) == [4, 4, 4, 4, 4, 4])
        #expect(RecoveryKey.parse(key) == key)
        #expect(RecoveryKey.generate() != key)
    }

    @Test(arguments: [
        "k7qd-2m4x-abcd-efgh-ijkl-mnop", "K7QD 2M4X ABCD EFGH IJKL MNOP", "k7qd2m4xabcdefghijklmnop",
        " K7QD-2M4X-ABCD-EFGH-IJKL-MNOP\n",
    ])
    func parsingAcceptsAnyCaseSpacesOrNoDashes(_ typed: String) {
        #expect(RecoveryKey.parse(typed) == "K7QD-2M4X-ABCD-EFGH-IJKL-MNOP")
    }

    @Test(arguments: ["K7QD-2M4X-A8CD-EFGH-1JKL-MN0P", "k7qd 2m4x a8cd efgh 1jkl mn0p"])
    func parsingReadsZeroOneAndEightAsOIAndB(_ typed: String) {
        #expect(RecoveryKey.parse(typed) == "K7QD-2M4X-ABCD-EFGH-IJKL-MNOP")
    }

    @Test(arguments: ["my old passphrase", "K7QD-2M4X-ABCD-EFGH-IJKL-MNO", "K7QD-2M4X-ABCD-EFGH-IJKL-MNO9", ""])
    func oldPassphrasesAndTyposAreNotKeys(_ typed: String) {
        #expect(RecoveryKey.parse(typed) == nil)
    }

    @Test func aRestoredKeyIsKeptForItsProfileAndAPassphraseIsNot() {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        defer {
            RecoveryKey.remove(for: "anna@example.org", service: service)
            RecoveryKey.remove(for: "bob@example.org", service: service)
        }
        #expect(RecoveryKey.adopt("k7qd 2m4x a8cd efgh ijkl mnop", for: "Anna@example.org", service: service))
        #expect(RecoveryKey.key(for: "anna@example.org", service: service) == "K7QD-2M4X-ABCD-EFGH-IJKL-MNOP")
        #expect(!RecoveryKey.adopt("my old passphrase", for: "bob@example.org", service: service))
        #expect(RecoveryKey.stored(for: "bob@example.org", service: service) == nil)
    }

    @Test func aRestoreNeverReplacesTheKeyThisIPhoneAlreadyHas() throws {
        let service = "dev.ondori.Digues.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: service))
        defer {
            RecoveryKey.remove(for: "anna@example.org", service: service)
            defaults.removePersistentDomain(forName: service)
        }
        let own = try #require(RecoveryKey.key(for: "anna@example.org", service: service))
        #expect(!RecoveryKey.adopt("K7QD-2M4X-ABCD-EFGH-IJKL-MNOP", for: "anna@example.org", service: service))
        #expect(RecoveryKey.stored(for: "anna@example.org", service: service) == own)
        RecoveryKey.setLastBackup(.now, for: "anna@example.org", in: defaults)
        RecoveryKey.forget("anna@example.org", service: service, in: defaults)
        #expect(RecoveryKey.lastBackup(for: "anna@example.org", in: defaults) == nil)
        #expect(RecoveryKey.adopt("K7QD-2M4X-ABCD-EFGH-IJKL-MNOP", for: "anna@example.org", service: service))
    }
}
