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
}
