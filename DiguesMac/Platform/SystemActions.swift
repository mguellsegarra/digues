import AppKit

/// Opening URLs and copying text, the same calls on both apps.
@MainActor
enum SystemActions {
    static func open(_ url: URL) { NSWorkspace.shared.open(url) }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
