import UIKit

/// Opening URLs and copying text, the same calls on both apps.
@MainActor
enum SystemActions {
    static func open(_ url: URL) { UIApplication.shared.open(url) }
    static func copy(_ text: String) { UIPasteboard.general.string = text }
}
