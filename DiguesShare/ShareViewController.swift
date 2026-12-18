import Intents
import SwiftUI
import UIKit

/// The share extension's entry point (NSExtensionPrincipalClass).
final class ShareViewController: UIViewController {
    private let model = ShareModel()
    private var cover: UIView?

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finish = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
        model.dismissKeyboard = { [weak self] in self?.view.endEditing(true) }
        let host = UIHostingController(
            rootView: ShareView(model: model) { [weak self] in
                self?.model.cancel()
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        // Set when the user picked a chat the share sheet suggested.
        let intent = extensionContext?.intent as? INSendMessageIntent
        model.start(providers: items.flatMap { $0.attachments ?? [] }, conversation: intent?.conversationIdentifier)

        NotificationCenter.default.addObserver(
            self, selector: #selector(hostWillResignActive), name: .NSExtensionHostWillResignActive, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(hostDidBecomeActive), name: .NSExtensionHostDidBecomeActive, object: nil)
    }

    /// The app switcher would show the chat names: the app's "hide in app switcher" choice covers them here too.
    @objc private func hostWillResignActive() {
        // The app mirrors its PrivacyCover.key setting into the shared defaults.
        guard cover == nil, UserDefaults(suiteName: "group.dev.ondori.Digues")?.bool(forKey: "hidesInAppSwitcher") == true
        else { return }
        let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        cover.frame = view.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(cover)
        self.cover = cover
    }

    @objc private func hostDidBecomeActive() {
        cover?.removeFromSuperview()
        cover = nil
    }
}
