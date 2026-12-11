import AppKit

/// Opening URLs and copying text, the same calls on both apps.
@MainActor
enum SystemActions {
    static let inAppBrowserKey = "opensLinksInApp"
    static let appLinksKey = "opensLinksInApps"
    static var opensWebLinksInApp: Bool { UserDefaults.standard.object(forKey: inAppBrowserKey) as? Bool ?? true }
    static var opensAppLinks: Bool { UserDefaults.standard.object(forKey: appLinksKey) as? Bool ?? true }

    static func open(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased()), opensWebLinksInApp else {
            NSWorkspace.shared.open(url)
            return
        }
        guard opensAppLinks else { return MacBrowser.open(url) }
        let config = NSWorkspace.OpenConfiguration()
        config.requiresUniversalLinks = true
        // Without it, a link no app claims shows the system "no application set" alert over the in-app browser.
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.open(url, configuration: config) { _, error in
            if error != nil { Task { @MainActor in MacBrowser.open(url) } }
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Copies `file` to the place the user picked in a save panel; an existing file there is replaced in one step.
    @concurrent static func save(_ file: URL, to destination: URL) async throws {
        let access = destination.startAccessingSecurityScopedResource()
        defer { if access { destination.stopAccessingSecurityScopedResource() } }
        let files = FileManager.default
        let staging = try files.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: staging) }
        let copy = staging.appending(path: file.lastPathComponent)
        try files.copyItem(at: file, to: copy)
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: copy)
        } else {
            try files.moveItem(at: copy, to: destination)
        }
    }
}
