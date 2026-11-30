import Foundation

enum AccountsLocation {
    static func resolve() throws -> URL {
        let files = FileManager.default
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let group = files.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        return try resolve(support: support, group: group)
    }

    /// The App Group lets a future notification extension open the same accounts.
    /// Builds without the group kept them in Application Support, so they move over once.
    static func resolve(support: URL, group: URL?) throws -> URL {
        let old = support.appending(path: "accounts", directoryHint: .isDirectory)
        guard let group else { return old }
        let new = group.appending(path: "accounts", directoryHint: .isDirectory)
        let files = FileManager.default
        if files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) {
            // Core stores account folders relative to this directory, so a plain move keeps them valid.
            try files.moveItem(at: old, to: new)
        }
        return new
    }
}
