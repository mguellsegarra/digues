import AppKit
import Chatmail
import UniformTypeIdentifiers

/// The one main window. Its content follows the app phase: starting, onboarding, the chats, or a failure.
/// Owns link-prompt sheets, compose/contact sheets, the trailing Peer Info inspector, and responder menu validation.
@MainActor
final class MainWindowController: NSWindowController, NSMenuItemValidation, DiguesMenuActions {
    private let model: AppModel
    private let root = RootViewController()
    private var phaseLoop: ObservationLoop?
    private var promptLoop: ObservationLoop?
    private var routeLoop: ObservationLoop?
    private var shown: AppModel.Phase?
    private var presentedPromptId: UUID?
    private var lastHandledOpenSequence = 0
    private var latestUnread = 0

    /// The chats of a ready profile, waiting for their first load before they replace the current content.
    private var pendingWorkspace: MainWorkspaceViewController?
    private var activeWorkspace: MainWorkspaceViewController?
    private weak var preProfileSettings: SettingsListViewController?

    /// Called each time new content is on screen (used by the debug snapshot).
    var onContentReady: (() -> Void)?

    init(model: AppModel) {
        self.model = model
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Digues"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // A unified toolbar makes the title bar as tall as the pane headers and centres the window buttons in it.
        window.toolbar = NSToolbar(identifier: "DiguesMain")
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentViewController = root
        window.center()
        // Snapshot runs move the window off screen; saving that frame would hide the next normal launch.
        if !Snapshot.isEnabled { window.setFrameAutosaveName("DiguesMain") }
        super.init(window: window)

        window.onShortcut = { [weak self] shortcut in self?.handleWindowShortcut(shortcut) ?? false }
        phaseLoop = ObservationLoop { [weak self] in self?.updatePhase() }
        promptLoop = ObservationLoop { [weak self] in self?.observeLinkPrompt() }
        routeLoop = ObservationLoop { [weak self] in self?.observeOpenRequest() }
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        phaseLoop?.cancel()
        promptLoop?.cancel()
        routeLoop?.cancel()
    }

    // MARK: Peer Info Inspector Hook

    /// Shows or toggles the trailing Peer Info inspector for `chatId` (wired to `MainSplitViewController.onShowInfo`).
    func togglePeerInfo(chatId: Int) {
        activeWorkspace?.togglePeerInfo(chatId: chatId)
    }

    func showPeerInfo(chatId: Int) {
        activeWorkspace?.showPeerInfo(chatId: chatId)
    }

    func hidePeerInfo() {
        activeWorkspace?.hidePeerInfo()
    }

    func updateDockBadge() {
        guard !Snapshot.isEnabled else { return }
        guard case .ready = model.phase, NotificationPreferences.showsBadge(), latestUnread > 0 else {
            NSApp.dockTile.badgeLabel = nil
            return
        }
        NSApp.dockTile.badgeLabel = latestUnread > 999 ? "999+" : "\(latestUnread)"
    }

    // MARK: Phase & Content

    private func updatePhase() {
        let next = model.phase
        guard next != shown else { return }
        shown = next
        pendingWorkspace = nil
        switch next {
        case .starting:
            activeWorkspace = nil
            latestUnread = 0
            updateDockBadge()
            show(NSViewController.blank())
        case .onboarding:
            activeWorkspace = nil
            latestUnread = 0
            updateDockBadge()
            show(OnboardingViewController(model: model))
        case .failed(let message):
            activeWorkspace = nil
            latestUnread = 0
            updateDockBadge()
            show(MessageViewController(message: message) { [weak self] in self?.model.retryStart() })
        case .ready(let accountId):
            guard let session = model.session else { return }
            let sidebar = activeWorkspace?.split.sidebar
            let section = sidebar?.selectedTab == .settings ? sidebar?.settings.selection : preProfileSettings?.selection
            let shouldRestoreSettings = model.chatToOpen == nil
            let split = MainSplitViewController(session: session, accountId: accountId, model: model)
            let workspace = MainWorkspaceViewController(split: split, session: session, accountId: accountId)
            wireWorkspace(workspace)
            if let section, shouldRestoreSettings { split.showSettings(section: section) }
            pendingWorkspace = workspace
            // The chats replace the current content only once the list is loaded, so the sidebar never shows empty.
            split.whenLoaded { [weak self, weak workspace] in
                guard let self, let workspace, self.pendingWorkspace === workspace else { return }
                self.pendingWorkspace = nil
                self.activeWorkspace = workspace
                self.show(workspace)
            }
        }
    }

    private func wireWorkspace(_ workspace: MainWorkspaceViewController) {
        let split = workspace.split
        split.onShowSettings = { [weak workspace] in workspace?.hidePeerInfo() }
        split.onBadgeChange = { [weak self] in self?.updateDockBadge() }
        split.onShowInfo = { [weak self] chatId in self?.togglePeerInfo(chatId: chatId) }
        split.list.onComposeAction = { [weak self] action in self?.performComposeAction(action) }
        split.sidebar.onNewContact = { [weak self] in self?.newContact(nil) }
        split.sidebar.onShowMyQR = { [weak self] in self?.showProfileInviteQR() }
        split.list.onUnreadChanged = { [weak self] unread in
            guard let self else { return }
            self.latestUnread = unread
            self.updateDockBadge()
        }
        split.list.onSelectionChanged = { [weak self, weak workspace] chatId in
            guard let self, let workspace else { return }
            if let chatId {
                self.model.clearDeliveredNotifications(accountId: workspace.accountId, chatId: chatId)
                workspace.chatSelectionChanged(to: chatId)
            } else {
                workspace.hidePeerInfo()
            }
        }
    }

    private func show(_ controller: NSViewController) {
        root.show(controller)
        let width = (controller as? MainWorkspaceViewController)?.split.minimumPaneWidth ?? 680
        window?.contentMinSize = NSSize(width: width, height: 480)
        onContentReady?()
    }

    func showSettings(section: SettingsSection? = nil) {
        if let workspace = pendingWorkspace ?? activeWorkspace {
            workspace.split.showSettings(section: section)
            return
        }
        if let preProfileSettings {
            if let section { preProfileSettings.select(section) }
            return
        }

        // Settings and About are also available while the main window shows onboarding.
        let previous = root.current
        let list = SettingsListViewController()
        let pane = SettingsDetailViewController(model: model) { [weak self] in self?.updateDockBadge() }
        list.onSelect = { [weak pane] in pane?.select($0) }
        list.onDone = { [weak self] in
            guard let self, let previous else { return }
            self.show(previous)
        }
        let split = NSSplitViewController()
        split.splitView.isVertical = true
        let column = NSSplitViewItem(viewController: list)
        column.minimumThickness = MacMetrics.sidebarWidth
        column.preferredThicknessFraction = 0.3
        split.addSplitViewItem(column)
        split.addSplitViewItem(NSSplitViewItem(viewController: pane))
        list.select(section ?? .profile)
        pane.select(list.selection)
        preProfileSettings = list
        show(split)
    }

    // MARK: Deep links & Link Prompts

    private func observeLinkPrompt() {
        guard let prompt = model.linkPrompt else {
            presentedPromptId = nil
            return
        }
        guard presentedPromptId != prompt.id, let window else { return }
        presentedPromptId = prompt.id

        let alert = NSAlert()
        alert.messageText = prompt.title
        alert.informativeText = prompt.message ?? ""
        for action in prompt.actions {
            let button = alert.addButton(withTitle: action.title)
            if action.role == .destructive { button.hasDestructiveAction = true }
        }
        alert.addButton(withTitle: prompt.actions.isEmpty ? String(localized: "OK") : String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if prompt.actions.indices.contains(index) {
                self.model.run(prompt.actions[index])
            } else if self.model.linkPrompt?.id == prompt.id {
                self.model.linkPrompt = nil
            }
        }
    }

    private func observeOpenRequest() {
        let sequence = model.openChatSequence
        guard sequence != lastHandledOpenSequence, let chat = model.lastRequestedChat else { return }
        lastHandledOpenSequence = sequence
        guard let workspace = activeWorkspace, workspace.accountId == chat.accountId else { return }
        workspace.split.open(chatId: chat.chatId, messageId: chat.messageId)
        model.clearDeliveredNotifications(accountId: chat.accountId, chatId: chat.chatId)
    }

    // MARK: Compose & Contact Sheets

    private var readyContext: (session: CoreSession, accountId: Int, workspace: MainWorkspaceViewController)? {
        guard case .ready(let accountId) = model.phase, let session = model.session, let workspace = activeWorkspace else {
            return nil
        }
        return (session, accountId, workspace)
    }

    private func performComposeAction(_ action: SidebarComposeAction) {
        switch action {
        case .newMessage: newMessage(nil)
        case .newGroup: newGroup(nil)
        case .newChannel: newChannel(nil)
        case .newContact: newContact(nil)
        case .contacts: showContacts(nil)
        case .scanQR: scanQRCode(nil)
        case .qrFromImage: addContactFromQRImage(nil)
        }
    }

    private func presentOnRoot(_ controller: NSViewController) {
        if let presented = root.presentedViewControllers?.first {
            root.dismiss(presented)
        }
        root.presentAsSheet(controller)
    }

    @objc func newMessage(_ sender: Any?) {
        guard let ctx = readyContext else { return }
        let sheet = NewMessageSheetController(session: ctx.session, accountId: ctx.accountId)
        sheet.onOpenChat = { [weak self] chatId in self?.activeWorkspace?.split.open(chatId: chatId, messageId: nil) }
        sheet.onNewGroup = { [weak self] in self?.newGroup(nil) }
        sheet.onNewChannel = { [weak self] in self?.newChannel(nil) }
        sheet.onNewContact = { [weak self] in self?.newContact(nil) }
        presentOnRoot(sheet)
    }

    @objc func showContacts(_ sender: Any?) {
        activeWorkspace?.split.sidebar.show(.contacts)
    }

    @objc func newGroup(_ sender: Any?) {
        guard let ctx = readyContext else { return }
        let sheet = NewGroupSheetController(session: ctx.session, accountId: ctx.accountId)
        sheet.onCreated = { [weak self] chatId in self?.activeWorkspace?.split.open(chatId: chatId, messageId: nil) }
        presentOnRoot(sheet)
    }

    @objc func newChannel(_ sender: Any?) {
        guard let ctx = readyContext else { return }
        let sheet = NewChannelSheetController(client: ctx.session.client, accountId: ctx.accountId)
        sheet.onCreated = { [weak self] chatId in self?.activeWorkspace?.split.open(chatId: chatId, messageId: nil) }
        presentOnRoot(sheet)
    }

    @objc func newContact(_ sender: Any?) {
        guard let ctx = readyContext else { return }
        let sheet = NewContactSheetController(client: ctx.session.client, accountId: ctx.accountId)
        sheet.onJoinedChat = { [weak self] chatId in self?.activeWorkspace?.split.open(chatId: chatId, messageId: nil) }
        sheet.onFallbackScanned = { [weak self] qr in self?.model.handleScanned(qr) }
        presentOnRoot(sheet)
    }

    private func showProfileInviteQR() {
        guard let ctx = readyContext else { return }
        presentOnRoot(
            QRCodeSheetController(
                client: ctx.session.client, accountId: ctx.accountId,
                mode: .profileInvite(onScan: { [weak self] in self?.scanQRCode(nil) })))
    }

    @objc func scanQRCode(_ sender: Any?) {
        guard readyContext != nil else { return }
        presentOnRoot(
            QRScannerViewController { [weak self] code in
                self?.model.handleScanned(code)
            })
    }

    @objc func addContactFromQRImage(_ sender: Any?) {
        guard readyContext != nil, let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { [weak self] in
                let code = await Self.readQRImage(at: url)
                guard let self else { return }
                if let code {
                    self.model.handleScanned(code)
                } else {
                    self.model.linkPrompt = LinkPrompt(
                        title: String(localized: "No QR Code Found"),
                        message: String(localized: "No QR code found in that image."))
                }
            }
        }
    }

    @concurrent private static func readQRImage(at url: URL) async -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return QRImage.decode(data)
    }

    // MARK: Menu Actions & Shortcuts

    private func handleWindowShortcut(_ shortcut: MainWindow.Shortcut) -> Bool {
        guard let workspace = activeWorkspace else { return false }
        switch shortcut {
        case .searchAllChats:
            workspace.split.list.focusSearch()
            return true
        case .nextChat:
            workspace.split.list.selectAdjacentChat(delta: 1)
            return true
        case .previousChat:
            workspace.split.list.selectAdjacentChat(delta: -1)
            return true
        case .focusComposer:
            return workspace.split.focusComposer()
        }
    }

    @objc func findInChat(_ sender: Any?) {
        activeWorkspace?.split.findInChat()
    }

    @objc func searchAllChats(_ sender: Any?) {
        activeWorkspace?.split.list.focusSearch()
    }

    @objc func selectNextChat(_ sender: Any?) {
        activeWorkspace?.split.list.selectAdjacentChat(delta: 1)
    }

    @objc func selectPreviousChat(_ sender: Any?) {
        activeWorkspace?.split.list.selectAdjacentChat(delta: -1)
    }

    @objc func jumpToChat(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        activeWorkspace?.split.list.selectChatAtIndex(item.tag)
    }

    @objc func openSavedMessages(_ sender: Any?) {
        guard let ctx = readyContext else { return }
        Task { [weak self] in
            // Core creates the chat with yourself when it is missing; 1 is the self contact.
            guard
                let chatId = try? await ctx.session.client.request(
                    "create_chat_by_contact_id", [ctx.accountId, 1], as: Int.self),
                let self, case .ready(let current) = self.model.phase, current == ctx.accountId
            else { return }
            self.activeWorkspace?.split.open(chatId: chatId)
        }
    }

    @objc func switchProfile(_ sender: Any?) {
        guard let index = (sender as? NSMenuItem)?.tag else { return }
        Task { [weak self] in
            guard let self, let profiles = try? await model.listProfiles(), profiles.indices.contains(index),
                !profiles[index].isActive
            else { return }
            guard await ChatComposition.flushAll() || confirmSwitchWithUnsavedDrafts() else { return }
            do { try await model.switchAccount(to: profiles[index].id) } catch { NSApp.presentError(error) }
        }
    }

    private func confirmSwitchWithUnsavedDrafts() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Switch profile anyway?")
        alert.informativeText = String(localized: "Some drafts could not be saved. Switching profile will discard them.")
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Switch Profile")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc func showShortcuts(_ sender: Any?) {
        guard readyContext != nil else { return }
        presentOnRoot(ShortcutListController(menu: NSApp.mainMenu))
    }

    @objc func toggleChatInfo(_ sender: Any?) {
        guard let chatId = currentTargetChatId else { return }
        togglePeerInfo(chatId: chatId)
    }

    @objc func toggleReadChat(_ sender: Any?) {
        activeWorkspace?.split.list.toggleReadSelectedChat()
    }

    @objc func toggleMuteChat(_ sender: Any?) {
        activeWorkspace?.split.list.toggleMuteSelectedChat()
    }

    @objc func togglePinChat(_ sender: Any?) {
        activeWorkspace?.split.list.togglePinSelectedChat()
    }

    @objc func toggleArchiveChat(_ sender: Any?) {
        activeWorkspace?.split.list.toggleArchiveSelectedChat()
    }

    @objc func deleteChat(_ sender: Any?) {
        activeWorkspace?.split.list.deleteSelectedChat()
    }

    private var currentTargetChatId: Int? {
        guard let split = activeWorkspace?.split, split.sidebar.selectedTab != .settings else { return nil }
        return split.currentChatId ?? split.list.selectedChatId
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let ready = readyContext != nil
        if activeWorkspace?.split.sidebar.selectedTab == .settings,
            [
                #selector(toggleReadChat(_:)), #selector(toggleMuteChat(_:)), #selector(togglePinChat(_:)),
                #selector(toggleArchiveChat(_:)), #selector(deleteChat(_:)),
            ].contains(menuItem.action)
        {
            return false
        }
        switch menuItem.action {
        case #selector(newMessage(_:)),
            #selector(newGroup(_:)),
            #selector(newChannel(_:)),
            #selector(showContacts(_:)),
            #selector(newContact(_:)),
            #selector(scanQRCode(_:)),
            #selector(addContactFromQRImage(_:)),
            #selector(openSavedMessages(_:)),
            #selector(switchProfile(_:)),
            #selector(showShortcuts(_:)),
            #selector(searchAllChats(_:)):
            return ready
        case #selector(findInChat(_:)):
            return activeWorkspace?.split.currentChatId != nil
        case #selector(selectNextChat(_:)), #selector(selectPreviousChat(_:)):
            return ready && !(activeWorkspace?.split.list.visibleChats.isEmpty ?? true)
        case #selector(jumpToChat(_:)):
            let chats = activeWorkspace?.split.list.visibleChats ?? []
            if chats.indices.contains(menuItem.tag) {
                menuItem.title = "\(menuItem.tag + 1). \(chats[menuItem.tag].name)"
                return true
            }
            menuItem.title = String(localized: "Chat \(menuItem.tag + 1)")
            return false
        case #selector(toggleChatInfo(_:)):
            guard let chatId = currentTargetChatId else {
                menuItem.title = String(localized: "Chat Info")
                return false
            }
            let showing = activeWorkspace?.inspectorChatId == chatId
            menuItem.title = showing ? String(localized: "Hide Chat Info") : String(localized: "Show Chat Info")
            return true
        case #selector(toggleReadChat(_:)):
            guard let item = activeWorkspace?.split.list.selectedChatItem else {
                menuItem.title = String(localized: "Mark as Read")
                return false
            }
            menuItem.title =
                item.freshMessageCounter > 0 ? String(localized: "Mark as Read") : String(localized: "Mark as Unread")
            return true
        case #selector(toggleMuteChat(_:)):
            guard let item = activeWorkspace?.split.list.selectedChatItem else {
                menuItem.title = String(localized: "Mute")
                return false
            }
            menuItem.title = item.isMuted ? String(localized: "Unmute") : String(localized: "Mute")
            return true
        case #selector(togglePinChat(_:)):
            guard let list = activeWorkspace?.split.list, !list.isShowingArchived, let item = list.selectedChatItem else {
                menuItem.title = String(localized: "Pin")
                return false
            }
            menuItem.title = item.isPinned ? String(localized: "Unpin") : String(localized: "Pin")
            return true
        case #selector(toggleArchiveChat(_:)):
            guard let list = activeWorkspace?.split.list, list.selectedChatItem != nil else {
                menuItem.title = String(localized: "Archive")
                return false
            }
            menuItem.title = list.isShowingArchived ? String(localized: "Unarchive") : String(localized: "Archive")
            return true
        case #selector(deleteChat(_:)):
            return activeWorkspace?.split.list.selectedChatItem != nil
        default:
            return true
        }
    }
}

// MARK: - Window with Secondary Shortcuts (⇧⌘F, ⌥⌘↓, ⌥⌘↑)

@MainActor
private final class MainWindow: DiguesWindow {
    enum Shortcut {
        case searchAllChats
        case nextChat
        case previousChat
        case focusComposer
    }

    var onShortcut: ((Shortcut) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "f" {
            if onShortcut?(.searchAllChats) == true { return true }
        }
        if flags == [.command, .option] {
            if event.keyCode == 125, onShortcut?(.nextChat) == true { return true }  // Down arrow
            if event.keyCode == 126, onShortcut?(.previousChat) == true { return true }  // Up arrow
        }
        // Tab goes to the message field unless the keyboard is already in a text field.
        if flags.isEmpty, event.keyCode == 48, !(firstResponder is NSText), onShortcut?(.focusComposer) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - Workspace Container (MainSplitViewController + Trailing Peer Info Inspector)

/// Hosts `MainSplitViewController` alongside an optional trailing `PeerInfoViewController` inspector pane
/// without disturbing the split view's two-item autosave or minimum-width constraints.
@MainActor
private final class MainWorkspaceViewController: NSViewController {
    let split: MainSplitViewController
    let session: CoreSession
    let accountId: Int

    private var inspector: PeerInfoViewController?
    private let inspectorDivider = NSBox()
    private let inspectorContainer = NSView()
    private static let inspectorWidth: CGFloat = 310
    private static let inspectorDividerWidth: CGFloat = 1

    var inspectorChatId: Int? { inspector?.chatId }

    init(split: MainSplitViewController, session: CoreSession, accountId: Int) {
        self.split = split
        self.session = session
        self.accountId = accountId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))

        addChild(split)
        root.addSubview(split.view)
        inspectorDivider.boxType = .separator
        inspectorDivider.isHidden = true
        inspectorContainer.wantsLayer = true
        inspectorContainer.isHidden = true
        root.addSubview(inspectorDivider)
        root.addSubview(inspectorContainer)
        view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        inspectorContainer.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        updateInspectorLayout()
    }

    func togglePeerInfo(chatId: Int) {
        if inspector?.chatId == chatId {
            hidePeerInfo()
        } else {
            showPeerInfo(chatId: chatId)
        }
    }

    func showPeerInfo(chatId: Int) {
        if inspector?.chatId == chatId { return }
        removeInspectorController()
        let next = PeerInfoViewController(session: session, accountId: accountId, chatId: chatId)
        next.onClose = { [weak self] in self?.hidePeerInfo() }
        next.onOpenChat = { [weak self] id, msgId in
            self?.split.open(chatId: id, messageId: msgId)
        }
        next.onChatLeft = { [weak self] in self?.hidePeerInfo() }

        addChild(next)
        next.view.translatesAutoresizingMaskIntoConstraints = false
        inspectorContainer.addSubview(next.view)
        NSLayoutConstraint.activate([
            next.view.topAnchor.constraint(equalTo: inspectorContainer.topAnchor),
            next.view.bottomAnchor.constraint(equalTo: inspectorContainer.bottomAnchor),
            next.view.leadingAnchor.constraint(equalTo: inspectorContainer.leadingAnchor),
            next.view.trailingAnchor.constraint(equalTo: inspectorContainer.trailingAnchor),
        ])
        inspector = next
        inspectorDivider.isHidden = false
        inspectorContainer.isHidden = false
        updateInspectorLayout()
    }

    func hidePeerInfo() {
        removeInspectorController()
        inspectorDivider.isHidden = true
        inspectorContainer.isHidden = true
        updateInspectorLayout()
    }

    func chatSelectionChanged(to chatId: Int) {
        // Keep an open inspector synchronized with the newly selected chat.
        if inspector != nil, inspector?.chatId != chatId {
            showPeerInfo(chatId: chatId)
        }
    }

    private func removeInspectorController() {
        inspector?.view.removeFromSuperview()
        inspector?.removeFromParent()
        inspector = nil
    }

    private func updateInspectorLayout() {
        let isOpen = inspector != nil
        let required = split.minimumPaneWidth + Self.inspectorDividerWidth + Self.inspectorWidth
        let sideBySide = isOpen && view.bounds.width >= required
        let bounds = view.bounds
        let inspector = NSRect(x: bounds.maxX - Self.inspectorWidth, y: 0, width: Self.inspectorWidth, height: bounds.height)
        let divider = NSRect(
            x: inspector.minX - Self.inspectorDividerWidth, y: 0, width: Self.inspectorDividerWidth, height: bounds.height)
        split.view.frame = NSRect(x: 0, y: 0, width: sideBySide ? divider.minX : bounds.width, height: bounds.height)
        inspectorContainer.frame = inspector
        inspectorDivider.frame = divider
        inspectorContainer.layer?.shadowOpacity = (isOpen && !sideBySide) ? 0.22 : 0
        inspectorContainer.layer?.shadowRadius = 10
        inspectorContainer.layer?.shadowOffset = CGSize(width: -2, height: 0)
    }
}

/// Holds the current content pinned to the window, so swapping it never resizes the window.
@MainActor
private final class RootViewController: NSViewController {
    private(set) var current: NSViewController?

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

/// A centred message with a Retry button, for a profile that failed to open.
@MainActor
final class MessageViewController: NSViewController {
    private let message: String
    private let onRetry: (@MainActor () -> Void)?

    init(message: String, onRetry: (@MainActor () -> Void)? = nil) {
        self.message = message
        self.onRetry = onRetry
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let icon = NSImageView(
            image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 32, weight: .light)
        icon.contentTintColor = .secondaryLabelColor

        let label = NSTextField(wrappingLabelWithString: message)
        label.font = MacTypography.body
        label.alignment = .center
        label.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [icon, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        if onRetry != nil {
            let retry = NSButton(title: String(localized: "Retry"), target: self, action: #selector(retryTapped))
            retry.bezelStyle = .push
            stack.addArrangedSubview(retry)
        }

        let view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        self.view = view
    }

    @objc private func retryTapped() { onRetry?() }
}
