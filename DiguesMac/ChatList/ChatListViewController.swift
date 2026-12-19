import AppKit
import Chatmail

enum SidebarComposeAction {
    case newMessage
    case newGroup
    case newChannel
    case newContact
    case contacts
    case scanQR
    case qrFromImage
}

/// The sidebar: header with search and compose, connection status, chat list, archived list, and search results.
@MainActor
final class ChatListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate,
    NSMenuDelegate
{
    private enum Mode {
        case main
        case archived
        case search
    }

    private enum SearchRow {
        case header(title: String, actionTitle: String? = nil, action: (() -> Void)? = nil)
        case recent(ChatListItem, subtitle: String?)
        case chat(ChatListItem)
        case contact(PeerContact)
        case message(ChatListSearch.Hit)
        case loadMore
        case retry(String, () -> Void)
        /// A greyed row standing in for results still loading.
        case placeholder

        enum Target: Equatable { case chat(Int), contact(Int), message(Int) }

        var target: Target? {
            switch self {
            case .recent(let item, _), .chat(let item): .chat(item.id)
            case .contact(let person): .contact(person.id)
            case .message(let hit): .message(hit.id)
            case .header, .loadMore, .retry, .placeholder: nil
            }
        }

        var isSelectable: Bool { target != nil }
    }

    private let session: CoreSession
    let accountId: Int
    private let store: ChatListStore
    private let contactsStore: ContactsStore
    private var archivedStore: ChatListStore?
    private let search: ChatListSearch

    private var eventToken: UUID?
    private var loops: [ObservationLoop] = []
    private var archivedLoop: ObservationLoop?
    private var searchTask: Task<Void, Never>?
    private var contactOpenTask: Task<Void, Never>?

    private var mode: Mode = .main {
        didSet {
            guard oldValue != mode else { return }
            reveal.close(animated: false)
            keyboardHighlight = nil
            archiveRevealed = false
        }
    }
    private var keyboardHighlight: String? {
        didSet {
            guard oldValue != keyboardHighlight else { return }
            for id in [oldValue, keyboardHighlight].compactMap({ $0 }) {
                guard let index = rows.firstIndex(where: { $0.id == id }),
                    let view = tableView.rowView(atRow: index, makeIfNecessary: false) as? ChatListRowView
                else { continue }
                view.isKeyboardHighlighted = id == keyboardHighlight
            }
        }
    }
    private var archiveRevealed = false
    private var updatingArchive = false
    var onExpand: (() -> Void)?
    var isCompact = false {
        didSet {
            guard oldValue != isCompact else { return }
            if isCompact { exitSearch(); exitArchivedMode() }
            guard isViewLoaded else { return }
            reveal.close(animated: false)
            updateHeaderMode()
            updateEmptyState()
            scrollView.contentInsets.bottom = isCompact ? 0 : SidebarTabBar.reservedHeight
            tableView.reloadData()
            restoreSelection(notify: false)
        }
    }
    private let defaults: UserDefaults
    private var archiveMode: ArchiveMode {
        didSet { defaults.set(archiveMode.rawValue, forKey: ArchiveMode.key(accountId)) }
    }
    /// Rows currently rendered in main or archived mode; differs from active store only inside `applyRows`.
    private var rows: [ChatListStore.Row] = []
    /// Media previews last applied to `rows`, so preview-only changes reconfigure just those visible cells.
    private var renderedMediaPreviews: [Int: ChatListMediaPreview] = [:]
    /// Rows currently rendered in search mode.
    private var searchRows: [SearchRow] = []
    private var renderedQuery: String?
    private var loadedHandlers: [@MainActor () -> Void] = []
    private(set) var selectedChatId: Int?
    private var suppressSelectionNotification = false

    /// Called when the user selects a chat row; the split view opens it in the chat pane.
    var onOpenChat: ((ChatListItem) -> Void)?
    var onDropFiles: ((ChatListItem, [ChatAttachmentSource]) -> Void)?
    /// The profile's own name, for our `/me` previews.
    var selfName: () -> String? = { nil }
    /// Called when opening a chat by id (search message hit, contact, deep link, or shortcut).
    var onRequestOpenChat: ((Int, Int?) -> Void)?
    /// Called whenever the selected chat id changes (keeps inspector and menus synced).
    var onSelectionChanged: ((Int?) -> Void)?
    /// Called when the user triggers a compose action from the header menu or empty state.
    var onComposeAction: ((SidebarComposeAction) -> Void)?
    /// Called before a shortcut or search acts on the list, so the Chats tab is the one on screen.
    var onReveal: (() -> Void)?
    /// The sidebar's colours whenever the theme or appearance changes.
    var onColors: ((SidebarColors) -> Void)?
    /// Called whenever unread count of unmuted chats changes (drives the Dock badge).
    var onUnreadChanged: ((Int) -> Void)?
    /// The same count for the Chats tab, which the Dock hook doesn't share.
    var onChatsBadge: ((Int) -> Void)? { didSet { onChatsBadge?(store.unread) } }

    // Header: "Chats" with compose, or "Archived Chats" with back and mark-all-read; search under it in the main list.
    private let composeButton = NSButton()
    private let backButton = NSButton()
    private let archiveReadAllButton = NSButton()
    private lazy var header = SidebarHeader(back: backButton, trailing: [archiveReadAllButton, composeButton])
    private let scopes = NSSegmentedControl()
    private var labelledScopesWidth: CGFloat = 0
    private var searchField: NSSearchField { header.search }
    private var headerHeight: NSLayoutConstraint?

    // Main table & empty/error states
    private let tableView = SidebarTableView()
    private let scrollView = OverlayScrollView()
    private lazy var reveal = RowRevealController(table: tableView)
    private let emptyContainer = NSStackView()
    private let emptyIcon = NSImageView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let emptyActionButton = NSButton()

    // Context menu state
    private let rowMenu = NSMenu()
    private var contextMenuItem: ChatListItem?

    init(session: CoreSession, accountId: Int, defaults: UserDefaults = .standard) {
        self.session = session
        self.accountId = accountId
        self.defaults = defaults
        archiveMode = defaults.string(forKey: ArchiveMode.key(accountId)).flatMap(ArchiveMode.init) ?? .normal
        store = ChatListStore(client: session.client, accountId: accountId)
        contactsStore = ContactsStore(client: session.client, accountId: accountId)
        search = ChatListSearch(client: session.client, accountId: accountId, defaults: defaults)
        super.init(nibName: nil, bundle: nil)
        // Registered before the first load, so no change falls between the load and the subscription.
        eventToken = session.macEvents.register { [weak self] event in
            guard let self else { return }
            self.store.handle(event)
            self.archivedStore?.handle(event)
            if self.contactsStore.isLoaded { self.contactsStore.handle(event) }
            if self.mode == .search {
                let revision = self.search.revision
                self.search.handle(event)
                if self.search.revision != revision { self.scheduleSearchLoad() }
            }
        }
        loops = [
            ObservationLoop { [weak self] in self?.applyMainRows() },
            ObservationLoop { [weak self] in self?.applyConnection() },
            ObservationLoop { [weak self] in self?.applyLoaded() },
            ObservationLoop { [weak self] in self?.applyUnread() },
            ObservationLoop { [weak self] in self?.applySearchState() },
        ]
        store.reload()
        store.refreshConnectivity()
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        if let eventToken { session.macEvents.unregister(eventToken) }
        for loop in loops { loop.cancel() }
        archivedLoop?.cancel()
        searchTask?.cancel()
        contactOpenTask?.cancel()
    }

    func whenLoaded(_ handler: @escaping @MainActor () -> Void) {
        if store.isLoaded || store.error != nil { handler() } else { loadedHandlers.append(handler) }
    }

    /// Visible chats in the active list (excluding the Archived Chats link row), for ⌘1–9 and menu titles.
    var visibleChats: [ChatListItem] {
        activeStore.rows.compactMap(\.chat)
    }

    var selectedChatItem: ChatListItem? {
        guard let selectedChatId else { return nil }
        return activeStore.item(selectedChatId) ?? store.item(selectedChatId) ?? archivedStore?.item(selectedChatId)
    }

    var isShowingArchived: Bool { mode == .archived }

    private var activeStore: ChatListStore {
        mode == .archived ? (archivedStore ?? store) : store
    }

    // MARK: View setup

    override func loadView() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: MacMetrics.sidebarWidth, height: 700))

        buildHeader()
        buildTable()
        let labels = [
            String(localized: "Chats"), String(localized: "Messages"), PeerInfoPane.media.title, PeerInfoPane.links.title,
            PeerInfoPane.files.title,
        ]
        scopes.segmentCount = labels.count
        scopes.trackingMode = .selectOne
        scopes.segmentStyle = .rounded
        scopes.controlSize = .small
        for (index, label) in labels.enumerated() {
            scopes.setLabel(label, forSegment: index)
            scopes.setToolTip(label, forSegment: index)
        }
        labelledScopesWidth = scopes.fittingSize.width
        scopes.target = self
        scopes.action = #selector(changeScope)
        scopes.selectedSegment = 0
        buildEmptyState()

        for subview in [header, scopes, scrollView, emptyContainer] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }

        let height = header.heightAnchor.constraint(equalToConstant: SidebarHeader.height)
        headerHeight = height
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            height,

            scopes.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            scopes.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -5),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyContainer.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyContainer.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            emptyContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])

        self.view = view
        updateHeaderMode()
        updateEmptyState()
    }

    private func buildHeader() {
        header.onFocus = { [weak self] in self?.enterSearchMode() }
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldChanged)
        searchField.setAccessibilityLabel(String(localized: "Search chats"))

        composeButton.image = NSImage(
            systemSymbolName: "square.and.pencil", accessibilityDescription: String(localized: "New Message"))
        composeButton.toolTip = String(localized: "New Message")
        composeButton.target = self
        composeButton.action = #selector(showComposeMenu(_:))

        backButton.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: String(localized: "Back"))
        backButton.toolTip = String(localized: "Back to Chats")
        backButton.target = self
        backButton.action = #selector(exitArchivedMode)

        archiveReadAllButton.image = NSImage(
            systemSymbolName: "checkmark.message", accessibilityDescription: String(localized: "Mark All as Read"))
        archiveReadAllButton.toolTip = String(localized: "Mark All as Read")
        archiveReadAllButton.target = self
        archiveReadAllButton.action = #selector(markArchiveAllRead)
    }

    private func buildTable() {
        tableView.onColors = { [weak self] colors in
            self?.composeButton.contentTintColor = colors.accent
            self?.backButton.contentTintColor = colors.accent
            self?.archiveReadAllButton.contentTintColor = colors.accent
            self?.onColors?(colors)
        }
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("chat"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = MacMetrics.chatListRowHeight
        tableView.usesAutomaticRowHeights = false
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.registerForDraggedTypes([.fileURL, .png, .tiff])
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableClicked)
        tableView.onReturnKey = { [weak self] in self?.activateSelectedRow() }
        tableView.onEscapeKey = { [weak self] in self?.handleEscapeKey() }
        tableView.onTypeToSearch = { [weak self] text in self?.typeToSearch(text) ?? false }
        tableView.onArrow = { [weak self] delta in self?.moveListHighlight(delta) ?? false }
        tableView.reveal = reveal
        reveal.actions = { [weak self] row in self?.revealSet(at: row) }

        rowMenu.delegate = self
        tableView.menu = rowMenu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.verticalScrollElasticity = .allowed
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(archiveScrolled), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets.bottom = SidebarTabBar.reservedHeight
    }

    private func buildEmptyState() {
        emptyContainer.orientation = .vertical
        emptyContainer.alignment = .centerX
        emptyContainer.spacing = 8
        emptyContainer.isHidden = true

        emptyIcon.symbolConfiguration = .init(pointSize: 30, weight: .light)
        emptyIcon.contentTintColor = .tertiaryLabelColor

        emptyLabel.font = MacTypography.body
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center

        emptyActionButton.bezelStyle = .push
        emptyActionButton.controlSize = .regular
        emptyActionButton.target = self
        emptyActionButton.action = #selector(emptyActionTapped)

        for subview in [emptyIcon, emptyLabel, emptyActionButton] as [NSView] {
            emptyContainer.addArrangedSubview(subview)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let usesIcons = view.bounds.width - 20 < labelledScopesWidth
        guard (scopes.image(forSegment: 2) != nil) != usesIcons else { return }
        for (index, symbol) in ["photo", "link", "doc"].enumerated() {
            let segment = index + 2, label = scopes.toolTip(forSegment: segment) ?? ""
            scopes.setLabel(usesIcons ? "" : label, forSegment: segment)
            scopes.setImage(
                usesIcons ? NSImage(systemSymbolName: symbol, accessibilityDescription: label) : nil, forSegment: segment)
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // The window would start in the search field and hide its placeholder; the list takes the keys instead.
        view.window?.initialFirstResponder = tableView
        if view.window?.firstResponder === searchField.currentEditor() { view.window?.makeFirstResponder(tableView) }
    }

    // MARK: Public navigation & actions

    func focusSearch(messages: Bool = false) {
        if isCompact { onExpand?() }
        onReveal?()
        if mode == .archived { exitArchivedMode() }
        enterSearchMode()
        if messages, scopes.selectedSegment != 1 {
            scopes.selectedSegment = 1
            changeScope()
        }
        view.window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    func exitSearch() {
        guard mode == .search || !searchField.stringValue.isEmpty else { return }
        searchTask?.cancel()
        searchTask = nil
        contactOpenTask?.cancel()
        searchField.stringValue = ""
        search.query = ""
        header.isSearching = false
        mode = .main
        rows = mainRows
        tableView.reloadData()
        restoreSelection(notify: false)
        updateHeaderMode()
        updateEmptyState()
        if view.window?.firstResponder === searchField.currentEditor() || view.window?.firstResponder === searchField {
            view.window?.makeFirstResponder(tableView)
        }
    }

    func clearSelection(ifChat id: Int) {
        guard selectedChatId == id else { return }
        selectedChatId = nil
        selectRowSilently(nil)
        onSelectionChanged?(nil)
    }

    func selectChat(id: Int, notify: Bool) {
        keyboardHighlight = nil
        selectedChatId = id
        onSelectionChanged?(id)
        if mode == .search { exitSearch() }
        if let index = rows.firstIndex(where: { $0.chat?.id == id }) {
            selectRowSilently(index)
            tableView.scrollRowToVisible(index)
            if notify, let item = rows[index].chat { onOpenChat?(item) }
        } else {
            selectRowSilently(nil)
            if notify { onRequestOpenChat?(id, nil) }
        }
    }

    /// Selects the 0-based visible chat (for ⌘1–⌘9), skipping the Archived Chats row.
    func selectChatAtIndex(_ index: Int) {
        let chats = visibleChats
        guard chats.indices.contains(index) else { return }
        onReveal?()
        if mode == .search { exitSearch() }
        let chat = chats[index]
        selectChat(id: chat.id, notify: true)
    }

    /// Moves to the next (+1) or previous (-1) visible chat, wrapping cleanly.
    func selectAdjacentChat(delta: Int) {
        let chats = visibleChats
        guard !chats.isEmpty else { return }
        onReveal?()
        if mode == .search { exitSearch() }
        let nextIndex: Int
        if let selectedChatId, let current = chats.firstIndex(where: { $0.id == selectedChatId }) {
            nextIndex = (current + delta + chats.count) % chats.count
        } else {
            nextIndex = delta >= 0 ? 0 : chats.count - 1
        }
        selectChat(id: chats[nextIndex].id, notify: true)
    }

    func toggleReadSelectedChat() {
        guard let item = selectedChatItem else { return }
        activeStore.toggleRead(item)
    }

    func toggleMuteSelectedChat() {
        guard let item = selectedChatItem else { return }
        activeStore.setMuted(item, seconds: item.isMuted ? 0 : nil)
    }

    func togglePinSelectedChat() {
        guard mode != .archived, let item = selectedChatItem else { return }
        store.setPinned(item, !item.isPinned)
    }

    func toggleArchiveSelectedChat() {
        guard let item = selectedChatItem else { return }
        activeStore.setArchived(item.id, !activeStore.archived)
    }

    func deleteSelectedChat() {
        guard let item = selectedChatItem else { return }
        confirmDelete(item)
    }

    // MARK: Store observers

    private func applyLoaded() {
        guard store.isLoaded || store.error != nil else { return }
        updateEmptyState()
        let handlers = loadedHandlers
        loadedHandlers = []
        for handler in handlers { handler() }
    }

    private func applyConnection() {
        // The empty search field shows the connection state, so it takes no room of its own and moves nothing.
        header.placeholder =
            SyncPause.shared.isOn
            ? String(localized: "Offline") : store.connection?.text ?? String(localized: "Search")
    }

    private func applyUnread() {
        let unread = store.unread
        onUnreadChanged?(unread)
        onChatsBadge?(unread)
    }

    private var mainRows: [ChatListStore.Row] {
        let all = store.rows
        if archiveMode == .hidden, !archiveRevealed, case .archive? = all.first { return Array(all.dropFirst()) }
        return all
    }

    private func applyMainRows() {
        let new = mainRows
        let top = store.archivedTop
        let previews = store.mediaPreviews
        guard mode == .main else { return }
        applyStoreRows(new)
        refreshChangedMediaCells(to: previews)
        // The newest date or individual unread states can change while the count and names stay the same.
        if isViewLoaded, case .archive(let unread, _)? = new.first,
            let cell = tableView.view(atColumn: 0, row: 0, makeIfNecessary: false) as? ArchiveRowCellView
        {
            cell.configure(unread: unread, top: top)
        }
    }

    private func applyArchivedRows() {
        guard let archivedStore else { return }
        let new = archivedStore.rows
        let previews = archivedStore.mediaPreviews
        archiveReadAllButton.isHidden = mode != .archived || archivedStore.unread == 0
        header.needsLayout = true
        guard mode == .archived else { return }
        applyStoreRows(new)
        refreshChangedMediaCells(to: previews)
    }

    private func refreshChangedMediaCells(to previews: [Int: ChatListMediaPreview]) {
        let previous = renderedMediaPreviews
        renderedMediaPreviews = previews
        guard previous != previews, isViewLoaded else { return }
        let visible = tableView.rows(in: tableView.visibleRect)
        guard visible.length > 0 else { return }
        for index in visible.location..<(visible.location + visible.length) where rows.indices.contains(index) {
            guard case .chat(let item) = rows[index], previous[item.id] != previews[item.id],
                let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatListCellView
            else { continue }
            cell.configure(item, selfName: selfName(), mediaPreview: previews[item.id])
        }
    }

    private func applyStoreRows(_ new: [ChatListStore.Row]) {
        let old = rows
        guard new != old else {
            updateEmptyState()
            return
        }
        reveal.close(animated: false)
        if let keyboardHighlight, !new.contains(where: { $0.id == keyboardHighlight }) { self.keyboardHighlight = nil }
        rows = new
        // The first fill happens before the list is on screen; later ones move rows instead of reloading them.
        guard tableView.window != nil, !old.isEmpty else {
            tableView.reloadData()
            restoreSelection(notify: false)
            updateEmptyState()
            return
        }
        let oldIds = old.map(\.id)
        let newIds = new.map(\.id)
        if let steps = ChatListDiff.steps(from: oldIds, to: newIds) {
            tableView.beginUpdates()
            for step in steps {
                switch step {
                case .remove(let offset):
                    tableView.removeRows(at: IndexSet(integer: offset), withAnimation: .effectFade)
                case .move(let from, let to):
                    tableView.moveRow(at: from, to: to)
                case .insert(let offset):
                    tableView.insertRows(at: IndexSet(integer: offset), withAnimation: .effectFade)
                }
            }
            tableView.endUpdates()
        } else if oldIds != newIds {
            tableView.reloadData()
        }
        // Rows that stayed but changed are updated in place: a reload would flash them.
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, row) in new.enumerated() {
            if before[row.id] != row { configure(tableView.view(atColumn: 0, row: index, makeIfNecessary: false), row) }
            if let rowView = tableView.rowView(atRow: index, makeIfNecessary: false) as? ChatListRowView {
                configureRowChrome(rowView, at: index)
            }
        }
        restoreSelection(notify: false)
        updateEmptyState()
    }

    private func configureRowChrome(_ rowView: ChatListRowView, at index: Int) {
        guard rows.indices.contains(index) else { return }
        let row = rows[index]
        if isCompact { rowView.separatorX = nil; return }
        rowView.isKeyboardHighlighted = row.id == keyboardHighlight
        switch row {
        case .archive:
            rowView.isArchive = true
            rowView.separatorX = archiveMode == .collapsed ? nil : MacMetrics.chatListInset * 2 + MacMetrics.chatListAvatar
        case .chat(let item):
            let nextIsPinned = index + 1 < rows.count && rows[index + 1].chat?.isPinned == true
            let lastPinned = item.isPinned && !nextIsPinned && index + 1 < rows.count
            rowView.separatorX = lastPinned ? 0 : MacMetrics.chatListInset * 2 + MacMetrics.chatListAvatar
        }
    }

    private func configure(_ cell: NSView?, _ row: ChatListStore.Row) {
        if let cell = cell as? SidebarAvatarCell { cell.show(row); return }
        switch row {
        case .chat(let item):
            (cell as? ChatListCellView)?.configure(
                item, selfName: selfName(), mediaPreview: activeStore.mediaPreview(for: item.id))
        case .archive(let unread, _):
            (cell as? ArchiveLinkCellView)?.configure(unread: unread)
            (cell as? ArchiveRowCellView)?.configure(unread: unread, top: store.archivedTop)
        }
    }

    @objc private func archiveScrolled() {
        guard mode == .main, archiveMode == .hidden, !updatingArchive, case .archive? = store.rows.first else { return }
        let clip = scrollView.contentView
        let y = clip.bounds.minY
        let height = MacMetrics.chatListRowHeight
        guard archiveRevealed ? y >= height : y < -60 else { return }
        updatingArchive = true
        defer { updatingArchive = false }
        archiveRevealed.toggle()
        rows = mainRows
        reveal.close(animated: false)
        tableView.reloadData()
        restoreSelection(notify: false)
        updateEmptyState()
        // Once the archive scrolls offscreen, keep the same chat at the top after taking its row out.
        var bounds = clip.bounds
        bounds.origin.y = archiveRevealed ? 0 : y - height
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    private func setArchiveMode(_ new: ArchiveMode) {
        guard mode == .main, case .archive? = store.rows.first else { return }
        archiveMode = new
        archiveRevealed = false
        reveal.close(animated: false)
        keyboardHighlight = nil
        rows = mainRows
        tableView.reloadData()
        restoreSelection(notify: false)
        updateEmptyState()
        if !rows.isEmpty { tableView.scrollRowToVisible(0) }
    }

    private func restoreSelection(notify: Bool) {
        guard mode != .search else { return }
        guard let selectedChatId, let index = rows.firstIndex(where: { $0.chat?.id == selectedChatId }) else {
            selectRowSilently(nil)
            return
        }
        if tableView.selectedRow != index {
            selectRowSilently(index)
        }
        if notify, let item = rows[index].chat { onOpenChat?(item) }
    }

    private func selectRowSilently(_ index: Int?) {
        suppressSelectionNotification = true
        defer { suppressSelectionNotification = false }
        if let index {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
    }

    // MARK: Modes (Archived / Search)

    private func updateHeaderMode() {
        let isArchived = mode == .archived
        header.isHidden = isCompact
        searchField.isHidden = isArchived || isCompact
        composeButton.isHidden = isArchived
        backButton.isHidden = !isArchived
        header.title.stringValue = isArchived ? String(localized: "Archived Chats") : String(localized: "Chats")
        archiveReadAllButton.isHidden = !isArchived || (archivedStore?.unread ?? 0) == 0
        scopes.isHidden = mode != .search || isCompact
        headerHeight?.constant = isCompact ? SidebarHeader.titleRow : header.preferredHeight + (scopes.isHidden ? 0 : 30)
        header.needsLayout = true
        applyConnection()
    }

    func makeQuickSwitcher(select: @escaping (Int) -> Void) async -> QuickSwitcher {
        let archive = prepareArchive()
        let archivedLoad = archive.reload(), contactsLoad = contactsStore.reload()
        await archivedLoad.value
        await contactsLoad.value
        let direct = Set(store.directContacts.values).union(archive.directContacts.values)
        let missing = direct.subtracting(contactsStore.contacts.map(\.id))
        let peers: [Int: PeerContact]
        if missing.isEmpty || Task.isCancelled {
            peers = [:]
        } else {
            // The address book can omit the peer of an existing direct chat.
            peers =
                (try? await session.client.request(
                    "get_contacts_by_ids", [accountId, Array(missing)],
                    as: [Int: PeerContact].self)) ?? [:]
        }
        let switcher = QuickSwitcher(home: store, archive: archive, contacts: contactsStore, directPeers: peers, select: select)
        switcher.colors = tableView.colors
        return switcher
    }

    private func prepareArchive() -> ChatListStore {
        if let archivedStore { return archivedStore }
        let archive = ChatListStore(client: session.client, accountId: accountId, archived: true)
        archivedStore = archive
        archivedLoop = ObservationLoop { [weak self] in self?.applyArchivedRows() }
        return archive
    }

    private func enterArchivedMode() {
        if isCompact { onExpand?() }
        _ = prepareArchive()
        mode = .archived
        rows =
            if let archivedStore, archivedStore.isLoaded { archivedStore.rows } else {
                store.archivedTop.map(ChatListStore.Row.chat)
            }
        updateHeaderMode()
        tableView.reloadData()
        restoreSelection(notify: false)
        updateEmptyState()
        archivedStore?.reload()
    }

    @objc private func exitArchivedMode() {
        guard mode == .archived else { return }
        mode = .main
        rows = mainRows
        updateHeaderMode()
        tableView.reloadData()
        restoreSelection(notify: false)
        updateEmptyState()
    }

    @objc private func markArchiveAllRead() {
        archivedStore?.markAllRead()
    }

    private func enterSearchMode() {
        guard mode != .search else { return }
        renderedQuery = nil
        search.scope = .chats
        search.selectMedia(nil)
        scopes.selectedSegment = 0
        mode = .search
        updateHeaderMode()
        if search.finished { search.restart() }
        scheduleSearchLoad()
        rebuildSearchRows()
    }

    @objc private func changeScope() {
        let index = scopes.selectedSegment
        let panes: [PeerInfoPane?] = [nil, nil, .media, .links, .files]
        guard panes.indices.contains(index) else { return }
        contactOpenTask?.cancel()
        search.scope = index == 0 ? .chats : .messages
        search.selectMedia(panes[index])
        renderedQuery = nil
        scheduleSearchLoad()
        rebuildSearchRows()
        view.window?.makeFirstResponder(searchField)
    }

    private func applySearchState() {
        // Observe every search property we render so live updates refresh the table.
        _ = (
            search.revision, search.chats?.count, search.contacts.count, search.hits.count,
            search.finished, search.failure, search.pageFailure, search.remaining.count, search.recentIDs
        )
        header.isSearching = mode == .search && (!search.term.isEmpty || search.mediaPane != nil) && !search.finished
        guard mode == .search else { return }
        rebuildSearchRows()
    }

    private func rebuildSearchRows() {
        var next: [SearchRow] = []
        let term = search.term
        if term.isEmpty && search.mediaPane == nil {
            if search.scope == .chats {
                let recents = search.recents(in: store)
                if !recents.isEmpty {
                    next.append(
                        .header(title: String(localized: "Recent"), actionTitle: String(localized: "Clear")) {
                            [weak self] in self?.search.clearRecent()
                        })
                    for item in recents {
                        next.append(.recent(item, subtitle: search.recentSubtitle(item)))
                    }
                } else if !store.searchSuggestions.isEmpty {
                    next.append(.header(title: String(localized: "Chats")))
                    for item in store.searchSuggestions {
                        next.append(.chat(item))
                    }
                }
            }
        } else {
            let matchedChats =
                search.chats ?? store.rows.compactMap(\.chat).filter { $0.name.localizedStandardContains(term) }
            let peers = matchedChats.map(SearchRow.chat) + search.contacts.map(SearchRow.contact)
            if search.scope == .chats { next.append(contentsOf: peers) }
            if search.scope == .messages, !search.hits.isEmpty || !search.remaining.isEmpty {
                for hit in search.hits { next.append(.message(hit)) }
                if let pageFailure = search.pageFailure {
                    next.append(
                        .retry(pageFailure) { [weak self] in
                            self?.search.retryPage()
                            Task { await self?.search.loadNextPage() }
                        })
                } else if search.finished, !search.remaining.isEmpty {
                    next.append(.loadMore)
                }
            }
            if let failure = search.failure {
                next.append(
                    .retry(failure) { [weak self] in
                        self?.search.restart()
                        self?.scheduleSearchLoad()
                    })
            }
        }
        if !term.isEmpty || search.mediaPane != nil, next.isEmpty, !search.finished {
            next = Array(repeating: .placeholder, count: 4)
        }
        let selected = tableView.selectedRow
        let target = renderedQuery == term && searchRows.indices.contains(selected) ? searchRows[selected].target : nil
        renderedQuery = term
        searchRows = next
        tableView.reloadData()
        selectRowSilently(target.flatMap { target in next.firstIndex { $0.target == target } })
        updateEmptyState()
    }

    private func scheduleSearchLoad() {
        searchTask?.cancel()
        guard !search.term.isEmpty || search.mediaPane != nil else {
            searchTask = Task { [weak self] in await self?.search.loadRecentItems() }
            return
        }
        let targetTerm = search.term
        searchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, !Task.isCancelled, self.search.term == targetTerm else { return }
            await self.search.load()
        }
    }

    // MARK: Empty & Error states

    private func updateEmptyState() {
        if isCompact { emptyContainer.isHidden = true; return }
        switch mode {
        case .main:
            if !store.isLoaded, let error = store.error, rows.isEmpty {
                showEmpty(
                    symbol: "exclamationmark.triangle",
                    message: error,
                    actionTitle: String(localized: "Retry"))
            } else if store.isLoaded, store.rows.isEmpty {
                showEmpty(
                    symbol: "bubble.left.and.bubble.right",
                    message: String(localized: "No chats yet"),
                    actionTitle: String(localized: "New Message"))
            } else {
                emptyContainer.isHidden = true
            }
        case .archived:
            if let archivedStore, archivedStore.isLoaded, rows.isEmpty {
                showEmpty(
                    symbol: "archivebox",
                    message: String(localized: "No archived chats"),
                    actionTitle: nil)
            } else {
                emptyContainer.isHidden = true
            }
        case .search:
            if !search.term.isEmpty, searchRows.isEmpty, search.finished {
                showEmpty(
                    symbol: "magnifyingglass",
                    message: String(localized: "No results for \"\(search.term)\""),
                    actionTitle: nil)
            } else if search.term.isEmpty, searchRows.isEmpty, store.isLoaded {
                showEmpty(
                    symbol: "magnifyingglass",
                    message: search.mediaPane != nil
                        ? String(localized: "No results")
                        : search.scope == .messages
                            ? String(localized: "Search messages") : String(localized: "Chats and Contacts"),
                    actionTitle: nil)
            } else {
                emptyContainer.isHidden = true
            }
        }
    }

    private func showEmpty(symbol: String, message: String, actionTitle: String?) {
        emptyIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        emptyLabel.stringValue = message
        if let actionTitle {
            emptyActionButton.title = actionTitle
            emptyActionButton.isHidden = false
        } else {
            emptyActionButton.isHidden = true
        }
        emptyContainer.isHidden = false
    }

    @objc private func emptyActionTapped() {
        if !store.isLoaded, store.error != nil {
            store.reload()
        } else {
            onComposeAction?(.newMessage)
        }
    }

    // MARK: Compose menu

    @objc private func showComposeMenu(_ sender: NSButton) {
        let menu = NSMenu()
        addComposeItem(
            to: menu, title: String(localized: "New Message…"), symbol: "square.and.pencil", action: #selector(composeNewMessage))
        addComposeItem(to: menu, title: String(localized: "New Group…"), symbol: "person.2", action: #selector(composeNewGroup))
        addComposeItem(
            to: menu, title: String(localized: "New Channel…"), symbol: "megaphone", action: #selector(composeNewChannel))
        menu.addItem(.separator())
        addComposeItem(
            to: menu, title: String(localized: "New Contact…"), symbol: "person.badge.plus", action: #selector(composeNewContact))
        addComposeItem(
            to: menu, title: String(localized: "Contacts…"), symbol: "person.crop.rectangle.stack",
            action: #selector(composeContacts))
        menu.addItem(.separator())
        addComposeItem(
            to: menu, title: String(localized: "Scan QR Code…"), symbol: "qrcode.viewfinder", action: #selector(composeScanQR))
        addComposeItem(
            to: menu, title: String(localized: "Add Contact from QR Image…"), symbol: "photo", action: #selector(composeQRImage))
        let origin = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: origin, in: sender)
    }

    private func addComposeItem(to menu: NSMenu, title: String, symbol: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        menu.addItem(item)
    }

    @objc private func composeNewMessage() { onComposeAction?(.newMessage) }
    @objc private func composeNewGroup() { onComposeAction?(.newGroup) }
    @objc private func composeNewChannel() { onComposeAction?(.newChannel) }
    @objc private func composeNewContact() { onComposeAction?(.newContact) }
    @objc private func composeContacts() { onComposeAction?(.contacts) }
    @objc private func composeScanQR() { onComposeAction?(.scanQR) }
    @objc private func composeQRImage() { onComposeAction?(.qrFromImage) }

    // MARK: NSSearchFieldDelegate

    func controlTextDidBeginEditing(_ obj: Notification) {
        guard obj.object as AnyObject? === searchField else { return }
        enterSearchMode()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as AnyObject? === searchField else { return }
        applySearchFieldValue()
    }

    @objc private func searchFieldChanged() {
        applySearchFieldValue()
    }

    private func applySearchFieldValue() {
        let value = searchField.stringValue
        if value.isEmpty && view.window?.firstResponder !== searchField.currentEditor() && mode == .search {
            exitSearch()
            return
        }
        if mode != .search { enterSearchMode() }
        guard search.query != value else { return }
        contactOpenTask?.cancel()
        search.query = value
        scheduleSearchLoad()
    }

    func searchFieldDidEndSearching(_ sender: NSSearchField) {
        guard sender === searchField else { return }
        exitSearch()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSearchHighlight(delta: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSearchHighlight(delta: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            activateHighlightedSearchRow()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            handleEscapeKey()
            return true
        default:
            return false
        }
    }

    private func moveSearchHighlight(delta: Int) {
        let selectable = searchRows.indices.filter { searchRows[$0].isSelectable }
        guard !selectable.isEmpty else { return }
        let current = tableView.selectedRow
        let target: Int
        if let position = selectable.firstIndex(of: current) {
            target = selectable[(position + delta + selectable.count) % selectable.count]
        } else {
            target = delta >= 0 ? selectable[0] : selectable[selectable.count - 1]
        }
        selectRowSilently(target)
        tableView.scrollRowToVisible(target)
    }

    private func activateHighlightedSearchRow() {
        let row = tableView.selectedRow
        if searchRows.indices.contains(row), searchRows[row].isSelectable {
            openSearchRow(at: row)
        } else if let first = searchRows.firstIndex(where: \.isSelectable) {
            openSearchRow(at: first)
        }
    }

    // MARK: Table DataSource & Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        mode == .search ? searchRows.count : rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard mode == .search else {
            if isCompact { return 60 }
            if rows.indices.contains(row), case .archive = rows[row] { return archiveMode.rowHeight }
            return MacMetrics.chatListRowHeight
        }
        guard searchRows.indices.contains(row) else { return MacMetrics.chatListRowHeight }
        switch searchRows[row] {
        case .header: return 20
        case .recent, .chat, .contact, .placeholder: return 50
        case .message: return MacMetrics.chatListRowHeight
        case .loadMore, .retry: return 38
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if mode == .search {
            return searchRows.indices.contains(row) && searchRows[row].isSelectable
        }
        return rows.indices.contains(row)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if mode == .search {
            return makeSearchCell(at: row)
        }
        guard rows.indices.contains(row) else { return nil }
        if isCompact {
            let cell =
                tableView.makeView(withIdentifier: SidebarAvatarCell.identifier, owner: self) as? SidebarAvatarCell
                ?? SidebarAvatarCell()
            cell.show(rows[row])
            return cell
        }
        if case .archive = rows[row] {
            let cell: NSView
            if archiveMode == .collapsed {
                cell =
                    tableView.makeView(withIdentifier: ArchiveLinkCellView.identifier, owner: nil) as? ArchiveLinkCellView
                    ?? ArchiveLinkCellView()
            } else {
                cell =
                    tableView.makeView(withIdentifier: ArchiveRowCellView.identifier, owner: nil) as? ArchiveRowCellView
                    ?? ArchiveRowCellView()
            }
            configure(cell, rows[row])
            return cell
        }
        let cell =
            tableView.makeView(withIdentifier: ChatListCellView.identifier, owner: nil) as? ChatListCellView
            ?? ChatListCellView()
        cell.menuForCell = { [weak self] cell in
            guard let self else { return nil }
            let menu = NSMenu()
            populateRowMenu(menu, at: self.tableView.row(for: cell))
            return menu.items.isEmpty ? nil : menu
        }
        configure(cell, rows[row])
        return cell
    }

    private func makeSearchCell(at index: Int) -> NSView? {
        guard searchRows.indices.contains(index) else { return nil }
        switch searchRows[index] {
        case .header(let title, let actionTitle, let action):
            let cell =
                tableView.makeView(withIdentifier: SearchSectionHeaderView.identifier, owner: nil)
                as? SearchSectionHeaderView ?? SearchSectionHeaderView()
            cell.configure(title: title, actionTitle: actionTitle, action: action)
            return cell
        case .recent(let item, let subtitle):
            let cell =
                tableView.makeView(withIdentifier: SearchPeerCellView.identifier, owner: nil) as? SearchPeerCellView
                ?? SearchPeerCellView()
            cell.configure(chat: item, subtitle: subtitle)
            return cell
        case .chat(let item):
            let cell =
                tableView.makeView(withIdentifier: SearchPeerCellView.identifier, owner: nil) as? SearchPeerCellView
                ?? SearchPeerCellView()
            cell.configure(chat: item, subtitle: nil)
            return cell
        case .contact(let contact):
            let cell =
                tableView.makeView(withIdentifier: SearchPeerCellView.identifier, owner: nil) as? SearchPeerCellView
                ?? SearchPeerCellView()
            cell.configure(contact: contact)
            return cell
        case .message(let hit):
            let cell =
                tableView.makeView(withIdentifier: SearchMessageCellView.identifier, owner: nil) as? SearchMessageCellView
                ?? SearchMessageCellView()
            cell.configure(hit: hit, query: search.term)
            return cell
        case .placeholder:
            return tableView.makeView(withIdentifier: SearchShimmerCellView.identifier, owner: nil) as? SearchShimmerCellView
                ?? SearchShimmerCellView()
        case .loadMore:
            let cell =
                tableView.makeView(withIdentifier: SearchActionCellView.identifier, owner: nil) as? SearchActionCellView
                ?? SearchActionCellView()
            cell.configure(title: String(localized: "Load More Messages")) { [weak self] in
                Task { await self?.search.loadNextPage() }
            }
            return cell
        case .retry(let message, let action):
            let cell =
                tableView.makeView(withIdentifier: SearchActionCellView.identifier, owner: nil) as? SearchActionCellView
                ?? SearchActionCellView()
            cell.configure(title: String(localized: "Retry (\(message))"), action: action)
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView = ChatListRowView()
        rowView.isSearchResult = mode == .search
        rowView.colors = self.tableView.colors
        if mode != .search {
            configureRowChrome(rowView, at: row)
        }
        return rowView
    }

    private func dropTarget(at row: Int) -> ChatListItem? {
        let item: ChatListItem?
        if mode == .search {
            guard searchRows.indices.contains(row) else { return nil }
            switch searchRows[row] {
            case .recent(let chat, _), .chat(let chat): item = chat
            case .message(let hit): item = hit.chat
            default: item = nil
            }
        } else {
            item = rows.indices.contains(row) ? rows[row].chat : nil
        }
        guard let item, !item.isDeviceTalk, !item.isContactRequest else { return nil }
        return item
    }

    func tableView(
        _ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
        proposedDropOperation operation: NSTableView.DropOperation
    ) -> NSDragOperation {
        let target = tableView.row(at: tableView.convert(info.draggingLocation, from: nil))
        guard onDropFiles != nil, dropTarget(at: target) != nil,
            info.draggingPasteboard.availableType(from: [.fileURL, .png, .tiff]) != nil
        else { return [] }
        tableView.setDropRow(target, dropOperation: .on)
        return .copy
    }

    func tableView(
        _ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
        dropOperation operation: NSTableView.DropOperation
    ) -> Bool {
        operation == .on && acceptFiles(from: info.draggingPasteboard, at: row)
    }

    func acceptFiles(from pasteboard: NSPasteboard, at row: Int) -> Bool {
        guard let item = dropTarget(at: row), let onDropFiles else { return false }
        let sources = ChatAttachmentSource.read(pasteboard)
        guard !sources.isEmpty else { return false }
        selectChat(id: item.id, notify: false)
        onDropFiles(item, sources)
        return true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelectionNotification else { return }
        let row = tableView.selectedRow
        if mode == .search { return }
        keyboardHighlight = nil
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .chat(let item):
            selectedChatId = item.id
            onSelectionChanged?(item.id)
            onOpenChat?(item)
        case .archive:
            // Opening Archived Chats never leaves the archive link selected.
            restoreSelection(notify: false)
            enterArchivedMode()
        }
    }

    @objc private func tableClicked() {
        let row = tableView.clickedRow
        guard row >= 0 else { return }
        if mode == .search {
            openSearchRow(at: row)
            return
        }
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .archive:
            enterArchivedMode()
        case .chat(let item):
            // Clicking an already-selected row still ensures the chat is open and active.
            if selectedChatId == item.id { onOpenChat?(item) }
        }
    }

    private func activateSelectedRow() {
        let row = keyboardHighlight.flatMap { id in rows.firstIndex { $0.id == id } } ?? tableView.selectedRow
        if keyboardHighlight != nil {
            keyboardHighlight = nil
            selectRowSilently(row)
        }
        guard row >= 0 else { return }
        if mode == .search {
            openSearchRow(at: row)
        } else if rows.indices.contains(row) {
            switch rows[row] {
            case .archive: enterArchivedMode()
            case .chat(let item):
                selectedChatId = item.id
                onSelectionChanged?(item.id)
                onOpenChat?(item)
            }
        }
    }

    private func moveListHighlight(_ delta: Int) -> Bool {
        if mode == .search {
            moveSearchHighlight(delta: delta)
            return true
        }
        guard selectedChatId == nil, !rows.isEmpty else { return false }
        let current = keyboardHighlight.flatMap { id in rows.firstIndex { $0.id == id } } ?? -1
        let index = min(rows.count - 1, current + delta)
        guard index >= 0 else { return true }
        keyboardHighlight = rows[index].id
        tableView.scrollRowToVisible(index)
        return true
    }

    private func handleEscapeKey() {
        if reveal.close() { return }
        if keyboardHighlight != nil {
            keyboardHighlight = nil
        } else if mode == .search, tableView.selectedRow >= 0 {
            selectRowSilently(nil)
        } else if mode == .search {
            exitSearch()
        } else if mode == .archived {
            exitArchivedMode()
        } else {
            focusSearch()
        }
    }

    private func typeToSearch(_ text: String) -> Bool {
        guard mode == .main, selectedChatId == nil else { return false }
        focusSearch()
        searchField.currentEditor()?.insertText(text)
        return true
    }

    private func revealSet(at row: Int) -> RevealSet? {
        guard !isCompact, mode != .search, rows.indices.contains(row) else { return nil }
        guard let item = rows[row].chat else {
            return RevealSet(
                leading: [
                    RevealAction(title: archiveMode.visibilityTitle, symbol: archiveMode.visibilitySymbol, tone: .inactive) {
                        [weak self] in self?.contextToggleArchiveHidden()
                    }
                ],
                trailing: [
                    RevealAction(title: archiveMode.collapseTitle, symbol: archiveMode.collapseSymbol, tone: .inactive) {
                        [weak self] in self?.contextToggleArchiveCollapsed()
                    }
                ])
        }
        let list = activeStore
        let unread = item.freshMessageCounter > 0
        var set = RevealSet(
            leading: [
                RevealAction(
                    title: unread ? String(localized: "Read") : String(localized: "Unread"),
                    symbol: unread ? "checkmark.message" : "envelope.badge", tone: unread ? .inactive : .accent
                ) { list.toggleRead(item) }
            ],
            trailing: [
                RevealAction(
                    title: list.archived ? String(localized: "Unarchive") : String(localized: "Archive"),
                    symbol: "archivebox", tone: .inactive
                ) { list.setArchived(item.id, !list.archived) },
                RevealAction(title: String(localized: "Delete"), symbol: "trash", tone: .destructive) { [weak self] in
                    self?.confirmDelete(item)
                },
            ])
        if !list.archived {
            set.trailing.append(
                RevealAction(
                    title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                    symbol: item.isPinned ? "pin.slash" : "pin", tone: .constructive
                ) {
                    list.setPinned(item, !item.isPinned)
                })
        }
        return set
    }

    private func openSearchRow(at row: Int) {
        guard searchRows.indices.contains(row) else { return }
        switch searchRows[row] {
        case .recent(let item, _), .chat(let item):
            search.remember(item)
            exitSearch()
            selectChat(id: item.id, notify: false)
            onOpenChat?(item)
        case .message(let hit):
            search.remember(hit.chat)
            exitSearch()
            selectChat(id: hit.chat.id, notify: false)
            if let onRequestOpenChat {
                onRequestOpenChat(hit.chat.id, hit.id)
            } else {
                onOpenChat?(hit.chat)
            }
        case .contact(let contact):
            contactOpenTask?.cancel()
            contactOpenTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let chatId = try await self.contactsStore.chatId(for: contact)
                    guard !Task.isCancelled else { return }
                    self.search.remember(chatId)
                    self.exitSearch()
                    self.selectChat(id: chatId, notify: true)
                } catch {
                    // Opening failed; leave search visible so the user can retry.
                }
            }
        case .loadMore:
            Task { [weak self] in await self?.search.loadNextPage() }
        case .retry(_, let action):
            action()
        case .header, .placeholder:
            break
        }
    }

    // MARK: Context Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        populateRowMenu(menu, at: row)
    }

    func populateRowMenu(_ menu: NSMenu, at row: Int) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        contextMenuItem = nil
        guard mode != .search else { return }
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .archive(let unread, _):
            addMenuItem(
                to: menu, title: String(localized: "Open Archived Chats"), symbol: "archivebox",
                action: #selector(contextOpenArchive))
            let markRead = addMenuItem(
                to: menu, title: String(localized: "Mark All as Read"), symbol: "checkmark.message",
                action: #selector(contextMarkArchiveRead))
            markRead.isEnabled = unread > 0
            menu.addItem(.separator())
            addMenuItem(
                to: menu,
                title: archiveMode.collapseTitle, symbol: archiveMode.collapseSymbol,
                action: #selector(contextToggleArchiveCollapsed))
            addMenuItem(
                to: menu,
                title: archiveMode == .hidden ? String(localized: "Pin in Chat List") : String(localized: "Hide from Chat List"),
                symbol: archiveMode.visibilitySymbol, action: #selector(contextToggleArchiveHidden))
        case .chat(let item):
            contextMenuItem = item
            if item.isContactRequest {
                addMenuItem(
                    to: menu, title: String(localized: "Accept Contact Request"), symbol: "checkmark.circle",
                    action: #selector(contextAcceptRequest))
                addMenuItem(
                    to: menu, title: String(localized: "Block & Delete…"), symbol: "hand.raised",
                    action: #selector(contextBlockRequest))
                menu.addItem(.separator())
            }
            if !activeStore.archived {
                addMenuItem(
                    to: menu,
                    title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                    symbol: item.isPinned ? "pin.slash" : "pin",
                    action: #selector(contextTogglePin))
            }
            let unread = item.freshMessageCounter > 0
            addMenuItem(
                to: menu,
                title: unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread"),
                symbol: unread ? "checkmark.message" : "message.badge",
                action: #selector(contextToggleRead))
            menu.addItem(.separator())
            addMenuItem(
                to: menu,
                title: activeStore.archived ? String(localized: "Unarchive") : String(localized: "Archive"),
                symbol: "archivebox",
                action: #selector(contextToggleArchive))
            if item.isMuted {
                addMenuItem(
                    to: menu, title: String(localized: "Unmute"), symbol: "speaker.wave.2",
                    action: #selector(contextUnmute))
            } else {
                let muteParent = addMenuItem(to: menu, title: String(localized: "Mute"), symbol: "speaker.slash", action: nil)
                let submenu = NSMenu(title: String(localized: "Mute"))
                addMuteOption(to: submenu, title: String(localized: "Mute for 1 Hour"), tag: 3600)
                addMuteOption(to: submenu, title: String(localized: "Mute for 8 Hours"), tag: 8 * 3600)
                addMuteOption(to: submenu, title: String(localized: "Mute for 3 Days"), tag: 3 * 86400)
                submenu.addItem(.separator())
                addMenuItem(
                    to: submenu, title: String(localized: "Mute Until…"), symbol: "calendar", action: #selector(contextMuteUntil))
                addMuteOption(to: submenu, title: String(localized: "Mute Forever"), symbol: "infinity", tag: -1)
                muteParent.submenu = submenu
            }
            menu.addItem(.separator())
            addMenuItem(
                to: menu, title: String(localized: "Clear History…"), symbol: "eraser", action: #selector(contextClearHistory))
            addMenuItem(to: menu, title: String(localized: "Delete Chat…"), symbol: "trash", action: #selector(contextDelete))
        }
    }

    @discardableResult
    private func addMenuItem(to menu: NSMenu, title: String, symbol: String, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        menu.addItem(item)
        return item
    }

    private func addMuteOption(to menu: NSMenu, title: String, symbol: String = "clock", tag: Int) {
        addMenuItem(to: menu, title: title, symbol: symbol, action: #selector(contextMuteDuration(_:))).tag = tag
    }

    @objc private func contextOpenArchive() { enterArchivedMode() }
    @objc private func contextToggleArchiveCollapsed() { setArchiveMode(archiveMode == .collapsed ? .normal : .collapsed) }
    @objc private func contextToggleArchiveHidden() {
        setArchiveMode(archiveMode == .hidden ? .normal : .hidden)
    }
    @objc private func contextMarkArchiveRead() { store.markArchiveRead() }

    @objc private func contextAcceptRequest() {
        guard let item = contextMenuItem else { return }
        activeStore.acceptContactRequest(item.id)
    }

    @objc private func contextBlockRequest() {
        guard let item = contextMenuItem, let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Block \(item.name)?")
        alert.informativeText = String(
            localized: "You will no longer receive messages from this contact, and the chat will be deleted.")
        let block = alert.addButton(withTitle: String(localized: "Block & Delete"))
        block.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.activeStore.blockChat(item.id)
        }
    }

    @objc private func contextTogglePin() {
        guard let item = contextMenuItem else { return }
        store.setPinned(item, !item.isPinned)
    }

    @objc private func contextUnmute() {
        guard let item = contextMenuItem else { return }
        activeStore.setMuted(item, seconds: 0)
    }

    @objc private func contextMuteDuration(_ sender: NSMenuItem) {
        guard let item = contextMenuItem else { return }
        let seconds: Int64? = sender.tag < 0 ? nil : Int64(sender.tag)
        activeStore.setMuted(item, seconds: seconds)
    }

    @objc private func contextMuteUntil() {
        guard let item = contextMenuItem, let window = view.window else { return }
        let picker = NSDatePicker(frame: NSRect(x: 0, y: 0, width: 230, height: 28))
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.minDate = .now
        picker.dateValue = .now.addingTimeInterval(86400)
        let alert = NSAlert()
        alert.messageText = String(localized: "Mute notifications until")
        alert.accessoryView = picker
        alert.addButton(withTitle: String(localized: "Mute"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [list = activeStore] response in
            let seconds = Int64(picker.dateValue.timeIntervalSinceNow.rounded(.up))
            guard response == .alertFirstButtonReturn, seconds > 0 else { return }
            list.setMuted(item, seconds: seconds)
        }
    }

    @objc private func contextClearHistory() {
        guard let item = contextMenuItem, let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete all messages in this chat?")
        alert.informativeText = item.name
        let clear = alert.addButton(withTitle: String(localized: "Clear Messages"))
        clear.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [list = activeStore, weak window] response in
            guard response == .alertFirstButtonReturn else { return }
            Task {
                do { try await list.clearHistory(item.id) } catch {
                    if let window, window.isVisible {
                        NSAlert(error: error).beginSheetModal(for: window, completionHandler: nil)
                    }
                }
            }
        }
    }

    @objc private func contextToggleRead() {
        guard let item = contextMenuItem else { return }
        activeStore.toggleRead(item)
    }

    @objc private func contextToggleArchive() {
        guard let item = contextMenuItem else { return }
        activeStore.setArchived(item.id, !activeStore.archived)
    }

    @objc private func contextDelete() {
        guard let item = contextMenuItem else { return }
        confirmDelete(item)
    }

    private func confirmDelete(_ item: ChatListItem) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete the chat with \(item.name)?")
        alert.informativeText = String(
            localized:
                "The chat and its messages will be deleted from this device, your other devices and the server. This can't be undone."
        )
        let delete = alert.addButton(withTitle: String(localized: "Delete Chat"))
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.activeStore.delete(item.id)
        }
    }
}

/// Table view that delivers Return and Escape cleanly to the sidebar controller.
@MainActor
final class SidebarTableView: NSTableView {
    private(set) var colors = SidebarColors.initial
    private var themeLoop: ObservationLoop?
    var onColors: ((SidebarColors) -> Void)? { didSet { onColors?(colors) } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { reveal?.close(animated: false) }
        themeLoop?.cancel()
        themeLoop = window == nil ? nil : ObservationLoop { [weak self] in self?.updateColors() }
        NotificationCenter.default.removeObserver(self, name: NSColor.systemColorsDidChangeNotification, object: nil)
        if window != nil {
            NotificationCenter.default.addObserver(
                self, selector: #selector(systemColorsChanged), name: NSColor.systemColorsDidChangeNotification, object: nil)
        }
    }

    @objc private func systemColorsChanged() { updateColors() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if window != nil { updateColors() }
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let store = AppearanceStore.shared
        let next = SidebarColors(store.theme(isDark: dark), palette: store.macPalette(isDark: dark))
        guard next != colors else { return }
        colors = next
        onColors?(next)
        enumerateAvailableRowViews { row, _ in (row as? ChatListRowView)?.colors = next }
    }

    var onReturnKey: (() -> Void)?
    var onEscapeKey: (() -> Void)?
    var onTypeToSearch: ((String) -> Bool)?
    var onArrow: ((Int) -> Bool)?
    var reveal: RowRevealController?

    override func keyDown(with event: NSEvent) {
        if event.keyCode != 53 { reveal?.close() }
        switch event.keyCode {
        case 36, 76:  // Return / Enter
            onReturnKey?()
        case 53:  // Escape
            onEscapeKey?()
        case 125, 126:
            if !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
                || onArrow?(event.keyCode == 125 ? 1 : -1) != true
            {
                super.keyDown(with: event)
            }
        default:
            if event.modifierFlags.intersection([.command, .control, .option, .function]).isEmpty, let text = event.characters,
                let first = text.unicodeScalars.first, CharacterSet.alphanumerics.contains(first)
            {
                if onTypeToSearch?(text) != true { super.keyDown(with: event) }
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if reveal?.scrollWheel(event) != true { super.scrollWheel(with: event) }
    }

    override func viewDidHide() {
        super.viewDidHide()
        reveal?.close(animated: false)
    }
}

extension ChatListStore.Connection {
    /// The header title; the shared `title` is a SwiftUI key AppKit can't show.
    var text: String {
        switch self {
        case .waitingForNetwork: String(localized: "Waiting for network…")
        case .connecting: String(localized: "Connecting…")
        case .updating: String(localized: "Updating…")
        }
    }
}
