import Foundation
import Testing
@testable import Digues

struct AccountsLocationTests {
    private func makeDirs() throws -> (support: URL, group: URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "AccountsLocationTests-\(UUID().uuidString)")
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
}
