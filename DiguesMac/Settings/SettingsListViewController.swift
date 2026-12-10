import AppKit

@MainActor
final class SettingsListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private var rows = SettingsSearch.rows(for: "")
    private var reloading = false
    var onDone: (() -> Void)?
    private lazy var header: SidebarHeader = {
        guard onDone != nil else { return SidebarHeader(trailing: [], showsSearch: true) }
        let done = chatButton("checkmark", String(localized: "Done"), target: self, action: #selector(done))
        return SidebarHeader(trailing: [done], showsSearch: true)
    }()
    @objc private func done() { onDone?() }
    private let empty = NSTextField(labelWithString: String(localized: "No Results"))
    private let table = NSTableView()
    private let scroll = OverlayScrollView()
    private(set) var selection = SettingsSection.profile
    var onSelect: ((SettingsSection, String?) -> Void)?
    /// The chat list's theme, so both sidebar lists share one selection plate.
    var colors = SidebarColors.initial {
        didSet {
            guard colors != oldValue, isViewLoaded else { return }
            table.enumerateAvailableRowViews { row, _ in
                (row as? ChatListRowView)?.colors = self.colors
                (row.view(atColumn: 0) as? NSTableCellView)?.imageView?.contentTintColor = self.colors.accent
            }
        }
    }

    override func loadView() {
        header.title.stringValue = String(localized: "Settings")
        header.placeholder = String(localized: "Search")
        header.search.setAccessibilityLabel(String(localized: "Search"))
        header.search.delegate = self
        header.search.target = self
        header.search.action = #selector(updateSearch)
        let column = NSTableColumn(identifier: .init("settings"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.floatsGroupRows = false
        table.allowsEmptySelection = true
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
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        empty.isHidden = true
        root.addSubview(empty)
        view = root
        select(selection)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let height = header.preferredHeight
        header.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: height)
        empty.frame = CGRect(x: 8, y: height + 24, width: view.bounds.width - 16, height: empty.intrinsicContentSize.height)
        scroll.frame = CGRect(x: 0, y: height, width: view.bounds.width, height: max(0, view.bounds.height - height))
    }

    func select(_ section: SettingsSection) {
        selection = section
        guard isViewLoaded else { return }
        if !header.search.stringValue.isEmpty {
            header.search.stringValue = ""
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: header.search)
            updateSearch()
        }
        guard let row = rows.firstIndex(of: .destination(section, nil)) else { return }
        choose(row)
    }

    @objc private func updateSearch() {
        reloading = true
        rows = SettingsSearch.rows(for: header.search.stringValue)
        empty.isHidden = !rows.isEmpty
        table.deselectAll(nil)
        table.reloadData()
        if header.search.stringValue.isEmpty, let row = rows.firstIndex(of: .destination(selection, nil)) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        reloading = false
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.insertNewline(_:)) || command == #selector(NSResponder.moveDown(_:)),
            let row = rows.firstIndex(where: { if case .destination = $0 { true } else { false } })
        else { return false }
        view.window?.makeFirstResponder(table)
        choose(row)
        return true
    }

    private func choose(_ row: Int) {
        guard rows.indices.contains(row), case .destination(let section, let option) = rows[row] else { return }
        reloading = true
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        reloading = false
        selection = section
        onSelect?(section, option)
        table.scrollRowToVisible(row)
    }

    @objc private func chooseClicked() { if table.clickedRow >= 0 { choose(table.clickedRow) } }

    func focus() { view.window?.makeFirstResponder(table) }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .heading = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .destination = rows[row] { return true }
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
        case .offline:
            return OfflineSettingsCell()
        case .heading(let title):
            cell = NSTableCellView()
            cell.addSubview(label)
            label.stringValue = title
            label.font = MacTypography.archiveLink
            label.textColor = .secondaryLabelColor
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8).isActive = true
        case .destination(let section, let option):
            let item = SettingsSectionCell()
            item.setAccessibilityElement(true)
            item.setAccessibilityRole(.cell)
            item.setAccessibilityLabel(option ?? section.title)
            item.onPress = { [weak self] in self?.choose(row) }
            cell = item
            cell.addSubview(label)
            label.stringValue = option ?? section.title
            label.font = option == nil ? MacTypography.chatListTitle : MacTypography.body
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: 16, weight: .regular)
            icon.contentTintColor = colors.accent
            icon.setAccessibilityElement(false)
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.isHidden = option != nil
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
        guard !reloading, rows.indices.contains(row), case .destination(let section, let option) = rows[row] else { return }
        selection = section
        onSelect?(section, option)
    }
}

private final class SettingsSectionCell: NSTableCellView {
    var onPress: (() -> Void)?

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }
}

@MainActor
private final class OfflineSettingsCell: NSTableCellView {
    private let toggle = NSSwitch()
    private var observation: ObservationLoop?

    init() {
        super.init(frame: .zero)
        let title = String(localized: "Go Offline")
        let icon = NSImageView(image: NSImage(systemSymbolName: "airplane", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        icon.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        let label = NSTextField(labelWithString: title)
        label.font = MacTypography.chatListTitle
        toggle.setAccessibilityLabel(title)
        toggle.controlSize = .small
        toggle.target = self
        toggle.action = #selector(change)
        for view in [label, toggle, icon] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.widthAnchor.constraint(equalToConstant: 24),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -8),
            toggle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
        observation = ObservationLoop { [weak toggle] in toggle?.state = SyncPause.shared.isOn ? .on : .off }
    }

    required init?(coder: NSCoder) { nil }
    @objc private func change() { SyncPause.shared.isOn = toggle.state == .on }
    isolated deinit { observation?.cancel() }
}
