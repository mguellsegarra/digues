import UIKit

/// Covers the windows while the app isn't active, so the app switcher shows no chat. Off unless the user turns it on.
@MainActor
enum PrivacyCover {
    static let key = "hidesInAppSwitcher"
    private static var covers: [UIView] = []

    static func update(active: Bool) {
        let hides = UserDefaults.standard.bool(forKey: key)
        // The share extension shows chat names too and reads the choice from the shared defaults.
        UserDefaults(suiteName: "group.dev.ondori.Digues")?.set(hides, forKey: key)
        guard !active, hides else {
            for cover in covers { cover.removeFromSuperview() }
            covers = []
            return
        }
        guard covers.isEmpty else { return }
        // Every window: the call window may be key and go away while the app is in the background.
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows {
            // On the window itself, above sheets and apps presented from UIKit.
            let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
            view.frame = window.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(view)
            covers.append(view)
        }
    }
}
