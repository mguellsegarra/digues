import AppKit
import Chatmail
import Sparkle
import UniformTypeIdentifiers

// MARK: - Relays Settings Tab

@MainActor
final class RelaysSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let model: AppModel
    private var phaseLoop: ObservationLoop?
    private var storeLoop: ObservationLoop?
    private var store: RelaysStore?
    private var boundAccountId: Int?

    private var events: EventDispatcher?
    private var eventToken: UUID?

    private let activeTable = NSTableView()
    private let removeButton = NSButton()
    private let customField = NSTextField()
    private let addCustomButton = NSButton()
    private let discoverButton = NSButton()
    private let candidatesTable = NSTableView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 540, height: 460)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        phaseLoop?.cancel()
        storeLoop?.cancel()
        if let eventToken { events?.unregister(eventToken) }
    }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))

        let currentHeading = NSTextField(labelWithString: String(localized: "Active Relays"))
        currentHeading.font = .systemFont(ofSize: 13, weight: .semibold)

        configureTable(activeTable, identifier: "activeRelay", rowHeight: 44)
        let activeScroll = OverlayScrollView()
        activeScroll.documentView = activeTable
        activeScroll.hasVerticalScroller = true
        activeScroll.borderType = .bezelBorder
        activeScroll.translatesAutoresizingMaskIntoConstraints = false
        activeScroll.heightAnchor.constraint(equalToConstant: 96).isActive = true

        removeButton.title = String(localized: "Remove Selected…")
        removeButton.bezelStyle = .push
        removeButton.isEnabled = false
        removeButton.target = self
        removeButton.action = #selector(removeSelectedRelay)

        let activeFooter = NSTextField(
            labelWithString: String(localized: "Your profile receives messages on each of these addresses."))
        activeFooter.font = .systemFont(ofSize: 11)
        activeFooter.textColor = .secondaryLabelColor

        let activeBar = NSStackView(views: [activeFooter, NSView(), removeButton])
        activeBar.orientation = .horizontal
        activeBar.alignment = .centerY

        let divider = NSBox()
        divider.boxType = .separator

        let addHeading = NSTextField(labelWithString: String(localized: "Add Relay"))
        addHeading.font = .systemFont(ofSize: 13, weight: .semibold)

        customField.placeholderString = String(localized: "Custom server name")
        customField.delegate = self

        addCustomButton.title = String(localized: "Add…")
        addCustomButton.bezelStyle = .push
        addCustomButton.isEnabled = false
        addCustomButton.target = self
        addCustomButton.action = #selector(addCustomRelay)

        discoverButton.title = String(localized: "Discover from Contacts")
        discoverButton.bezelStyle = .push
        discoverButton.target = self
        discoverButton.action = #selector(discoverRelays)

        let customRow = NSStackView(views: [customField, addCustomButton, discoverButton])
        customRow.orientation = .horizontal
        customRow.alignment = .centerY
        customRow.spacing = 8

        configureTable(candidatesTable, identifier: "candidateRelay", rowHeight: 38)
        candidatesTable.doubleAction = #selector(addClickedCandidate)
        candidatesTable.target = self
        let candScroll = OverlayScrollView()
        candScroll.documentView = candidatesTable
        candScroll.hasVerticalScroller = true
        candScroll.borderType = .bezelBorder

        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        let stack = NSStackView(views: [
            currentHeading, activeScroll, activeBar, divider, addHeading, customRow, candScroll, errorLabel,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            activeScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            activeBar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            customRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            candScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            candScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
        phaseLoop = ObservationLoop { [weak self] in self?.bindStoreIfNeeded() }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        bindStoreIfNeeded()
        Task { [weak self] in await self?.store?.reload() }
    }

    private func configureTable(_ table: NSTableView, identifier: String, rowHeight: CGFloat) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = rowHeight
        table.usesAutomaticRowHeights = false
        table.dataSource = self
        table.delegate = self
    }

    private var activeAccountId: Int? {
        if case .ready(let accountId) = model.phase { accountId } else { nil }
    }

    private func bindStoreIfNeeded() {
        let id = activeAccountId
        guard id != boundAccountId else { return }
        storeLoop?.cancel()
        storeLoop = nil
        if let eventToken { events?.unregister(eventToken) }
        events = model.session?.macEvents
        eventToken = nil
        boundAccountId = id
        guard let id, let client = model.client else {
            store = nil
            applyStore()
            return
        }
        let next = RelaysStore(client: client, accountId: id)
        eventToken = events?.register { [weak next] event in
            if (event.contextId == id && event.kind == .connectivityChanged) || event.kind == .overflow {
                Task { await next?.reload() }
            }
        }
        store = next
        storeLoop = ObservationLoop { [weak self] in self?.applyStore() }
        Task { await next.reload() }
    }

    private func applyStore() {
        _ = (store?.transports, store?.statuses, store?.discovered, store?.discovery, store?.busyDomain, store?.error)
        activeTable.reloadData()
        candidatesTable.reloadData()
        discoverButton.title = store?.discovery.title ?? String(localized: "Discover from Contacts")
        discoverButton.isEnabled = store != nil && store?.discovery == .idle
        updateCustomButton()
        updateRemoveButton()
        if let err = store?.error, !err.isEmpty {
            errorLabel.stringValue = err
            errorLabel.isHidden = false
        } else {
            errorLabel.isHidden = true
        }
    }

    private var trimmedDomain: String { customField.stringValue.trimmingCharacters(in: .whitespaces).lowercased() }

    private func updateCustomButton() {
        addCustomButton.isEnabled = store != nil && !trimmedDomain.isEmpty && store?.busyDomain == nil
    }

    private func updateRemoveButton() {
        let hasSelection = activeTable.selectedRow >= 0 && activeTable.selectedRow < (store?.transports?.count ?? 0)
        removeButton.isEnabled = (store?.canRemoveTransport ?? false) && hasSelection
    }

    func controlTextDidChange(_ obj: Notification) { updateCustomButton() }

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === activeTable { return store?.transports?.count ?? 0 }
        return store?.candidates.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === activeTable {
            let addresses = store?.transports ?? []
            guard addresses.indices.contains(row) else { return nil }
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: addresses[row])
            label.font = MacTypography.body
            label.lineBreakMode = .byTruncatingMiddle
            let status = store?.statuses[addresses[row]]
            let detail = NSTextField(labelWithString: status?.detail ?? "")
            detail.font = .preferredFont(forTextStyle: .caption1)
            detail.textColor = .secondaryLabelColor
            detail.isHidden = detail.stringValue.isEmpty
            let labels = NSStackView(views: [label, detail])
            labels.orientation = .vertical
            labels.alignment = .leading
            labels.spacing = 2
            labels.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(labels)
            NSLayoutConstraint.activate([
                labels.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                labels.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
        let candidates = store?.candidates ?? []
        guard candidates.indices.contains(row) else { return nil }
        let candidate = candidates[row]
        let cell = NSTableCellView()
        let domain = NSTextField(labelWithString: candidate.domain)
        domain.font = .systemFont(ofSize: 13, weight: .medium)
        let note = NSTextField(labelWithString: candidate.note)
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [domain, note])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        let trailing: NSView
        if store?.busyDomain == candidate.domain {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            trailing = spinner
        } else {
            let button = CandidateAddButton(domain: candidate.domain) { [weak self] domain in
                self?.confirmAddRelay(domain)
            }
            button.isEnabled = store?.busyDomain == nil
            trailing = button
        }
        trailing.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(labels)
        cell.addSubview(trailing)
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -8),
            trailing.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            trailing.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if notification.object as AnyObject? === activeTable { updateRemoveButton() }
    }

    @objc private func addCustomRelay() {
        let domain = trimmedDomain
        guard !domain.isEmpty else { return }
        confirmAddRelay(domain)
    }

    @objc private func addClickedCandidate() {
        let row = candidatesTable.clickedRow
        guard let candidates = store?.candidates, candidates.indices.contains(row) else { return }
        confirmAddRelay(candidates[row].domain)
    }

    @objc private func discoverRelays() {
        Task { [weak self] in await self?.store?.discover() }
    }

    @objc private func removeSelectedRelay() {
        guard let transports = store?.transports, transports.indices.contains(activeTable.selectedRow),
            let window = view.window
        else { return }
        let address = transports[activeTable.selectedRow]
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Remove Relay")
        alert.informativeText = String(
            localized: "Remove \(address)? This profile will no longer receive messages on this address.")
        let remove = alert.addButton(withTitle: String(localized: "Remove"))
        remove.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { [weak self] in await self?.store?.remove(address) }
        }
    }

    private func confirmAddRelay(_ domain: String) {
        guard let window = view.window, store?.busyDomain == nil else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Add Relay")
        alert.informativeText = String(
            localized: "Add \(domain) as a relay for this profile? Contacts will reach you through it too.")
        alert.addButton(withTitle: String(localized: "Add Relay"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            Task { [weak self] in
                guard let self, let store = self.store else { return }
                if await store.add(domain), domain == self.trimmedDomain {
                    self.customField.stringValue = ""
                    self.updateCustomButton()
                }
            }
        }
    }
}

@MainActor
private final class CandidateAddButton: NSButton {
    private let domain: String
    private let handler: @MainActor (String) -> Void

    init(domain: String, handler: @escaping @MainActor (String) -> Void) {
        self.domain = domain
        self.handler = handler
        super.init(frame: .zero)
        title = String(localized: "Add")
        bezelStyle = .push
        controlSize = .small
        target = self
        action = #selector(pressed)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func pressed() { handler(domain) }
}

// MARK: - Profiles Settings Tab

@MainActor
final class ProfilesSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let model: AppModel
    private var phaseLoop: ObservationLoop?
    private var loadTask: Task<Void, Never>?
    private var profiles: [AppModel.ProfileSummary] = []

    private let tableView = NSTableView()
    private let addButton = NSButton()
    private let switchButton = NSButton()
    private let deleteButton = NSButton()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 540, height: 360)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        phaseLoop?.cancel()
        loadTask?.cancel()
    }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("profile"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = 52
        tableView.usesAutomaticRowHeights = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(switchSelectedProfile)

        let scroll = OverlayScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        addButton.title = String(localized: "Add Profile…")
        addButton.bezelStyle = .push
        addButton.target = self
        addButton.action = #selector(addProfileTapped)

        switchButton.title = String(localized: "Switch")
        switchButton.bezelStyle = .push
        switchButton.isEnabled = false
        switchButton.target = self
        switchButton.action = #selector(switchSelectedProfile)

        deleteButton.title = String(localized: "Delete…")
        deleteButton.bezelStyle = .push
        deleteButton.isEnabled = false
        deleteButton.target = self
        deleteButton.action = #selector(deleteSelectedProfile)

        let buttons = NSStackView(views: [addButton, NSView(), deleteButton, switchButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        for child in [scroll, errorLabel, buttons] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            scroll.bottomAnchor.constraint(equalTo: errorLabel.topAnchor, constant: -8),

            errorLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            errorLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            errorLabel.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),

            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
        ])

        view = root
        phaseLoop = ObservationLoop { [weak self] in
            _ = self?.model.phase
            self?.reloadProfiles()
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reloadProfiles()
    }

    private func reloadProfiles() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let list = try await self.model.listProfiles()
                guard !Task.isCancelled else { return }
                self.profiles = list
                self.tableView.reloadData()
                self.updateButtons()
            } catch {
                guard !Task.isCancelled else { return }
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
    }

    private var selectedProfile: AppModel.ProfileSummary? {
        let row = tableView.selectedRow
        return profiles.indices.contains(row) ? profiles[row] : nil
    }

    private func updateButtons() {
        addButton.isEnabled = model.client != nil && !model.isSettingUp
        if let selected = selectedProfile {
            switchButton.isEnabled = !selected.isActive
            deleteButton.isEnabled = true
        } else {
            switchButton.isEnabled = false
            deleteButton.isEnabled = false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { profiles.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard profiles.indices.contains(row) else { return nil }
        let profile = profiles[row]
        let cell = NSTableCellView()

        let avatar = AvatarView()
        avatar.showProfile(
            id: profile.id, name: profile.displayName, coreColor: profile.color, picture: profile.profileImage)
        avatar.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: profile.displayName)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail

        let address = NSTextField(
            labelWithString: profile.address.isEmpty ? String(localized: "Offline profile") : profile.address)
        address.font = .systemFont(ofSize: 11)
        address.textColor = .secondaryLabelColor
        address.lineBreakMode = .byTruncatingMiddle

        let labels = NSStackView(views: [name, address])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(avatar)
        cell.addSubview(labels)

        var constraints = [
            avatar.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            avatar.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 36),
            avatar.heightAnchor.constraint(equalToConstant: 36),
            labels.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ]

        if profile.isActive {
            let active = NSTextField(labelWithString: String(localized: "Active"))
            active.font = .systemFont(ofSize: 11, weight: .semibold)
            active.textColor = .controlAccentColor
            active.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(active)
            constraints += [
                active.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
                active.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                labels.trailingAnchor.constraint(lessThanOrEqualTo: active.leadingAnchor, constant: -8),
            ]
        } else {
            constraints.append(labels.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -12))
        }
        NSLayoutConstraint.activate(constraints)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    @objc private func addProfileTapped() {
        (parent as? SettingsDetailViewController)?.push(
            AddProfileViewController(model: model), title: String(localized: "Add Profile"))
    }

    @objc private func switchSelectedProfile() {
        guard let profile = selectedProfile, !profile.isActive else { return }
        errorLabel.isHidden = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.model.switchAccount(to: profile.id)
                self.reloadProfiles()
            } catch {
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
    }

    @objc private func deleteSelectedProfile() {
        guard let profile = selectedProfile, let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Delete profile \"\(profile.displayName)\"?")
        alert.informativeText =
            !profile.address.isEmpty && ICloudProfile.isSaved(profile.address)
            ? String(
                localized:
                    "All messages and keys stored for this profile on this Mac will be permanently removed. Its copy in iCloud Keychain is removed too, on all your devices."
            )
            : String(localized: "All messages and keys stored for this profile on this Mac will be permanently removed.")
        let delete = alert.addButton(withTitle: String(localized: "Delete Profile"))
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.errorLabel.isHidden = true
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.model.deleteAccount(profile.id)
                    self.reloadProfiles()
                } catch {
                    self.errorLabel.stringValue = error.localizedDescription
                    self.errorLabel.isHidden = false
                }
            }
        }
    }
}

/// Creates a profile on a relay or links an existing device.
@MainActor
private final class AddProfileViewController: NSViewController, NSTextFieldDelegate {
    private let model: AppModel
    private var task: Task<Void, Never>?

    private let modeControl = NSSegmentedControl(
        labels: [String(localized: "Create Profile"), String(localized: "Link Existing Device")],
        trackingMode: .selectOne, target: nil, action: nil)
    private let createPane = NSStackView()
    private let linkPane = NSStackView()
    private let nameField = NSTextField()
    private let relayPopUp = NSPopUpButton()
    private let codeField = NSTextField()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let actionButton = NSButton()

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 400, height: 270)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { task?.cancel() }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))

        modeControl.selectedSegment = 0
        modeControl.target = self
        modeControl.action = #selector(modeChanged)

        nameField.placeholderString = String(localized: "Name")
        nameField.delegate = self
        relayPopUp.addItems(withTitles: ChatmailRelay.all.map(\.domain))

        createPane.orientation = .vertical
        createPane.alignment = .leading
        createPane.spacing = 10
        createPane.addArrangedSubview(nameField)
        createPane.addArrangedSubview(relayPopUp)

        codeField.placeholderString = String(localized: "DCBACKUP…")
        codeField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        codeField.delegate = self

        let scan = NSButton(title: String(localized: "Scan QR Code"), target: self, action: #selector(scanQR))
        let pick = NSButton(title: String(localized: "Choose QR Image…"), target: self, action: #selector(chooseQRImage))
        let sources = NSStackView(views: [scan, pick])
        sources.distribution = .fillEqually
        sources.spacing = 8

        linkPane.orientation = .vertical
        linkPane.alignment = .leading
        linkPane.spacing = 10
        linkPane.addArrangedSubview(codeField)
        linkPane.addArrangedSubview(sources)
        linkPane.isHidden = true

        errorLabel.font = MacTypography.body
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        actionButton.title = String(localized: "Create")
        actionButton.bezelStyle = .push
        actionButton.keyEquivalent = "\r"
        actionButton.target = self
        actionButton.action = #selector(submit)

        let buttons = NSStackView(views: [spinner, NSView(), actionButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8

        let stack = NSStackView(views: [modeControl, createPane, linkPane, errorLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            modeControl.widthAnchor.constraint(equalTo: stack.widthAnchor),
            createPane.widthAnchor.constraint(equalTo: stack.widthAnchor),
            nameField.widthAnchor.constraint(equalTo: createPane.widthAnchor),
            relayPopUp.widthAnchor.constraint(equalTo: createPane.widthAnchor),
            linkPane.widthAnchor.constraint(equalTo: stack.widthAnchor),
            codeField.widthAnchor.constraint(equalTo: linkPane.widthAnchor),
            sources.widthAnchor.constraint(equalTo: linkPane.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
        updateActionButton()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        if task != nil {
            task?.cancel()
            model.cancelAddProfile()
        }
    }

    @objc private func modeChanged() {
        let isLink = modeControl.selectedSegment == 1
        createPane.isHidden = isLink
        linkPane.isHidden = !isLink
        actionButton.title = isLink ? String(localized: "Link Device") : String(localized: "Create")
        errorLabel.isHidden = true
        updateActionButton()
    }

    func controlTextDidChange(_ obj: Notification) { updateActionButton() }

    private func updateActionButton() {
        let idle = task == nil && !model.isSettingUp
        if modeControl.selectedSegment == 0 {
            actionButton.isEnabled = idle && !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        } else {
            actionButton.isEnabled = idle && !codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    @objc private func scanQR() {
        presentAsSheet(
            QRScannerViewController { [weak self] code in
                self?.codeField.stringValue = code
                self?.updateActionButton()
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
                    self.codeField.stringValue = code
                    self.errorLabel.isHidden = true
                } else {
                    self.errorLabel.stringValue = String(localized: "No QR code found in that image.")
                    self.errorLabel.isHidden = false
                }
                self.updateActionButton()
            }
        }
    }

    @concurrent private static func readQR(at url: URL) async -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return QRImage.decode(data)
    }

    @objc private func submit() {
        guard task == nil else { return }
        let isLink = modeControl.selectedSegment == 1
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        let relay = ChatmailRelay.all[max(0, relayPopUp.indexOfSelectedItem)]
        let code = codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        errorLabel.isHidden = true
        spinner.startAnimation(nil)
        task = Task { [weak self, model] in
            guard let self else { return }
            defer {
                self.spinner.stopAnimation(nil)
                self.task = nil
                self.updateActionButton()
            }
            do {
                if isLink {
                    try await model.addSecondDeviceProfile(qr: code)
                } else {
                    try await model.createAdditionalProfile(name: name, relay: relay)
                }
                guard !Task.isCancelled else { return }
                (self.parent as? SettingsDetailViewController)?.pop()
            } catch {
                guard !Task.isCancelled else { return }
                self.errorLabel.stringValue = error.localizedDescription
                self.errorLabel.isHidden = false
            }
        }
        updateActionButton()
    }

}

// MARK: - About Settings Tab

@MainActor
final class AboutSettingsViewController: NSViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 540, height: 330)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72),
        ])

        let name = NSTextField(labelWithString: "Digues")
        name.font = .systemFont(ofSize: 20, weight: .bold)

        let version = NSTextField(labelWithString: SettingsProfile.versionLine)
        version.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        version.textColor = .secondaryLabelColor
        version.isSelectable = true

        let summary = NSTextField(
            wrappingLabelWithString: String(
                localized: "Private chat over email, powered by Delta Chat."))
        summary.font = MacTypography.body
        summary.textColor = .secondaryLabelColor
        summary.alignment = .center

        let website = NSButton(title: String(localized: "Website"), target: self, action: #selector(openWebsite))
        let help = NSButton(title: String(localized: "Help"), target: self, action: #selector(openHelp))
        let license = NSButton(title: String(localized: "GPL-3.0 License"), target: self, action: #selector(openLicense))

        let links = NSStackView(views: [website, help, license])
        links.orientation = .horizontal
        links.spacing = 10

        let updater = Updates.controller.updater
        let automatic = SettingsToggle(
            String(localized: "Check for updates automatically"), on: updater.automaticallyChecksForUpdates
        ) { updater.automaticallyChecksForUpdates = $0 }

        let stack = NSStackView(views: [icon, name, version, summary, links, automatic])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(14, after: version)
        stack.setCustomSpacing(16, after: summary)
        stack.setCustomSpacing(16, after: links)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            summary.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])

        view = root
    }

    @objc private func openWebsite() {
        if let url = URL(string: "https://delta.chat") { SystemActions.open(url) }
    }

    @objc private func openHelp() {
        if let url = URL(string: "https://delta.chat/en/help") { SystemActions.open(url) }
    }

    @objc private func openLicense() {
        if let url = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html") { SystemActions.open(url) }
    }
}
