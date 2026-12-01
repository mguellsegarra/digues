import AppKit
import Chatmail

/// The sidebar: a header with the title or connection state, and the chats of one profile.
@MainActor
final class ChatListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let session: CoreSession
    private let store: ChatListStore
    private var eventToken: UUID?
    private var loops: [ObservationLoop] = []
    /// What the table shows; differs from `store.rows` only inside `applyRows`.
    private var rows: [ChatListStore.Row] = []
    private var loadedHandlers: [@MainActor () -> Void] = []
    private let titleLabel = NSTextField(labelWithString: String(localized: "Chats"))
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let tableView = NSTableView()
    private var titleCenterY: NSLayoutConstraint?
    private var titleLeading: NSLayoutConstraint?

    init(session: CoreSession, accountId: Int) {
        self.session = session
        store = ChatListStore(client: session.client, accountId: accountId)
        super.init(nibName: nil, bundle: nil)
        // Registered before the first load, so no change falls between the load and the subscription.
        eventToken = session.events.register { [weak self] in self?.store.handle($0) }
        loops = [
            ObservationLoop { [weak self] in self?.applyRows() },
            ObservationLoop { [weak self] in self?.applyHeader() },
            ObservationLoop { [weak self] in self?.applyLoaded() },
        ]
        store.reload()
        store.refreshConnectivity()
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        if let eventToken { session.events.unregister(eventToken) }
        for loop in loops { loop.cancel() }
    }

    func whenLoaded(_ handler: @escaping @MainActor () -> Void) {
        if store.isLoaded || store.error != nil { handler() } else { loadedHandlers.append(handler) }
    }

    override func loadView() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: MacMetrics.sidebarWidth, height: 700))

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

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = MacTypography.header
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.font = MacTypography.body
        errorLabel.textColor = .secondaryLabelColor
        errorLabel.alignment = .center
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
        view.addSubview(titleLabel)
        view.addSubview(errorLabel)
        // The title shares the title bar band with the window buttons; viewDidLayout lines it up with them.
        let centerY = titleLabel.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 26)
        let leading = titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: MacMetrics.windowButtonsWidth)
        titleCenterY = centerY
        titleLeading = leading
        NSLayoutConstraint.activate([
            centerY,
            leading,
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            errorLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            errorLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            errorLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
        ])
        self.view = view
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard let zoom = view.window?.standardWindowButton(.zoomButton), let superview = zoom.superview else { return }
        let frame = view.convert(superview.convert(zoom.frame, to: nil), from: nil)
        let centerY = view.isFlipped ? frame.midY : view.bounds.height - frame.midY
        let leading = frame.maxX + 12
        if titleCenterY?.constant != centerY { titleCenterY?.constant = centerY }
        if titleLeading?.constant != leading { titleLeading?.constant = leading }
    }

    // MARK: Store

    private func applyLoaded() {
        guard store.isLoaded || store.error != nil else { return }
        errorLabel.stringValue = store.error ?? ""
        errorLabel.isHidden = store.error == nil || !rows.isEmpty
        let handlers = loadedHandlers
        loadedHandlers = []
        for handler in handlers { handler() }
    }

    private func applyHeader() {
        titleLabel.stringValue = store.connection?.text ?? String(localized: "Chats")
    }

    private func applyRows() {
        let new = store.rows
        let old = rows
        guard new != old else { return }
        rows = new
        // The first fill happens before the list is on screen; later ones move rows instead of reloading them.
        guard tableView.window != nil, !old.isEmpty else {
            tableView.reloadData()
            return
        }
        let oldIds = old.map(\.id)
        let newIds = new.map(\.id)
        var current = oldIds
        tableView.beginUpdates()
        for change in newIds.difference(from: oldIds).inferringMoves() {
            switch change {
            case .remove(let offset, _, let movedTo):
                guard movedTo == nil else { continue }
                current.remove(at: offset)
                tableView.removeRows(at: IndexSet(integer: offset), withAnimation: .effectFade)
            case .insert(let offset, let id, let movedFrom):
                if movedFrom != nil, let from = current.firstIndex(of: id) {
                    current.remove(at: from)
                    current.insert(id, at: offset)
                    tableView.moveRow(at: from, to: offset)
                } else {
                    current.insert(id, at: offset)
                    tableView.insertRows(at: IndexSet(integer: offset), withAnimation: .effectFade)
                }
            }
        }
        tableView.endUpdates()
        guard current == newIds else {
            tableView.reloadData()
            return
        }
        // Rows that stayed but changed are updated in place: a reload would flash them.
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, row) in new.enumerated() where before[row.id] != row {
            (tableView.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatListCellView)?.configure(row)
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell =
            tableView.makeView(withIdentifier: ChatListCellView.identifier, owner: nil) as? ChatListCellView
            ?? ChatListCellView()
        cell.configure(rows[row])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ChatListRowView() }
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
