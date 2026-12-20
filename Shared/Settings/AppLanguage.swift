import Foundation

/// The in-app language override. iOS reads it at launch, so a change applies the next time the app opens;
/// that way system controls, dates and the app's own texts always agree.
nonisolated enum AppLanguage {
    /// The languages Digues ships, each with its own name, in picker order.
    static let all: [(code: String, name: String)] = [
        ("ca", "Català"), ("oc", "Aranés"), ("eu", "Euskara"), ("gl", "Galego"), ("es", "Castellano"), ("en", "English"),
        ("fr", "Français"), ("it", "Italiano"), ("ro", "Română"), ("pt", "Português"), ("de", "Deutsch"),
        ("nl", "Nederlands"), ("pl", "Polski"), ("tr", "Türkçe"), ("id", "Bahasa Indonesia"), ("vi", "Tiếng Việt"),
        ("hi", "हिन्दी"), ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("ja", "日本語"), ("uk", "Українська"),
        ("ru", "Русский"), ("ko", "한국어"), ("ar", "العربية"), ("fa", "فارسی"),
    ]

    /// The same key the Language row of the system's Settings writes.
    private static let key = "AppleLanguages"

    /// nil follows the system. Read from the app's own domain: `UserDefaults` also answers this key from the global one.
    static func selected(in defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "") -> String? {
        guard let first = (defaults.persistentDomain(forName: domain)?[key] as? [String])?.first else { return nil }
        // The system may add a region, as in "pt-BR".
        return all.first { first == $0.code || first.hasPrefix($0.code + "-") }?.code
    }

    static func select(_ code: String?, in defaults: UserDefaults = .standard) {
        if let code {
            defaults.set([code], forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
