import Intents
import SwiftUI
import UIKit

/// The share extension's entry point (NSExtensionPrincipalClass).
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finish = { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) }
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
    }
}
