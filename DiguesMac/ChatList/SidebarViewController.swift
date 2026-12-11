import AppKit
import Chatmail

/// The sidebar card contains the selected list and its floating tab bar.
@MainActor
final class SidebarViewController: NSViewController {
    let settings = SettingsListViewController()
    var onTabChange: ((SidebarTabBar.Tab) -> Void)?
    var selectedTab: SidebarTabBar.Tab { tabBar.selected }
    let chats: ChatListViewController
    var onExpand: (() -> Void)?
    var isCompact = false {
        didSet {
            guard isCompact != oldValue else { return }
            if isCompact { show(.chats) }
            tabBar.isHidden = isCompact
            chats.isCompact = isCompact
        }
    }
    private let session: CoreSession
    private let accountId: Int
    private var contacts: SidebarContactsViewController?
    private let tabBar = SidebarTabBar()
    private let card = NSGlassEffectView()
    private let content = NSView()
    var onOpenChat: ((Int) -> Void)?
    var onNewContact: (() -> Void)?
    var onShowMyQR: (() -> Void)?

    init(chats: ChatListViewController, session: CoreSession, accountId: Int) {
        self.chats = chats
        self.session = session
        self.accountId = accountId
        super.init(nibName: nil, bundle: nil)
        chats.onReveal = { [weak self] in self?.show(.chats) }
        chats.onChatsBadge = { [weak tabBar] count in tabBar?.chatsBadge = count }
        chats.onColors = { [weak self] colors in
            self?.content.layer?.backgroundColor = colors.card.cgColor
            self?.tabBar.tint = colors.tint
            self?.settings.colors = colors
        }
        tabBar.onSelect = { [weak self] in self?.show($0) }
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: MacMetrics.sidebarWidth, height: 700))
        card.cornerRadius = 20
        // A light wash makes the card read lighter than the window behind it in both appearances.
        card.tintColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? .white.withAlphaComponent(0.07) : .white.withAlphaComponent(0.6)
        }
        content.wantsLayer = true
        content.layer?.cornerRadius = 20
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        card.contentView = content
        root.addSubview(card)
        addChild(chats)
        content.addSubview(chats.view)
        content.addSubview(tabBar)
        view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let inset: CGFloat = 8
        card.frame = CGRect(x: inset, y: inset, width: view.bounds.width - inset, height: view.bounds.height - 2 * inset)
        // The glass sizes its content view in its own later layout pass, so content.bounds is still the old size here.
        let bounds = CGRect(origin: .zero, size: card.frame.size)
        chats.view.frame = bounds
        contacts?.view.frame = bounds
        if settings.isViewLoaded { settings.view.frame = bounds }
        let width = min(500, max(0, bounds.width - 40))
        tabBar.frame = CGRect(
            x: floor((bounds.width - width) / 2), y: SidebarTabBar.bottomGap, width: width, height: SidebarTabBar.height)
    }

    func show(_ tab: SidebarTabBar.Tab) {
        if tab != .chats, isCompact { onExpand?() }
        guard tab != selectedTab else { return }
        _ = view
        switch tab {
        case .settings where settings.parent == nil:
            addChild(settings)
            content.addSubview(settings.view, positioned: .below, relativeTo: tabBar)
            settings.view.frame = CGRect(origin: .zero, size: card.frame.size)
        case .contacts where contacts == nil:
            let list = SidebarContactsViewController(session: session, accountId: accountId)
            list.onOpenChat = { [weak self] in self?.onOpenChat?($0) }
            list.onNewContact = { [weak self] in self?.onNewContact?() }
            list.onShowMyQR = { [weak self] in self?.onShowMyQR?() }
            addChild(list)
            content.addSubview(list.view, positioned: .below, relativeTo: tabBar)
            list.view.frame = CGRect(origin: .zero, size: card.frame.size)
            contacts = list
        default: break
        }
        tabBar.selected = tab
        chats.view.isHidden = tab != .chats
        contacts?.view.isHidden = tab != .contacts
        if settings.isViewLoaded { settings.view.isHidden = tab != .settings }
        onTabChange?(tab)
        if tab == .settings { settings.focus() }
    }
}

/// Floating glass capsule with the Contacts, Chats and Settings tabs: 48 tall, 16 above the bottom edge.
@MainActor
final class SidebarTabBar: NSView {
    enum Tab: Int, CaseIterable { case contacts, chats, settings }
    static let height: CGFloat = 48
    static let bottomGap: CGFloat = 16
    /// What a list under the bar keeps free at its bottom.
    static let reservedHeight = height + bottomGap
    private let glass = NSGlassEffectView()
    private let selection = NSView()
    private var buttons: [NSButton] = []
    private let badge = UnreadBadge(style: .tab)
    private var slidesSelection = false
    var selected = Tab.chats {
        didSet {
            guard oldValue != selected else { return }
            slidesSelection = true
            needsLayout = true
        }
    }
    static let showsContactsKey = "showsContactsTab"
    static var showsContacts: Bool { UserDefaults.standard.object(forKey: showsContactsKey) as? Bool ?? true }

    var chatsBadge = 0 {
        didSet {
            badge.count = chatsBadge
            buttons[Tab.chats.rawValue].setAccessibilityValue(
                chatsBadge > 0 ? String(localized: "\(chatsBadge) unread messages") : nil)
            needsLayout = true
        }
    }
    var tint = NSColor.controlAccentColor { didSet { needsLayout = true } }
    var onSelect: ((Tab) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.cornerRadius = Self.height / 2
        let content = NSView()
        glass.contentView = content
        addSubview(glass)
        selection.wantsLayer = true
        content.addSubview(selection)
        let items: [(Tab, String, String)] = [
            (.contacts, "person.crop.circle.fill", String(localized: "Contacts")),
            (.chats, "bubble.left.and.bubble.right.fill", String(localized: "Chats")),
            (.settings, "gearshape.fill", String(localized: "Settings")),
        ]
        for (tab, symbol, title) in items {
            let button = chatButton(symbol, title, target: self, action: #selector(choose(_:)))
            button.tag = tab.rawValue
            button.symbolConfiguration = .init(pointSize: 19, weight: .regular)
            content.addSubview(button)
            buttons.append(button)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        syncContacts()
        badge.setAccessibilityElement(false)
        content.addSubview(badge)
    }

    required init?(coder: NSCoder) { nil }

    // System frameworks (the camera, for one) post this from a background thread.
    @objc nonisolated private func defaultsChanged() {
        Task { @MainActor [weak self] in self?.syncContacts() }
    }

    private func syncContacts() {
        let hidden = !Self.showsContacts
        guard buttons[Tab.contacts.rawValue].isHidden != hidden else { return }
        buttons[Tab.contacts.rawValue].isHidden = hidden
        if hidden, selected == .contacts { onSelect?(.chats) }
        needsLayout = true
    }

    @objc private func choose(_ sender: NSButton) {
        if let tab = Tab(rawValue: sender.tag) { onSelect?(tab) }
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        // Items share the width inside a 4 pt inset; the selected one sits on a capsule of the text colour.
        let inner: CGFloat = 4
        let width = bounds.width - 2 * inner
        let visible = buttons.filter { !$0.isHidden }
        for (index, button) in visible.enumerated() {
            let left = floor(inner + width * CGFloat(index) / CGFloat(visible.count))
            let right = floor(inner + width * CGFloat(index + 1) / CGFloat(visible.count))
            button.frame = CGRect(x: left, y: inner, width: right - left, height: bounds.height - 2 * inner)
            let isSelected = button.tag == selected.rawValue
            button.contentTintColor = isSelected ? tint : .secondaryLabelColor
            if isSelected {
                let animate =
                    slidesSelection && window != nil && !selection.frame.isEmpty
                    && !PowerSaving.reducesMotion
                selection.slideHorizontally(to: button.frame, duration: animate ? 0.22 : 0)
            }
            if button.tag == Tab.chats.rawValue, !badge.isHidden, let icon = button.cell?.imageRect(forBounds: button.bounds) {
                let size = badge.fittingSize
                badge.frame = CGRect(
                    x: button.frame.minX + icon.maxX - 4, y: button.frame.minY + icon.maxY - size.height,
                    width: size.width, height: size.height)
            }
        }
        slidesSelection = false
        selection.layer?.cornerRadius = selection.frame.height / 2
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            selection.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.08).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }
}

/// The Contacts tab: the address book with search; a click opens the chat with that contact on the right.
@MainActor
final class SidebarContactsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSSearchFieldDelegate
{
    private let session: CoreSession
    private let store: ContactsStore
    private var eventToken: UUID?
    private var loop: ObservationLoop?
    private var openTask: Task<Void, Never>?
    private let addButton = NSButton()
    private let qrButton = NSButton()
    private lazy var header = SidebarHeader(trailing: [qrButton, addButton])
    private let table = NSTableView()
    private let scroll = OverlayScrollView()
    private let empty = NSTextField(wrappingLabelWithString: "")
    var onOpenChat: ((Int) -> Void)?
    var onNewContact: (() -> Void)?
    var onShowMyQR: (() -> Void)?

    init(session: CoreSession, accountId: Int) {
        self.session = session
        store = ContactsStore(client: session.client, accountId: accountId)
        super.init(nibName: nil, bundle: nil)
        eventToken = session.macEvents.register { [weak self] in self?.store.handle($0) }
        loop = ObservationLoop { [weak self] in self?.apply() }
        store.reload()
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        if let eventToken { session.macEvents.unregister(eventToken) }
        loop?.cancel()
        openTask?.cancel()
    }

    override func loadView() {
        header.title.stringValue = String(localized: "Contacts")
        header.placeholder = String(localized: "Search contacts")
        header.search.delegate = self
        header.search.setAccessibilityLabel(String(localized: "Search contacts"))
        addButton.image = NSImage(
            systemSymbolName: "person.badge.plus", accessibilityDescription: String(localized: "New Contact"))
        addButton.toolTip = String(localized: "New Contact")
        addButton.target = self
        addButton.action = #selector(newContact)
        qrButton.image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: String(localized: "My Invite QR"))
        qrButton.toolTip = String(localized: "My Invite QR")
        qrButton.target = self
        qrButton.action = #selector(showMyQR)
        for button in [addButton, qrButton] { button.contentTintColor = .controlAccentColor }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("contact"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 52
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(openClicked)
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.bottom = SidebarTabBar.reservedHeight
        empty.font = MacTypography.body
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        empty.isHidden = true

        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: MacMetrics.sidebarWidth, height: 700))
        for child in [header, scroll, empty] { root.addSubview(child) }
        view = root
        apply()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: SidebarHeader.height)
        scroll.frame = CGRect(x: 0, y: SidebarHeader.height, width: bounds.width, height: bounds.height - SidebarHeader.height)
        let text = empty.sizeThatFits(NSSize(width: bounds.width - 48, height: .greatestFiniteMagnitude))
        empty.frame = CGRect(x: 24, y: floor(scroll.frame.midY - text.height / 2), width: bounds.width - 48, height: text.height)
    }

    private func apply() {
        _ = (store.contacts, store.isLoaded, store.query)
        guard isViewLoaded else { return }
        table.reloadData()
        empty.isHidden = !(store.isLoaded && store.contacts.isEmpty)
        empty.stringValue =
            store.query.isEmpty
            ? String(localized: "No contacts yet. Share your invite QR or add a contact by link.")
            : String(localized: "No contacts match \"\(store.query)\".")
        view.needsLayout = true
    }

    func controlTextDidChange(_ obj: Notification) { store.query = header.search.stringValue }

    func numberOfRows(in tableView: NSTableView) -> Int { store.contacts.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell =
            tableView.makeView(withIdentifier: ContactRowCellView.identifier, owner: nil) as? ContactRowCellView
            ?? ContactRowCellView()
        guard store.contacts.indices.contains(row) else { return nil }
        let contact = store.contacts[row]
        cell.configure(contact, checkboxState: nil)
        cell.onPress = { [weak self] in self?.open(contact) }
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView = ChatListRowView()
        rowView.isSearchResult = true
        return rowView
    }

    @objc private func openClicked() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard store.contacts.indices.contains(row) else { return }
        open(store.contacts[row])
    }

    private func open(_ contact: PeerContact) {
        openTask?.cancel()
        openTask = Task { [weak self] in
            guard let self else { return }
            do {
                let chatId = try await store.chatId(for: contact)
                guard !Task.isCancelled else { return }
                onOpenChat?(chatId)
            } catch {
                guard !Task.isCancelled, let window = view.window else { return }
                let alert = NSAlert()
                alert.messageText = error.localizedDescription
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    @objc private func newContact() { onNewContact?() }
    @objc private func showMyQR() { onShowMyQR?() }
}
