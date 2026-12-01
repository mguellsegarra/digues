import AppKit
import Chatmail

/// The one main window. Its content follows the app phase: starting, onboarding, the chats, or a failure.
@MainActor
final class MainWindowController: NSWindowController {
    private enum Shown: Equatable {
        case starting, onboarding, failed(String)
        case ready(accountId: Int)
    }

    private let model: AppModel
    private let root = RootViewController()
    private var loop: ObservationLoop?
    private var shown: Shown?
    /// The chats of a ready profile, waiting for their first load before they replace the current content.
    private var pendingReady: MainSplitViewController?
    /// Called each time new content is on screen (used by the debug snapshot).
    var onContentReady: (() -> Void)?

    init(model: AppModel) {
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Digues"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // A unified toolbar makes the title bar as tall as the pane headers and centres the window buttons in it.
        window.toolbar = NSToolbar(identifier: "DiguesMain")
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 680, height: 480)
        window.isReleasedWhenClosed = false
        window.contentViewController = root
        window.center()
        window.setFrameAutosaveName("DiguesMain")
        super.init(window: window)
        loop = ObservationLoop { [weak self] in self?.update() }
    }

    required init?(coder: NSCoder) { nil }

    private func update() {
        let next: Shown =
            switch model.phase {
            case .starting: .starting
            case .onboarding: .onboarding
            case .failed(let message): .failed(message)
            case .ready(let accountId): .ready(accountId: accountId)
            }
        guard next != shown else { return }
        shown = next
        pendingReady = nil
        switch next {
        case .starting: show(NSViewController.blank())
        case .onboarding: show(OnboardingViewController(model: model))
        case .failed(let message): show(MessageViewController(message: message))
        case .ready(let accountId):
            guard let session = model.session else { return }
            let split = MainSplitViewController(session: session, accountId: accountId)
            pendingReady = split
            // The chats replace the current content only once the list is loaded, so the sidebar never shows empty.
            split.whenLoaded { [weak self, weak split] in
                guard let self, let split, self.pendingReady === split else { return }
                self.pendingReady = nil
                self.show(split)
            }
        }
    }

    private func show(_ controller: NSViewController) {
        root.show(controller)
        onContentReady?()
    }
}

/// Holds the current content pinned to the window, so swapping it never resizes the window.
@MainActor
private final class RootViewController: NSViewController {
    private var current: NSViewController?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
    }

    func show(_ controller: NSViewController) {
        current?.view.removeFromSuperview()
        current?.removeFromParent()
        addChild(controller)
        let content = controller.view
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: view.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        current = controller
    }
}

extension NSViewController {
    /// An empty pane, shown while core opens.
    static func blank() -> NSViewController {
        let controller = NSViewController()
        controller.view = NSView()
        return controller
    }
}

/// A centred message, for a profile that failed to open.
@MainActor
final class MessageViewController: NSViewController {
    private let message: String

    init(message: String) {
        self.message = message
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = MacTypography.body
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
        ])
        self.view = view
    }
}
