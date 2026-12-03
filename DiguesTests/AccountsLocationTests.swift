import Chatmail
import Foundation
import Testing

@testable import Digues

/// A class for `deinit`: each test gets its own instance and removes its directories.
final class AccountsLocationTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "AccountsLocationTests-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: root) }

    private func makeDirs() throws -> (support: URL, group: URL) {
        let support = root.appending(path: "support"), group = root.appending(path: "group")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        return (support, group)
    }

    @Test func movesExistingAccountsIntoTheGroup() throws {
        let (support, group) = try makeDirs()
        let old = support.appending(path: "accounts")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try "dir = \"a\"".write(to: old.appending(path: "accounts.toml"), atomically: true, encoding: .utf8)

        let dir = try AccountsLocation.resolve(support: support, group: group)

        #expect(dir.standardizedFileURL.path == group.appending(path: "accounts").standardizedFileURL.path)
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "accounts.toml").path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func keepsTheGroupCopyWhenBothExist() throws {
        let (support, group) = try makeDirs()
        try FileManager.default.createDirectory(at: support.appending(path: "accounts"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: group.appending(path: "accounts"), withIntermediateDirectories: true)

        _ = try AccountsLocation.resolve(support: support, group: group)

        #expect(FileManager.default.fileExists(atPath: support.appending(path: "accounts").path))
    }

    @Test func fallsBackWithoutAGroup() throws {
        let (support, _) = try makeDirs()
        let dir = try AccountsLocation.resolve(support: support, group: nil)
        #expect(dir.standardizedFileURL.path == support.appending(path: "accounts").standardizedFileURL.path)
    }

    @Test func unfinishedGroupSetupDoesNotHideThePreviousProfileOrItsHistory() async throws {
        let (support, group) = try makeDirs()
        let previous = try CoreSession(directory: support.appending(path: "accounts")).client
        let id = try await previous.addAccount()
        _ = try await previous.request("add_pseudo_transport", [id, "previous@example.invalid"], as: CoreNull.self)
        let message = try #require(
            try await previous.addDeviceMessage(accountId: id, label: "before-update", text: "Before the update"))
        let shared = try CoreSession(directory: group.appending(path: "accounts")).client
        let unfinished = try await shared.addAccount()

        for _ in 0..<2 {
            let opened = try await AccountsLocation.open(support: support, group: group)
            #expect(opened.accountId == id)
            let restored = try await opened.session.client.getMessage(accountId: id, messageId: message)
            #expect(restored.text == "Before the update")
        }
        #expect(try await shared.getAllAccountIds() == [unfinished])
        #expect(try await !shared.isConfigured(accountId: unfinished))
    }

    @Test func aConfiguredSharedProfileKeepsPriorityWhenTheOldStoreAlsoExists() async throws {
        let (support, group) = try makeDirs()
        for (folder, name) in [(support, "Previous"), (group, "Current")] {
            let client = try CoreSession(directory: folder.appending(path: "accounts")).client
            let id = try await client.addAccount()
            _ = try await client.request("add_pseudo_transport", [id, "fixture@example.invalid"], as: CoreNull.self)
            try await client.setConfig(accountId: id, key: "displayname", value: name)
        }
        let opened = try await AccountsLocation.open(support: support, group: group)
        let id = try #require(opened.accountId)
        #expect(try await opened.session.client.getConfig(accountId: id, key: "displayname") == "Current")

        let previous = try CoreSession(directory: support.appending(path: "accounts")).client
        let previousID = try #require(try await previous.getSelectedAccountId())
        #expect(try await previous.getConfig(accountId: previousID, key: "displayname") == "Previous")
    }

    @Test func anUnlistedDatabaseIsPreservedAndDoesNotOfferFreshSetup() async throws {
        let (support, group) = try makeDirs()
        let shared = group.appending(path: "accounts")
        _ = try CoreSession(directory: shared)
        let unlisted = shared.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: unlisted, withIntermediateDirectories: true)
        let db = unlisted.appending(path: "dc.db")
        let original = Data("Existing account data".utf8)
        try original.write(to: db)

        await #expect(throws: AccountsLocation.IncompleteInventory.self) {
            _ = try await AccountsLocation.open(support: support, group: group)
        }
        #expect(try Data(contentsOf: db) == original)
    }

    @Test func aWorkingProfileOpensNextToAnUnlistedDatabase() async throws {
        let (support, group) = try makeDirs()
        let shared = group.appending(path: "accounts")
        let client = try CoreSession(directory: shared).client
        let id = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [id, "listed@example.invalid"], as: CoreNull.self)
        let unlisted = shared.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: unlisted, withIntermediateDirectories: true)
        try Data("Existing account data".utf8).write(to: unlisted.appending(path: "dc.db"))

        let opened = try await AccountsLocation.open(support: support, group: group)

        #expect(opened.accountId == id)
        #expect(FileManager.default.fileExists(atPath: unlisted.appending(path: "dc.db").path))
    }

    @Test func aKnownInstallationWaitsForItsProfileWhileAFreshInstallCanOnboard() async throws {
        let (support, _) = try makeDirs()
        await #expect(throws: AccountsLocation.ProfileUnavailable.self) {
            _ = try await AccountsLocation.open(support: support, group: nil, previouslyConfigured: true)
        }
        #expect(!FileManager.default.fileExists(atPath: support.appending(path: "accounts").path))
        let fresh = try await AccountsLocation.open(support: support, group: nil)
        #expect(fresh.accountId == nil)
        #expect(try await fresh.session.client.getAllAccountIds().isEmpty)
        // The private keys never go into an iCloud or computer backup.
        let accounts = support.appending(path: "accounts")
        #expect(try accounts.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
}
