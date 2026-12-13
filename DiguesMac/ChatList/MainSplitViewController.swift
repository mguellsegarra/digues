import AppKit
import Chatmail

/// Sidebar with the chat list and the chat pane.
@MainActor
final class MainSplitViewController: NSSplitViewController {
    let list: ChatListViewController
    let sidebar: SidebarViewController
    var minimumPaneWidth: CGFloat {
        MacMetrics.sidebarWidth + splitView.dividerThickness + (splitViewItems.last?.minimumThickness ?? 350)
    }

    private static let compactWidth: CGFloat = 88
    private var restoredWidth = false
    private var expandedWidth: CGFloat {
        get { max(MacMetrics.sidebarWidth, UserDefaults.standard.double(forKey: "MacExpandedSidebarWidth")) }
        set { UserDefaults.standard.set(newValue, forKey: "MacExpandedSidebarWidth") }
    }

    private let session: CoreSession
    private let accountId: Int
    private let model: AppModel
    private let detailHost = DetailHostController()
    private lazy var settingsPane = SettingsDetailViewController(model: model) { [weak self] in self?.onBadgeChange?() }
    var onBadgeChange: (() -> Void)?
    var onNavigate: (() -> Void)?
    private var routeLoop: ObservationLoop?
    private var eventToken: UUID?
    private var switching: Task<Void, Never>?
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
        splitView = CardSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        let column = NSSplitViewItem(viewController: sidebar)
        column.minimumThickness = Self.compactWidth
        column.canCollapse = false
        // Window resizes go to the chat pane; the sidebar keeps its width.
        column.holdingPriority = NSLayoutConstraint.Priority(rawValue: 260)
        let detail = NSSplitViewItem(viewController: detailHost)
        detail.minimumThickness = 350
        addSplitViewItem(column)
        addSplitViewItem(detail)
        sidebar.onExpand = { [weak self] in self?.setCompact(false) }
        list.onExpand = sidebar.onExpand
        list.selfName = { [model, accountId] in model.profiles.name(of: accountId) }
        list.onOpenChat = { [weak self] item in self?.open(item) }
        list.onDropFiles = { [weak self] item, sources in
            guard let self else { return }
            open(item)
            if let destination = loadingChat, destination.store.chatId == item.id, let opening {
                Task { [weak self, weak destination] in
                    await opening.value
                    guard let self, let destination, detailHost.currentChat === destination, requestedId == item.id else {
                        return
                    }
                    destination.composer.stage(sources)
                }
            } else if let chat = detailHost.currentChat, chat.store.chatId == item.id {
                chat.composer.stage(sources)
            }
        }
        list.onRequestOpenChat = { [weak self] in self?.open(chatId: $0, messageId: $1) }
        sidebar.onTabChange = { [weak self] tab in self?.tabChanged(tab) }
        sidebar.settings.onSelect = { [weak self] in self?.settingsPane.select($0, option: $1) }
        sidebar.onOpenChat = { [weak self] in self?.open(chatId: $0) }
        ConnectionStatus.shared.refresh(client: session.client, accountId: accountId)
        eventToken = session.macEvents.register { [weak self] event in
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

    override func viewDidLayout() {
        super.viewDidLayout()
        guard !restoredWidth, splitView.bounds.width >= Self.compactWidth + 350 else { return }
        restoredWidth = true
        setCompact(UserDefaults.standard.bool(forKey: "MacCompactSidebar"))
    }

    func toggleSidebarWidth() { setCompact(!sidebar.isCompact) }

    private func setCompact(_ compact: Bool) {
        splitView.setPosition(compact ? Self.compactWidth : expandedWidth, ofDividerAt: 0)
        recordWidth()
    }

    override func splitView(_ splitView: NSSplitView, constrainSplitPosition proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat
    {
        proposed < (Self.compactWidth + MacMetrics.sidebarWidth) / 2 ? Self.compactWidth : max(MacMetrics.sidebarWidth, proposed)
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        if restoredWidth { recordWidth() }
    }

    private func recordWidth() {
        guard let width = splitView.subviews.first?.frame.width, width > 0 else { return }
        let compact = width < (Self.compactWidth + MacMetrics.sidebarWidth) / 2
        if sidebar.isCompact != compact {
            sidebar.isCompact = compact
            UserDefaults.standard.set(compact, forKey: "MacCompactSidebar")
        }
        if !compact, width >= MacMetrics.sidebarWidth, expandedWidth != width { expandedWidth = width }
    }

    func quickSwitch() {
        guard view.window?.attachedSheet == nil else { return }
        switching?.cancel()
        switching = Task { [weak self, list] in
            let switcher = await list.makeQuickSwitcher { [weak self] id in
                guard let self, case .ready(accountId) = model.phase, view.window != nil else { return }
                sidebar.show(.chats)
                open(chatId: id)
            }
            guard !Task.isCancelled, let self, case .ready(accountId) = model.phase, let window = view.window,
                window.attachedSheet == nil
            else { return }
            switcher.present(in: window)
        }
    }

    private func tabChanged(_ tab: SidebarTabBar.Tab) {
        onNavigate?()
        if tab == .settings {
            if settingsPane.section == nil { settingsPane.select(sidebar.settings.selection) }
            detailHost.show(settingsPane)
        } else {
            detailHost.showChatPane()
        }
    }

    func showSettings(section: SettingsSection?) {
        if let section { sidebar.settings.select(section) }
        sidebar.show(.settings)
    }

    func open(_ item: ChatListItem) { open(chatId: item.id, item: item, messageId: nil) }

    func open(chatId: Int, messageId: Int? = nil) {
        if sidebar.selectedTab == .settings { sidebar.show(.chats) }
        list.selectChat(id: chatId, notify: false)
        open(chatId: chatId, item: nil, messageId: messageId)
    }

    var currentChatId: Int? { detailHost.currentChat?.store.chatId }
    func findInChat() { detailHost.currentChat?.findInChat() }

    func startCall(in chat: ChatInfo, video: Bool) {
        guard model.phase == .ready(accountId: accountId) else { return }
        if model.calls.call != nil { model.calls.showCurrentCall(); return }
        model.calls.start(accountId: accountId, chat: chat, video: video)
    }

    private func installInfo(in chat: ChatViewController) {
        let chatId = chat.store.chatId
        chat.onShowInfo = onShowInfo.map { callback in { callback(chatId) } }
        chat.onOpenProfile = onShowInfo
    }

    private func open(chatId: Int, item: ChatListItem?, messageId: Int?) {
        onNavigate?()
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
        next.onCall = { [weak self, weak next] video in
            guard let store = next?.store, CallManager.canCall(store.chat, peer: store.peer), let chat = store.chat else {
                return
            }
            self?.startCall(in: chat, video: video)
        }
        installInfo(in: next)
        next.selfName = { [model, accountId] in model.profiles.name(of: accountId) }
        next.profiles = { [model] in model.profiles.profiles }
        next.onDeleted = { [weak self] in self?.chatWasDeleted($0) }
        next.onOpenChat = { [weak self] in self?.open(chatId: $0) }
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
            detailHost.setChat(next)
        }
    }

    func coverChat(_ covered: Bool) {
        detailHost.currentChat?.setProfileVisible(covered)
    }

    func chatWasDeleted(_ id: Int) {
        guard requestedId == id else { return }
        requestedId = nil
        requestedMessage = nil
        list.clearSelection(ifChat: id)
        detailHost.setChat(nil)
    }

    /// A 10 pt strip around the divider grabs the drag, with the resize cursor.
    override func splitView(
        _ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        drawnRect.insetBy(dx: -5, dy: 0)
    }

    func focusComposer() -> Bool {
        guard let chat = detailHost.currentChat, !chat.composer.isHiddenOrHasHiddenAncestor else { return false }
        chat.composer.focus()
        return true
    }

    isolated deinit {
        if let eventToken { session.macEvents.unregister(eventToken) }
        opening?.cancel()
        switching?.cancel()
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
    private var chatPane: NSViewController = EmptyChatViewController()
    var currentChat: ChatViewController? { current as? ChatViewController }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 700))
        showChatPane()
    }

    func setChat(_ chat: ChatViewController?) {
        chatPane = chat ?? EmptyChatViewController()
        if current is SettingsDetailViewController {
            // A preload can finish after the user has left Chats. Bind it again when Chats is visible.
            chat?.abandonPreload()
        } else {
            showChatPane()
        }
    }

    func showChatPane() { show(chatPane) }

    func show(_ next: NSViewController) {
        _ = view
        guard current !== next else { return }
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
