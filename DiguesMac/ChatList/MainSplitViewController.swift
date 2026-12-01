import AppKit
import Chatmail

/// Sidebar with the chat list and the chat pane.
@MainActor
final class MainSplitViewController: NSSplitViewController {
    private let list: ChatListViewController

    init(session: CoreSession, accountId: Int) {
        list = ChatListViewController(session: session, accountId: accountId)
        super.init(nibName: nil, bundle: nil)
        splitView.dividerStyle = .thin
        let sidebar = NSSplitViewItem(viewController: list)
        sidebar.minimumThickness = 260
        sidebar.maximumThickness = 420
        sidebar.canCollapse = false
        // Window resizes go to the chat pane; the sidebar keeps its width.
        sidebar.holdingPriority = NSLayoutConstraint.Priority(rawValue: 260)
        let detail = NSSplitViewItem(viewController: EmptyChatViewController())
        detail.minimumThickness = 400
        addSplitViewItem(sidebar)
        addSplitViewItem(detail)
        splitView.autosaveName = "DiguesSidebar"
    }

    required init?(coder: NSCoder) { nil }

    func whenLoaded(_ handler: @escaping @MainActor () -> Void) { list.whenLoaded(handler) }
}

/// The chat pane before a chat is open.
@MainActor
final class EmptyChatViewController: NSViewController {
    override func loadView() {
        let label = NSTextField(labelWithString: String(localized: "Select a chat to start messaging"))
        label.font = MacTypography.body
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        self.view = view
    }
}
