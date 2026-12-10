import AppKit
import Chatmail

/// Sidebar with the chat list and the chat pane.
@MainActor
final class MainSplitViewController: NSSplitViewController {
    let list: ChatListViewController
    let sidebar: SidebarViewController
    var minimumPaneWidth: CGFloat {
        splitViewItems.reduce(splitView.dividerThickness) { $0 + $1.minimumThickness }
    }

    private let session: CoreSession
    private let accountId: Int
    private let model: AppModel
    private let detailHost = DetailHostController()
    private var routeLoop: ObservationLoop?
    private var eventToken: UUID?
    private var opening: Task<Void, Never>?
    private weak var loadingChat: ChatViewController?
    private var requestedId: Int?
    private var requestedMessage: Int?
    var onShowInfo: ((Int) -> Void)? {
        didSet { if let chat = detailHost.currentChat { installInfo(in: chat) } }
    }

    init(session: CoreSession, accountId: Int, model: AppModel) {
        self.session = session
        self.accountId = accountId
        self.model = model
        list = ChatListViewController(session: session, accountId: accountId)
        sidebar = SidebarViewController(chats: list, session: session, accountId: accountId)
        super.init(nibName: nil, bundle: nil)
        MacChatAppearance.shared.start()
        splitView = CardSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        let column = NSSplitViewItem(viewController: sidebar)
        column.minimumThickness = MacMetrics.sidebarWidth
        column.canCollapse = false
        // Window resizes go to the chat pane; the sidebar keeps its width.
        column.holdingPriority = NSLayoutConstraint.Priority(rawValue: 260)
        let detail = NSSplitViewItem(viewController: detailHost)
        detail.minimumThickness = 350
        addSplitViewItem(column)
        addSplitViewItem(detail)
        splitView.autosaveName = "DiguesSidebar"
        list.selfName = { [model, accountId] in model.profiles.name(of: accountId) }
        list.onOpenChat = { [weak self] item in self?.open(item) }
        list.onRequestOpenChat = { [weak self] in self?.open(chatId: $0, messageId: $1) }
        sidebar.onOpenChat = { [weak self] in self?.open(chatId: $0) }
        // The sidebar drags between 300 and the window width minus the chat's minimum; the autosave keeps the width.
        ConnectionStatus.shared.refresh(client: session.client, accountId: accountId)
        eventToken = session.events.register { [weak self] event in
            guard let self, event.contextId == self.accountId || event.kind == .overflow else { return }
            if event.kind == .connectivityChanged || event.kind == .overflow {
                ConnectionStatus.shared.refresh(client: self.session.client, accountId: self.accountId)
            }
        }
        routeLoop = ObservationLoop { [weak self] in
            guard let self, let route = self.model.chatToOpen, route.accountId == self.accountId,
                case .ready(self.accountId) = self.model.phase
            else { return }
            self.model.chatToOpen = nil
            self.open(chatId: route.chatId, messageId: route.messageId)
        }
    }

    func open(_ item: ChatListItem) { open(chatId: item.id, item: item, messageId: nil) }

    func open(chatId: Int, messageId: Int? = nil) {
        list.selectChat(id: chatId, notify: false)
        open(chatId: chatId, item: nil, messageId: messageId)
    }

    var currentChatId: Int? { detailHost.currentChat?.store.chatId }
    func findInChat() { detailHost.currentChat?.findInChat() }

    private func installInfo(in chat: ChatViewController) {
        let chatId = chat.store.chatId
        chat.onShowInfo = onShowInfo.map { callback in { callback(chatId) } }
    }

    private func open(chatId: Int, item: ChatListItem?, messageId: Int?) {
        if requestedId == chatId, let current = detailHost.currentChat, current.store.chatId == chatId {
            if let messageId { current.jump(to: messageId) }
            return
        }
        guard requestedId != chatId || requestedMessage != messageId else { return }
        opening?.cancel()
        loadingChat?.stopObserving()
        loadingChat = nil
        requestedId = chatId
        requestedMessage = messageId
        if let current = detailHost.currentChat, current.store.chatId == chatId {
            if let messageId { current.jump(to: messageId) }
            return
        }
        let next = ChatViewController(session: session, accountId: accountId, chatId: chatId, item: item, messageId: messageId)
        installInfo(in: next)
        next.selfName = { [model, accountId] in model.profiles.name(of: accountId) }
        next.onDeleted = { [weak self] id in
            guard let self, requestedId == id else { return }
            requestedId = nil
            requestedMessage = nil
            list.clearSelection(ifChat: id)
            detailHost.show(EmptyChatViewController())
        }
        loadingChat = next
        opening = Task { [weak self, detailHost] in
            await next.preload(in: detailHost.view.bounds.size)
            guard !Task.isCancelled, let self, self.requestedId == chatId,
                case .ready(self.accountId) = self.model.phase
            else {
                next.abandonPreload()
                return
            }
            self.loadingChat = nil
            detailHost.show(next)
        }
    }

    /// A 10 pt strip around the divider grabs the drag, with the resize cursor.
    override func splitView(
        _ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        drawnRect.insetBy(dx: -5, dy: 0)
    }

    func focusComposer() -> Bool {
        guard let chat = detailHost.currentChat else { return false }
        chat.composer.focus()
        return true
    }

    isolated deinit {
        if let eventToken { session.events.unregister(eventToken) }
        opening?.cancel()
        routeLoop?.cancel()
    }

    required init?(coder: NSCoder) { nil }

    func whenLoaded(_ handler: @escaping @MainActor () -> Void) { list.whenLoaded(handler) }
}

/// The sidebar card's edge separates the panes, so the divider takes no paint.
private final class CardSplitView: NSSplitView {
    override var dividerColor: NSColor { .clear }
}

@MainActor
private final class DetailHostController: NSViewController {
    private var current: NSViewController?
    var currentChat: ChatViewController? { current as? ChatViewController }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 700))
        show(EmptyChatViewController())
    }

    func show(_ next: NSViewController) {
        addChild(next)
        next.view.frame = view.bounds
        next.view.autoresizingMask = [.width, .height]
        next.view.layoutSubtreeIfNeeded()
        view.addSubview(next.view)
        current?.view.removeFromSuperview()
        current?.removeFromParent()
        current = next
    }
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
