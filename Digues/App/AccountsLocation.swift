import Foundation

enum AccountsLocation {
    static func resolve() throws -> URL {
        let files = FileManager.default
        let group = files.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        let base = try group ?? files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                           appropriateFor: nil, create: true)
        return base.appending(path: "accounts", directoryHint: .isDirectory)
    }
}
