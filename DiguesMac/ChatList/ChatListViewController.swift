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
        case header(title: String, onClear: (() -> Void)?)
        case recent(ChatListItem, subtitle: String?)
        case chat(ChatListItem)
        case contact(PeerContact)
        case message(ChatListSearch.Hit)
        case loadMore
        case retry(String, () -> Void)

        enum Target: Equatable { case chat(Int), contact(Int), message(Int) }

        var target: Target? {
            switch self {
            case .recent(let item, _), .chat(let item): .chat(item.id)
            case .contact(let person): .contact(person.id)
            case .message(let hit): .message(hit.id)
            case .header, .loadMore, .retry: nil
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

    private var mode: Mode = .main
    /// Rows currently rendered in main or archived mode; differs from active store only inside `applyRows`.
    private var rows: [ChatListStore.Row] = []
    /// Rows currently rendered in search mode.
    private var searchRows: [SearchRow] = []
    private var renderedQuery: String?
    private var loadedHandlers: [@MainActor () -> Void] = []
    private(set) var selectedChatId: Int?
    private var suppressSelectionNotification = false

    /// Called when the user selects a chat row; the split view opens it in the chat pane.
    var onOpenChat: ((ChatListItem) -> Void)?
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

    // Header: "Chats" with compose, or "Archived Chats" with back and mark-all-read; search under it in the main list.
    private let composeButton = NSButton()
    private let backButton = NSButton()
    private let archiveReadAllButton = NSButton()
    private lazy var header = SidebarHeader(back: backButton, trailing: [archiveReadAllButton, composeButton])
    private var searchField: NSSearchField { header.search }
    private var headerHeight: NSLayoutConstraint?

    // Main table & empty/error states
    private let tableView = SidebarTableView()
    private let scrollView = OverlayScrollView()
    private let emptyContainer = NSStackView()
    private let emptyIcon = NSImageView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let emptyActionButton = NSButton()

    // Context menu state
    private let rowMenu = NSMenu()
    private var contextMenuItem: ChatListItem?
    private var contextMenuArchiveUnread: Int?

    init(session: CoreSession, accountId: Int) {
        self.session = session
        self.accountId = accountId
        store = ChatListStore(client: session.client, accountId: accountId)
        contactsStore = ContactsStore(client: session.client, accountId: accountId)
        search = ChatListSearch(client: session.client, accountId: accountId)
        super.init(nibName: nil, bundle: nil)
        // Registered before the first load, so no change falls between the load and the subscription.
        eventToken = session.events.register { [weak self] event in
            guard let self else { return }
            self.store.handle(event)
            self.archivedStore?.handle(event)
            if self.mode == .search { self.search.handle(event) }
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
        if let eventToken { session.events.unregister(eventToken) }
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
        buildEmptyState()

        for subview in [header, scrollView, emptyContainer] as [NSView] {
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
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableClicked)
        tableView.onReturnKey = { [weak self] in self?.activateSelectedRow() }
        tableView.onEscapeKey = { [weak self] in self?.handleEscapeKey() }

        rowMenu.delegate = self
        tableView.menu = rowMenu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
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

    override func viewWillAppear() {
        super.viewWillAppear()
        // The window would start in the search field and hide its placeholder; the list takes the keys instead.
        view.window?.initialFirstResponder = tableView
        if view.window?.firstResponder === searchField.currentEditor() { view.window?.makeFirstResponder(tableView) }
    }

    // MARK: Public navigation & actions

    func focusSearch() {
        onReveal?()
        if mode == .archived { exitArchivedMode() }
        enterSearchMode()
        view.window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    func exitSearch() {
        guard mode == .search || !searchField.stringValue.isEmpty else { return }
        searchTask?.cancel()
        searchTask = nil
        searchField.stringValue = ""
        search.query = ""
        mode = .main
        rows = store.rows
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
        header.placeholder = store.connection?.text ?? String(localized: "Search (⌘K)")
    }

    private func applyUnread() {
        let unread = store.unread
        onUnreadChanged?(unread)
    }

    private func applyMainRows() {
        let new = store.rows
        guard mode == .main else { return }
        applyStoreRows(new)
    }

    private func applyArchivedRows() {
        guard let archivedStore else { return }
        let new = archivedStore.rows
        archiveReadAllButton.isHidden = mode != .archived || archivedStore.unread == 0
        header.needsLayout = true
        guard mode == .archived else { return }
        applyStoreRows(new)
    }

    private func applyStoreRows(_ new: [ChatListStore.Row]) {
        let old = rows
        guard new != old else {
            updateEmptyState()
            return
        }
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
        switch row {
        case .archive:
            rowView.separatorX = nil
        case .chat(let item):
            let nextIsPinned = index + 1 < rows.count && rows[index + 1].chat?.isPinned == true
            let lastPinned = item.isPinned && !nextIsPinned && index + 1 < rows.count
            rowView.separatorX = lastPinned ? 0 : MacMetrics.chatListInset * 2 + MacMetrics.chatListAvatar
        }
    }

    private func configure(_ cell: NSView?, _ row: ChatListStore.Row) {
        switch row {
        case .chat(let item): (cell as? ChatListCellView)?.configure(item)
        case .archive(let unread, _): (cell as? ArchiveLinkCellView)?.configure(unread: unread)
        }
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
        searchField.isHidden = isArchived
        composeButton.isHidden = isArchived
        backButton.isHidden = !isArchived
        header.title.stringValue = isArchived ? String(localized: "Archived Chats") : String(localized: "Chats")
        archiveReadAllButton.isHidden = !isArchived || (archivedStore?.unread ?? 0) == 0
        headerHeight?.constant = header.preferredHeight
        header.needsLayout = true
        applyConnection()
    }

    private func enterArchivedMode() {
        if archivedStore == nil {
            let archive = ChatListStore(client: session.client, accountId: accountId, archived: true)
            archivedStore = archive
            archivedLoop = ObservationLoop { [weak self] in self?.applyArchivedRows() }
        }
        mode = .archived
        rows = archivedStore?.rows ?? []
        updateHeaderMode()
        tableView.reloadData()
        restoreSelection(notify: false)
        updateEmptyState()
        archivedStore?.reload()
    }

    @objc private func exitArchivedMode() {
        guard mode == .archived else { return }
        mode = .main
        rows = store.rows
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
        mode = .search
        updateHeaderMode()
        if search.term.isEmpty {
            Task { [weak self] in await self?.search.loadRecentItems() }
        } else if search.finished {
            search.restart()
        }
        rebuildSearchRows()
    }

    private func applySearchState() {
        // Observe every search property we render so live updates refresh the table.
        _ = (
            search.revision, search.chats?.count, search.contacts.count, search.hits.count,
            search.finished, search.failure, search.pageFailure, search.remaining.count, search.recentIDs
        )
        guard mode == .search else { return }
        rebuildSearchRows()
    }

    private func rebuildSearchRows() {
        var next: [SearchRow] = []
        let term = search.term
        if term.isEmpty {
            let recents = search.recents(in: store)
            if !recents.isEmpty {
                next.append(.header(title: String(localized: "Recent"), onClear: { [weak self] in self?.search.clearRecent() }))
                for item in recents {
                    next.append(.recent(item, subtitle: search.recentSubtitle(item)))
                }
            } else if !store.searchSuggestions.isEmpty {
                next.append(.header(title: String(localized: "Chats"), onClear: nil))
                for item in store.searchSuggestions {
                    next.append(.chat(item))
                }
            }
        } else {
            let matchedChats =
                search.chats ?? store.rows.compactMap(\.chat).filter { $0.name.localizedStandardContains(term) }
            if !matchedChats.isEmpty || !search.contacts.isEmpty {
                next.append(.header(title: String(localized: "Chats and Contacts"), onClear: nil))
                for item in matchedChats { next.append(.chat(item)) }
                for contact in search.contacts { next.append(.contact(contact)) }
            }
            let showsMessages = search.chats != nil || search.finished
            if showsMessages, !search.hits.isEmpty || !search.remaining.isEmpty {
                next.append(.header(title: String(localized: "Messages"), onClear: nil))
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
        guard !search.term.isEmpty else {
            Task { [weak self] in await self?.search.loadRecentItems() }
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
        switch mode {
        case .main:
            if !store.isLoaded, let error = store.error, rows.isEmpty {
                showEmpty(
                    symbol: "exclamationmark.triangle",
                    message: error,
                    actionTitle: String(localized: "Retry"))
            } else if store.isLoaded, rows.isEmpty {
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
                    message: String(localized: "Search chats, contacts, and messages"),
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
            exitSearch()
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
            if rows.indices.contains(row), case .archive = rows[row] { return ArchiveLinkCellView.height }
            return MacMetrics.chatListRowHeight
        }
        guard searchRows.indices.contains(row) else { return MacMetrics.chatListRowHeight }
        switch searchRows[row] {
        case .header: return 28
        case .recent, .chat, .contact: return 54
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
        if case .archive = rows[row] {
            let cell =
                tableView.makeView(withIdentifier: ArchiveLinkCellView.identifier, owner: nil) as? ArchiveLinkCellView
                ?? ArchiveLinkCellView()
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
        case .header(let title, let onClear):
            let cell =
                tableView.makeView(withIdentifier: SearchSectionHeaderView.identifier, owner: nil)
                as? SearchSectionHeaderView ?? SearchSectionHeaderView()
            cell.configure(title: title, onClear: onClear)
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
        if mode != .search { configureRowChrome(rowView, at: row) }
        return rowView
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !suppressSelectionNotification else { return }
        let row = tableView.selectedRow
        if mode == .search { return }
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
        let row = tableView.selectedRow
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

    private func handleEscapeKey() {
        if mode == .search {
            exitSearch()
        } else if mode == .archived {
            exitArchivedMode()
        }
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
        case .header:
            break
        }
    }

    // MARK: Context Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        populateRowMenu(menu, at: row)
    }

    private func populateRowMenu(_ menu: NSMenu, at row: Int) {
        menu.removeAllItems()
        contextMenuItem = nil
        contextMenuArchiveUnread = nil
        guard mode != .search else { return }
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .archive(let unread, _):
            contextMenuArchiveUnread = unread
            addMenuItem(
                to: menu, title: String(localized: "Open Archived Chats"), symbol: "archivebox",
                action: #selector(contextOpenArchive))
            let markRead = addMenuItem(
                to: menu, title: String(localized: "Mark All as Read"), symbol: "checkmark.message",
                action: #selector(contextMarkArchiveRead))
            markRead.isEnabled = unread > 0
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
            if item.isMuted {
                addMenuItem(
                    to: menu, title: String(localized: "Unmute"), symbol: "speaker.wave.2",
                    action: #selector(contextUnmute))
            } else {
                let muteParent = NSMenuItem(title: String(localized: "Mute"), action: nil, keyEquivalent: "")
                muteParent.image = NSImage(systemSymbolName: "speaker.slash", accessibilityDescription: nil)
                let submenu = NSMenu(title: String(localized: "Mute"))
                addMuteOption(to: submenu, title: String(localized: "Mute for 1 Hour"), tag: 3600)
                addMuteOption(to: submenu, title: String(localized: "Mute for 8 Hours"), tag: 8 * 3600)
                addMuteOption(to: submenu, title: String(localized: "Mute for 2 Days"), tag: 2 * 86400)
                addMuteOption(to: submenu, title: String(localized: "Mute for 1 Week"), tag: 7 * 86400)
                submenu.addItem(.separator())
                addMuteOption(to: submenu, title: String(localized: "Mute Forever"), tag: -1)
                muteParent.submenu = submenu
                menu.addItem(muteParent)
            }
            let unread = item.freshMessageCounter > 0
            addMenuItem(
                to: menu,
                title: unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread"),
                symbol: unread ? "checkmark.message" : "message.badge",
                action: #selector(contextToggleRead))
            addMenuItem(
                to: menu,
                title: activeStore.archived ? String(localized: "Unarchive") : String(localized: "Archive"),
                symbol: "archivebox",
                action: #selector(contextToggleArchive))
            menu.addItem(.separator())
            addMenuItem(to: menu, title: String(localized: "Delete Chat…"), symbol: "trash", action: #selector(contextDelete))
        }
    }

    @discardableResult
    private func addMenuItem(to menu: NSMenu, title: String, symbol: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        menu.addItem(item)
        return item
    }

    private func addMuteOption(to menu: NSMenu, title: String, tag: Int) {
        let item = NSMenuItem(title: title, action: #selector(contextMuteDuration(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        menu.addItem(item)
    }

    @objc private func contextOpenArchive() { enterArchivedMode() }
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
private final class SidebarTableView: NSTableView {
    private(set) var colors = SidebarColors.initial
    private var themeLoop: ObservationLoop?
    var onColors: ((SidebarColors) -> Void)? { didSet { onColors?(colors) } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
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

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76:  // Return / Enter
            onReturnKey?()
        case 53:  // Escape
            onEscapeKey?()
        default:
            super.keyDown(with: event)
        }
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
