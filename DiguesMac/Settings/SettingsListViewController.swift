import AppKit

enum SettingsSection {
    case profile, profiles, relays, appearance, privacy, notifications, about

    var title: String {
        switch self {
        case .profile: String(localized: "Profile")
        case .profiles: String(localized: "Profiles")
        case .relays: String(localized: "Relays")
        case .appearance: String(localized: "Appearance")
        case .privacy: String(localized: "Privacy and Security")
        case .notifications: String(localized: "Notifications")
        case .about: String(localized: "About")
        }
    }

    var symbol: String {
        switch self {
        case .profile: "person.crop.circle"
        case .profiles: "person.2"
        case .relays: "server.rack"
        case .appearance: "paintbrush"
        case .privacy: "hand.raised"
        case .notifications: "bell"
        case .about: "info.circle"
        }
    }
}

@MainActor
final class SettingsListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private enum Row: Equatable {
        case heading(String)
        case section(SettingsSection)
    }

    private let rows: [Row] = [
        .heading(String(localized: "Account")), .section(.profile), .section(.profiles), .section(.relays),
        .heading(String(localized: "Personalization")), .section(.appearance),
        .heading(String(localized: "General")), .section(.privacy), .section(.notifications), .section(.about),
    ]
    var onDone: (() -> Void)?
    private lazy var header: SidebarHeader = {
        guard onDone != nil else { return SidebarHeader(trailing: [], showsSearch: false) }
        let done = chatButton("checkmark", String(localized: "Done"), target: self, action: #selector(done))
        return SidebarHeader(trailing: [done], showsSearch: false)
    }()
    @objc private func done() { onDone?() }
    private let table = NSTableView()
    private let scroll = OverlayScrollView()
    private(set) var selection = SettingsSection.profile
    var onSelect: ((SettingsSection) -> Void)?
    /// The chat list's theme, so both sidebar lists share one selection plate.
    var colors = SidebarColors.initial {
        didSet {
            // reloadData keeps the selected row, so the detail pane isn't asked to navigate again.
            if colors != oldValue, isViewLoaded { table.reloadData() }
        }
    }

    override func loadView() {
        header.title.stringValue = String(localized: "Settings")
        let column = NSTableColumn(identifier: .init("settings"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.floatsGroupRows = false
        table.allowsEmptySelection = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(chooseClicked)
        table.setAccessibilityLabel(header.title.stringValue)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.bottom = SidebarTabBar.reservedHeight
        scroll.documentView = table
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: MacMetrics.sidebarWidth, height: 700))
        root.addSubview(header)
        root.addSubview(scroll)
        view = root
        select(selection)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let height = header.preferredHeight
        header.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: height)
        scroll.frame = CGRect(x: 0, y: height, width: view.bounds.width, height: max(0, view.bounds.height - height))
    }

    func select(_ section: SettingsSection) {
        selection = section
        guard isViewLoaded, let row = rows.firstIndex(of: .section(section)) else {
            return
        }
        if row == table.selectedRow {
            onSelect?(section)
        } else {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        table.scrollRowToVisible(row)
    }

    @objc private func chooseClicked() {
        let row = table.clickedRow
        if rows.indices.contains(row), case .section(let section) = rows[row] { onSelect?(section) }
    }

    func focus() { view.window?.makeFirstResponder(table) }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .heading = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .section = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .heading = rows[row] { return 32 }
        return 36
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell: NSTableCellView
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        switch rows[row] {
        case .heading(let title):
            cell = NSTableCellView()
            cell.addSubview(label)
            label.stringValue = title
            label.font = MacTypography.archiveLink
            label.textColor = .secondaryLabelColor
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8).isActive = true
        case .section(let section):
            let item = SettingsSectionCell()
            item.setAccessibilityElement(true)
            item.setAccessibilityRole(.cell)
            item.setAccessibilityLabel(section.title)
            item.onPress = { [weak self] in self?.select(section) }
            cell = item
            cell.addSubview(label)
            label.stringValue = section.title
            label.font = MacTypography.chatListTitle
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: 16, weight: .regular)
            icon.contentTintColor = colors.accent
            icon.setAccessibilityElement(false)
            icon.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(icon)
            cell.imageView = icon
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                icon.widthAnchor.constraint(equalToConstant: 24),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            ])
        }
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
        ])
        cell.textField = label
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = ChatListRowView()
        view.colors = colors
        return view
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard rows.indices.contains(row), case .section(let section) = rows[row] else { return }
        selection = section
        onSelect?(section)
    }
}

private final class SettingsSectionCell: NSTableCellView {
    var onPress: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }
}
