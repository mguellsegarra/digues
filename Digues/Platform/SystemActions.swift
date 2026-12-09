import SafariServices
import UIKit

/// Opening URLs and copying text, the same calls on both apps.
@MainActor
enum SystemActions {
    /// On (the default): web links without an app open in Digues; off: in the default browser.
    static let inAppBrowserKey = "opensLinksInApp"
    /// On (the default): a web link opens in the installed app that claims it (a universal link).
    static let appLinksKey = "opensLinksInApps"

    static func open(_ url: URL) { UIApplication.shared.open(url) }
    static func copy(_ text: String) { UIPasteboard.general.string = text }

    /// A web link opens in its app when one claims it (a universal link), otherwise in the chosen browser.
    static func openWeb(_ url: URL) {
        let defaults = UserDefaults.standard
        let appLinks = defaults.object(forKey: appLinksKey) as? Bool ?? true
        let inApp = defaults.object(forKey: inAppBrowserKey) as? Bool ?? true
        guard appLinks || !inApp else { return openInBrowser(url) }
        UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
            if !opened { openInBrowser(url) }
        }
    }

    private static func openInBrowser(_ url: URL) {
        let inApp = UserDefaults.standard.object(forKey: inAppBrowserKey) as? Bool ?? true
        if inApp, let presenter = UIApplication.shared.topViewController {
            UIApplication.shared.dismissKeyboard()
            presenter.present(SFSafariViewController(url: url), animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }
}
