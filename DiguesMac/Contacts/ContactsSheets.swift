import AppKit
import Chatmail
import UniformTypeIdentifiers

/// Opaque background view for modal sheets so macOS sheet backing never bleeds content from behind.
@MainActor
final class SheetBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

@MainActor
private func flexibleSpacer() -> NSView {
    let view = NSView()
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return view
}

// MARK: - Contacts & New Message Sheet

/// Contacts list and "New Message" composer sheet backed by `ContactsStore`.
@MainActor
final class NewMessageSheetController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let session: CoreSession
    private let accountId: Int
    private let store: ContactsStore
    private var eventToken: UUID?
    private var loop: ObservationLoop?
    private var openTask: Task<Void, Never>?

    var onOpenChat: ((Int) -> Void)?
    var onNewGroup: (() -> Void)?
    var onNewChannel: (() -> Void)?
    var onNewContact: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(session: CoreSession, accountId: Int) {
        self.session = session
        self.accountId = accountId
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
        let root = SheetBackgroundView(frame: NSRect(x: 0, y: 0, width: 420, height: 500))

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.stringValue = String(localized: "New Message")

        let closeButton = NSButton(title: String(localized: "Close"), target: self, action: #selector(closeSheet))
        closeButton.keyEquivalent = "\u{1b}"

        searchField.placeholderString = String(localized: "Search contacts")
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self

        let quickActions = buildQuickActions()

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("contact"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = 52
        tableView.usesAutomaticRowHeights = false
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(openSelectedContact)

        let scroll = OverlayScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .bezelBorder

        emptyLabel.font = MacTypography.body
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        errorLabel.font = MacTypography.body
        errorLabel.textColor = .systemRed
        errorLabel.alignment = .center
        errorLabel.isHidden = true

        let openButton = NSButton(title: String(localized: "Open Chat"), target: self, action: #selector(openSelectedContact))
        openButton.keyEquivalent = "\r"

        let header = NSStackView(views: [titleLabel, NSView(), closeButton])
        header.orientation = .horizontal
        header.alignment = .centerY

        let footer = NSStackView(views: [errorLabel, NSView(), openButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY

        for subview in [header, searchField, quickActions, scroll, footer] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            searchField.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            quickActions.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            quickActions.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            quickActions.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            scroll.topAnchor.constraint(equalTo: quickActions.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),

            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -32),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])

        view = root
        apply()
    }

    private func buildQuickActions() -> NSView {
        let buttons = [
            makeActionButton(String(localized: "New Group"), symbol: "person.2", action: #selector(triggerNewGroup)),
            makeActionButton(String(localized: "New Channel"), symbol: "megaphone", action: #selector(triggerNewChannel)),
            makeActionButton(String(localized: "New Contact"), symbol: "person.badge.plus", action: #selector(triggerNewContact)),
        ]
        let bar = NSStackView(views: buttons)
        bar.orientation = .horizontal
        bar.distribution = .fillEqually
        bar.spacing = 8
        return bar
    }

    private func makeActionButton(_ title: String, symbol: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.bezelStyle = .push
        button.controlSize = .regular
        return button
    }

    private func apply() {
        _ = (store.contacts, store.isLoaded, store.query)
        tableView.reloadData()
        if store.isLoaded, store.contacts.isEmpty {
            emptyLabel.stringValue =
                store.query.isEmpty
                ? String(localized: "No contacts yet. Share your invite QR or add a contact by link.")
                : String(localized: "No contacts match \"\(store.query)\".")
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        store.query = searchField.stringValue
    }

    func numberOfRows(in tableView: NSTableView) -> Int { store.contacts.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell =
            tableView.makeView(withIdentifier: ContactRowCellView.identifier, owner: nil) as? ContactRowCellView
            ?? ContactRowCellView()
        if store.contacts.indices.contains(row) {
            cell.configure(store.contacts[row], checkboxState: nil)
        }
        return cell
    }

    @objc private func openSelectedContact() {
        let row = tableView.selectedRow >= 0 ? tableView.selectedRow : tableView.clickedRow
        guard store.contacts.indices.contains(row) else { return }
        let contact = store.contacts[row]
        openTask?.cancel()
        errorLabel.isHidden = true
        openTask = Task { [weak self] in
            guard let self else { return }
            do {
                let chatId = try await self.store.chatId(for: contact)
                guard !Task.isCancelled else { return }
                let callback = self.onOpenChat
                self.closeSheet()
                callback?(chatId)
            } catch {
                guard !Task.isCancelled else { return }
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
    }

    @objc private func triggerNewGroup() {
        let cb = onNewGroup
        closeSheet()
        cb?()
    }

    @objc private func triggerNewChannel() {
        let cb = onNewChannel
        closeSheet()
        cb?()
    }

    @objc private func triggerNewContact() {
        let cb = onNewContact
        closeSheet()
        cb?()
    }

    @objc private func closeSheet() { presentingViewController?.dismiss(self) }
}

// MARK: - New Group Sheet

/// Creates a new group chat with a name and selected contacts from `ContactsStore`.
@MainActor
final class NewGroupSheetController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate,
    NSTextFieldDelegate
{
    private let session: CoreSession
    private let accountId: Int
    private let store: ContactsStore
    private var eventToken: UUID?
    private var loop: ObservationLoop?
    private var createTask: Task<Void, Never>?

    private var selectedIds: Set<Int> = []
    /// Keeps partial progress on failure so retrying only adds the remaining members.
    private var createdChatId: Int?
    private var addedIds: Set<Int> = []

    var onCreated: ((Int) -> Void)?

    private let nameField = NSTextField()
    private let searchField = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let tableView = NSTableView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let createButton = NSButton()
    private let spinner = NSProgressIndicator()

    init(session: CoreSession, accountId: Int) {
        self.session = session
        self.accountId = accountId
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
        createTask?.cancel()
    }

    override func loadView() {
        let root = SheetBackgroundView(frame: NSRect(x: 0, y: 0, width: 420, height: 500))

        let title = NSTextField(labelWithString: String(localized: "New Group"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)

        nameField.placeholderString = String(localized: "Group Name")
        nameField.delegate = self

        searchField.placeholderString = String(localized: "Search contacts")
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self

        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabelColor

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("member"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = 50
        tableView.usesAutomaticRowHeights = false
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(toggleClickedRow)

        let scroll = OverlayScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .bezelBorder

        errorLabel.font = MacTypography.body
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let cancelButton = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(closeSheet))
        cancelButton.keyEquivalent = "\u{1b}"

        createButton.title = String(localized: "Create")
        createButton.bezelStyle = .push
        createButton.keyEquivalent = "\r"
        createButton.target = self
        createButton.action = #selector(createGroup)

        let buttons = NSStackView(views: [spinner, flexibleSpacer(), cancelButton, createButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        for subview in [title, nameField, searchField, countLabel, scroll, errorLabel, buttons] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            nameField.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            nameField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            nameField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            searchField.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            countLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            countLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            scroll.topAnchor.constraint(equalTo: countLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: errorLabel.topAnchor, constant: -8),

            errorLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            errorLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            errorLabel.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),

            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])

        view = root
        apply()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(nameField)
    }

    private func apply() {
        _ = (store.contacts, store.isLoaded)
        tableView.reloadData()
        updateUI()
    }

    private func updateUI() {
        countLabel.stringValue =
            selectedIds.isEmpty
            ? String(localized: "Select members (optional)")
            : String(localized: "\(selectedIds.count) selected")
        let trimmed = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        createButton.isEnabled = !trimmed.isEmpty && createTask == nil
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as AnyObject? === searchField {
            store.query = searchField.stringValue
        } else {
            updateUI()
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { store.contacts.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell =
            tableView.makeView(withIdentifier: ContactRowCellView.identifier, owner: nil) as? ContactRowCellView
            ?? ContactRowCellView()
        if store.contacts.indices.contains(row) {
            let contact = store.contacts[row]
            cell.configure(contact, checkboxState: selectedIds.contains(contact.id)) { [weak self] checked in
                if checked { self?.selectedIds.insert(contact.id) } else { self?.selectedIds.remove(contact.id) }
                self?.updateUI()
            }
        }
        return cell
    }

    @objc private func toggleClickedRow() {
        let row = tableView.clickedRow
        guard store.contacts.indices.contains(row) else { return }
        let id = store.contacts[row].id
        if selectedIds.contains(id) { selectedIds.remove(id) } else { selectedIds.insert(id) }
        tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        updateUI()
    }

    @objc private func createGroup() {
        let trimmed = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, createTask == nil else { return }
        let memberIds = Array(selectedIds)
        errorLabel.isHidden = true
        spinner.startAnimation(nil)
        createTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.spinner.stopAnimation(nil)
                self.createTask = nil
                self.updateUI()
            }
            do {
                let chatId: Int
                if let existing = self.createdChatId {
                    chatId = existing
                } else {
                    chatId = try await self.session.client.request(
                        "create_group_chat", [self.accountId, trimmed, true], as: Int.self)
                    self.createdChatId = chatId
                }
                for memberId in memberIds where !self.addedIds.contains(memberId) {
                    _ = try await self.session.client.request(
                        "add_contact_to_chat", [self.accountId, chatId, memberId], as: Int?.self)
                    self.addedIds.insert(memberId)
                }
                guard !Task.isCancelled else { return }
                let cb = self.onCreated
                self.closeSheet()
                cb?(chatId)
            } catch {
                guard !Task.isCancelled else { return }
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
        updateUI()
    }

    @objc private func closeSheet() { presentingViewController?.dismiss(self) }
}

// MARK: - New Channel Sheet

/// Creates a new broadcast channel; subscribers join via its invite link.
@MainActor
final class NewChannelSheetController: NSViewController, NSTextFieldDelegate {
    private let client: any CoreClient
    private let accountId: Int
    private var createTask: Task<Void, Never>?

    var onCreated: ((Int) -> Void)?

    private let nameField = NSTextField()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let createButton = NSButton()
    private let spinner = NSProgressIndicator()

    init(client: any CoreClient, accountId: Int) {
        self.client = client
        self.accountId = accountId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { createTask?.cancel() }

    override func loadView() {
        let root = SheetBackgroundView(frame: NSRect(x: 0, y: 0, width: 380, height: 210))

        let title = NSTextField(labelWithString: String(localized: "New Channel"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)

        nameField.placeholderString = String(localized: "Channel Name")
        nameField.delegate = self

        let note = NSTextField(
            wrappingLabelWithString: String(localized: "People join your channel with its invite link. Only you can post."))
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor

        errorLabel.font = MacTypography.body
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(closeSheet))
        cancel.keyEquivalent = "\u{1b}"

        createButton.title = String(localized: "Create")
        createButton.bezelStyle = .push
        createButton.keyEquivalent = "\r"
        createButton.isEnabled = false
        createButton.target = self
        createButton.action = #selector(createChannel)

        let buttons = NSStackView(views: [spinner, flexibleSpacer(), cancel, createButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        let stack = NSStackView(views: [title, nameField, note, errorLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            nameField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(nameField)
    }

    func controlTextDidChange(_ obj: Notification) {
        createButton.isEnabled = !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty && createTask == nil
    }

    @objc private func createChannel() {
        let trimmed = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, createTask == nil else { return }
        errorLabel.isHidden = true
        spinner.startAnimation(nil)
        createButton.isEnabled = false
        createTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.spinner.stopAnimation(nil)
                self.createTask = nil
                self.createButton.isEnabled = !self.nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
            }
            do {
                let chatId = try await self.client.request("create_broadcast", [self.accountId, trimmed], as: Int.self)
                guard !Task.isCancelled else { return }
                let cb = self.onCreated
                self.closeSheet()
                cb?(chatId)
            } catch {
                guard !Task.isCancelled else { return }
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
    }

    @objc private func closeSheet() { presentingViewController?.dismiss(self) }
}

// MARK: - New Contact Sheet (Paste / Scan Camera / QR Image)

/// Adds a contact or joins a group/channel by invite link, camera QR scan, or QR screenshot.
@MainActor
final class NewContactSheetController: NSViewController, NSTextFieldDelegate {
    private let client: any CoreClient
    private let accountId: Int
    private var joinTask: Task<Void, Never>?

    var onJoinedChat: ((Int) -> Void)?
    var onFallbackScanned: ((String) -> Void)?

    private let linkField = NSTextField()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let addButton = NSButton()
    private let spinner = NSProgressIndicator()

    init(client: any CoreClient, accountId: Int) {
        self.client = client
        self.accountId = accountId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { joinTask?.cancel() }

    override func loadView() {
        let root = SheetBackgroundView(frame: NSRect(x: 0, y: 0, width: 420, height: 220))

        let title = NSTextField(labelWithString: String(localized: "New Contact"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)

        linkField.placeholderString = String(localized: "https://i.delta.chat/#…")
        linkField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        linkField.lineBreakMode = .byTruncatingMiddle
        linkField.delegate = self

        let paste = NSButton(title: String(localized: "Paste"), target: self, action: #selector(pasteLink))
        paste.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        paste.imagePosition = .imageLeading

        let scan = NSButton(title: String(localized: "Scan QR Code"), target: self, action: #selector(scanQR))
        scan.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
        scan.imagePosition = .imageLeading

        let pick = NSButton(title: String(localized: "Choose QR Image…"), target: self, action: #selector(chooseQRImage))
        pick.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        pick.imagePosition = .imageLeading

        let sources = NSStackView(views: [paste, scan, pick])
        sources.orientation = .horizontal
        sources.distribution = .fillEqually
        sources.spacing = 8

        let note = NSTextField(
            wrappingLabelWithString: String(
                localized:
                    "Paste a contact's invite link or scan their QR code. The chat is end-to-end encrypted once connected."))
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor

        errorLabel.font = MacTypography.body
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(closeSheet))
        cancel.keyEquivalent = "\u{1b}"

        addButton.title = String(localized: "Add")
        addButton.bezelStyle = .push
        addButton.keyEquivalent = "\r"
        addButton.isEnabled = false
        addButton.target = self
        addButton.action = #selector(addContact)

        let buttons = NSStackView(views: [spinner, flexibleSpacer(), cancel, addButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        let stack = NSStackView(views: [title, linkField, sources, note, errorLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            linkField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            sources.widthAnchor.constraint(equalTo: stack.widthAnchor),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(linkField)
    }

    func controlTextDidChange(_ obj: Notification) { updateButton() }

    private func updateButton() {
        addButton.isEnabled = !linkField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && joinTask == nil
    }

    @objc private func pasteLink() {
        if let value = NSPasteboard.general.string(forType: .string) {
            linkField.stringValue = value
            errorLabel.isHidden = true
            updateButton()
        }
    }

    @objc private func scanQR() {
        errorLabel.isHidden = true
        presentAsSheet(
            QRScannerViewController { [weak self] code in
                self?.linkField.stringValue = code
                self?.updateButton()
            })
    }

    @objc private func chooseQRImage() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { [weak self] in
                let code = await Self.readQR(at: url)
                guard let self else { return }
                if let code {
                    self.linkField.stringValue = code
                    self.errorLabel.isHidden = true
                } else {
                    self.errorLabel.stringValue = String(localized: "No QR code found in that image.")
                    self.errorLabel.isHidden = false
                }
                self.updateButton()
            }
        }
    }

    @concurrent private static func readQR(at url: URL) async -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return QRImage.decode(data)
    }

    @objc private func addContact() {
        let qr = linkField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !qr.isEmpty, joinTask == nil else { return }
        errorLabel.isHidden = true
        spinner.startAnimation(nil)
        joinTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.spinner.stopAnimation(nil)
                self.joinTask = nil
                self.updateButton()
            }
            do {
                let scan = try await self.client.request("check_qr", [self.accountId, qr], as: QRScan.self)
                guard !Task.isCancelled else { return }
                switch scan.kind {
                case "askVerifyContact", "askVerifyGroup", "askJoinBroadcast":
                    let chatId = try await self.client.request("secure_join", [self.accountId, qr], as: Int.self)
                    guard !Task.isCancelled else { return }
                    let cb = self.onJoinedChat
                    self.closeSheet()
                    cb?(chatId)
                case "fprOk", "addr":
                    guard let contactId = scan.contactId else {
                        throw OnboardingError(String(localized: "That isn't a Delta Chat invite link."))
                    }
                    let chatId = try await self.client.request(
                        "create_chat_by_contact_id", [self.accountId, contactId], as: Int.self)
                    guard !Task.isCancelled else { return }
                    let cb = self.onJoinedChat
                    self.closeSheet()
                    cb?(chatId)
                default:
                    if let onFallbackScanned = self.onFallbackScanned {
                        self.closeSheet()
                        onFallbackScanned(qr)
                    } else {
                        throw OnboardingError(String(localized: "That isn't a Delta Chat invite link."))
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
        updateButton()
    }

    @objc private func closeSheet() { presentingViewController?.dismiss(self) }
}

// MARK: - Contact Picker Sheet (Add Member in Peer Info)

/// Picks a contact to add to an existing group chat.
@MainActor
final class ContactPickerSheetController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let store: ContactsStore
    private let excludedIds: Set<Int>
    private var loop: ObservationLoop?
    private let onPick: @MainActor (PeerContact) -> Void

    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    init(client: any CoreClient, accountId: Int, excluding: Set<Int>, onPick: @escaping @MainActor (PeerContact) -> Void) {
        self.excludedIds = excluding
        self.onPick = onPick
        store = ContactsStore(client: client, accountId: accountId)
        super.init(nibName: nil, bundle: nil)
        loop = ObservationLoop { [weak self] in self?.apply() }
        store.reload()
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { loop?.cancel() }

    private var available: [PeerContact] {
        store.contacts.filter { !excludedIds.contains($0.id) }
    }

    override func loadView() {
        let root = SheetBackgroundView(frame: NSRect(x: 0, y: 0, width: 380, height: 420))

        let title = NSTextField(labelWithString: String(localized: "Add Member"))
        title.font = .systemFont(ofSize: 16, weight: .semibold)

        searchField.placeholderString = String(localized: "Search contacts")
        searchField.sendsSearchStringImmediately = true
        searchField.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pick"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = 50
        tableView.usesAutomaticRowHeights = false
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(addSelected)

        let scroll = OverlayScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .bezelBorder

        emptyLabel.font = MacTypography.body
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true

        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(closeSheet))
        cancel.keyEquivalent = "\u{1b}"
        let add = NSButton(title: String(localized: "Add"), target: self, action: #selector(addSelected))
        add.keyEquivalent = "\r"

        let buttons = NSStackView(views: [flexibleSpacer(), cancel, add])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        for subview in [title, searchField, scroll, emptyLabel, buttons] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),

            searchField.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12),

            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -24),

            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])

        view = root
        apply()
    }

    private func apply() {
        _ = (store.contacts, store.isLoaded)
        tableView.reloadData()
        if store.isLoaded, available.isEmpty {
            emptyLabel.stringValue = String(localized: "No other contacts available.")
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        store.query = searchField.stringValue
    }

    func numberOfRows(in tableView: NSTableView) -> Int { available.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell =
            tableView.makeView(withIdentifier: ContactRowCellView.identifier, owner: nil) as? ContactRowCellView
            ?? ContactRowCellView()
        if available.indices.contains(row) {
            cell.configure(available[row], checkboxState: nil)
        }
        return cell
    }

    @objc private func addSelected() {
        let row = tableView.selectedRow >= 0 ? tableView.selectedRow : tableView.clickedRow
        guard available.indices.contains(row) else { return }
        let picked = available[row]
        closeSheet()
        onPick(picked)
    }

    @objc private func closeSheet() { presentingViewController?.dismiss(self) }
}

// MARK: - Shared Contact Row Cell

@MainActor
final class ContactRowCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("ContactRowCell")

    private let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let avatar = AvatarView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var onCheck: ((Bool) -> Void)?
    /// The row's action for assistive technologies, where a list opens a contact on click; the row is then one element.
    var onPress: (() -> Void)? {
        didSet {
            setAccessibilityElement(onPress != nil)
            setAccessibilityRole(onPress == nil ? nil : .cell)
        }
    }

    override func accessibilityLabel() -> String? {
        onPress == nil ? super.accessibilityLabel() : "\(nameLabel.stringValue), \(subtitleLabel.stringValue)"
    }

    override var isFlipped: Bool { true }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        checkbox.target = self
        checkbox.action = #selector(checkToggled)
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        for subview in [checkbox, avatar, nameLabel, subtitleLabel] as [NSView] { addSubview(subview) }
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ contact: PeerContact, checkboxState: Bool?, onCheck: ((Bool) -> Void)? = nil) {
        self.onCheck = onCheck
        if let checkboxState {
            checkbox.isHidden = false
            checkbox.state = checkboxState ? .on : .off
        } else {
            checkbox.isHidden = true
        }
        avatar.show(contact)
        nameLabel.stringValue = contact.displayName
        subtitleLabel.stringValue =
            contact.isBot
            ? String(localized: "bot")
            : (ContactStatus.text(lastSeen: contact.lastSeen) ?? contact.address)
        applyColors()
        needsLayout = true
    }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { applyColors() } }

    private func applyColors() {
        let selected = backgroundStyle == .emphasized
        nameLabel.textColor = selected ? .white : .labelColor
        subtitleLabel.textColor = selected ? .white.withAlphaComponent(0.8) : .secondaryLabelColor
    }

    @objc private func checkToggled() {
        onCheck?(checkbox.state == .on)
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 10
        if !checkbox.isHidden {
            checkbox.frame = CGRect(x: x, y: (bounds.height - 18) / 2, width: 18, height: 18)
            x += 24
        }
        let avatarSize: CGFloat = 34
        avatar.frame = CGRect(x: x, y: (bounds.height - avatarSize) / 2, width: avatarSize, height: avatarSize)
        let textX = x + avatarSize + 10
        let width = max(0, bounds.width - textX - 10)
        nameLabel.frame = CGRect(x: textX, y: 8, width: width, height: 17)
        subtitleLabel.frame = CGRect(x: textX, y: 26, width: width, height: 15)
    }
}
