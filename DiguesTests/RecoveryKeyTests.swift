import Chatmail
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

    @Test(arguments: [
        ("cannot import unpacked database: failed to attach backup database: file is not a database: Error code 26", true),
        ("backup passphrase is not correct", true),
        ("Couldn't read the selected backup file.", false),
    ])
    func coresWrongKeyErrorsAskForTheKeyAgain(message: String, wrongKey: Bool) {
        #expect(RecoveryKey.isWrongKey(CoreError.rpc(code: -1, message: message)) == wrongKey)
    }

    @Test(arguments: [([1, 2], true), ([1], false)])
    func aKeyStaysWhileAnotherProfileHasTheAddress(accounts: [Int], inUse: Bool) async {
        #expect(await RecoveryKey.inUse("Anna@example.org", client: Accounts(ids: accounts)) == inUse)
    }
}

/// Account 2 is anna@example.org; every other account is someone else.
private struct Accounts: CoreClient {
    let ids: [Int]

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type)
        async throws -> R
    {
        let json =
            method == "get_all_account_ids"
            ? "[" + ids.map(String.init).joined(separator: ",") + "]"
            : """
            {"id":1,"displayName":"","address":"\((params[0] as? Int) == 2 ? "anna" : "bob")@example.org","color":"#000000"}
            """
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}
