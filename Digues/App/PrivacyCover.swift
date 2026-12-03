import UIKit

/// Covers the window while the app isn't active, so the app switcher shows no chat. Off unless the user turns it on.
@MainActor
enum PrivacyCover {
    static let key = "hidesInAppSwitcher"
    private static var cover: UIView?

    static func update(active: Bool) {
        guard !active, UserDefaults.standard.bool(forKey: key) else {
            cover?.removeFromSuperview()
            cover = nil
            return
        }
        // On the window itself, above sheets and apps presented from UIKit.
        guard cover == nil, let window = UIApplication.shared.activeWindow else { return }
        let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        view.frame = window.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(view)
        cover = view
    }
}
