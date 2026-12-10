import AppKit
import Chatmail

enum SwitchDestination: Hashable {
    case chat(Int), contact(Int)
}

struct SwitchCandidate {
    let destination: SwitchDestination
    let name: String
    let address: String
    let recent: Int64

    static func ranked(_ candidates: [Self], query: String) -> [Self] {
        let term = folded(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return candidates.compactMap { candidate -> (Self, Int)? in
            if term.isEmpty { return (candidate, 0) }
            let scores = [candidate.name, candidate.address].compactMap { score(folded($0), term: term) }
            return scores.min().map { (candidate, $0) }
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            if lhs.0.recent != rhs.0.recent { return lhs.0.recent > rhs.0.recent }
            let byName = lhs.0.name.localizedStandardCompare(rhs.0.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            switch (lhs.0.destination, rhs.0.destination) {
            case (.chat(let a), .chat(let b)), (.contact(let a), .contact(let b)): return a < b
            case (.chat, .contact): return true
            case (.contact, .chat): return false
            }
        }.map(\.0)
    }

    private static func folded(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
    }

    private static func score(_ value: String, term: String) -> Int? {
        if value == term { return 0 }
        if value.hasPrefix(term) { return 1 }
        if value.contains(term) { return 2 }
        var cursor = value.startIndex
        var gaps = 0
        for letter in term {
            guard let match = value[cursor...].firstIndex(of: letter) else { return nil }
            gaps += value.distance(from: cursor, to: match)
            cursor = value.index(after: match)
        }
        return 3 + gaps
    }
}

@MainActor
final class QuickSwitcher: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let home: ChatListStore
    private let archive: ChatListStore
    private let contacts: ContactsStore
    private let directPeers: [Int: PeerContact]
    private let select: (Int) -> Void
    private let field = NSSearchField()
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: String(localized: "No results"))
    private var loop: ObservationLoop?
    private var opening: Task<Void, Never>?
    private var rows: [SwitchCandidate] = []
    var colors = SidebarColors.initial
    private var chats: [Int: ChatListItem] = [:]
    private var people: [Int: PeerContact] = [:]

    init(
        home: ChatListStore, archive: ChatListStore, contacts: ContactsStore, directPeers: [Int: PeerContact],
        select: @escaping (Int) -> Void
    ) {
        self.home = home
        self.archive = archive
        self.contacts = contacts
        self.directPeers = directPeers
        self.select = select
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    func present(in parent: NSWindow) {
        // A sheet gets the system's square sheet background; a borderless child window shows only the rounded surface.
        guard parent.childWindows?.contains(where: { $0 is SwitcherPanel }) != true else { return }
        let panel = SwitcherPanel(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.appearance = parent.effectiveAppearance
        panel.contentViewController = self
        panel.onResign = { [weak self] in self?.close() }
        let frame = parent.frame
        panel.setFrameOrigin(
            NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - frame.height / 4 - panel.frame.height))
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    private func close() {
        guard let panel = view.window else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 472, height: 380))
        let surface = MessageMenuSurface(radius: MessageMenuSurface.menuRadius)
        surface.frame = root.bounds.insetBy(dx: 16, dy: 16)
        root.addSubview(surface)
        field.frame = NSRect(x: 16, y: 16, width: 408, height: 32)
        field.controlSize = .large
        field.placeholderString = String(localized: "Chats and Contacts")
        field.setAccessibilityLabel(String(localized: "Jump to Chat"))
        field.delegate = self
        let scroll = NSScrollView(frame: NSRect(x: 8, y: 56, width: 424, height: 284))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let column = NSTableColumn(identifier: .init("destination"))
        column.width = scroll.contentSize.width
        column.resizingMask = .autoresizingMask
        table.frame = scroll.contentView.bounds
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.style = .inset
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = 46
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(choose)
        scroll.documentView = table
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.frame = CGRect(x: 16, y: scroll.frame.midY - 10, width: 408, height: 20)
        for child in [field, scroll, empty] { surface.addSubview(child) }
        view = root
        loop = ObservationLoop { [weak self] in self?.reload() }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(field)
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        opening?.cancel()
        loop?.cancel()
    }

    private func reload(keepSelection: Bool = true) {
        let old = keepSelection && rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].destination : nil
        chats = Dictionary((home.rows + archive.rows).compactMap(\.chat).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        people = Dictionary(contacts.contacts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let direct = home.directContacts.merging(archive.directContacts) { a, _ in a }
        let represented = Set(direct.values)
        let candidates =
            chats.values.map { chat in
                SwitchCandidate(
                    destination: .chat(chat.id), name: chat.name,
                    address: direct[chat.id].flatMap { (people[$0] ?? directPeers[$0])?.address } ?? "",
                    recent: (chat.lastUpdated ?? 0) / 1000)
            }
            + people.values.filter { !represented.contains($0.id) }.map {
                SwitchCandidate(destination: .contact($0.id), name: $0.displayName, address: $0.address, recent: $0.lastSeen)
            }
        rows = SwitchCandidate.ranked(candidates, query: field.stringValue)
        table.reloadData()
        empty.isHidden = !rows.isEmpty || !home.isLoaded || !contacts.isLoaded
        if !rows.isEmpty { highlight(rows.firstIndex { $0.destination == old } ?? 0) }
    }

    func controlTextDidChange(_ obj: Notification) {
        opening?.cancel()
        reload(keepSelection: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveUp(_:)): highlight(table.selectedRow - 1)
        case #selector(moveDown(_:)): highlight(table.selectedRow + 1)
        case #selector(insertNewline(_:)): choose()
        case #selector(cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) { close() }

    private func highlight(_ index: Int) {
        guard !rows.isEmpty else { return }
        let next = max(0, min(index, rows.count - 1))
        table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        table.scrollRowToVisible(next)
    }

    @objc private func choose() {
        guard rows.indices.contains(table.selectedRow) else { return }
        opening?.cancel()
        switch rows[table.selectedRow].destination {
        case .chat(let id):
            close()
            select(id)
        case .contact(let id):
            guard let peer = people[id] else { return }
            opening = Task { [weak self, contacts] in
                do {
                    let chat = try await contacts.chatId(for: peer)
                    guard !Task.isCancelled, let self else { return }
                    close()
                    select(chat)
                } catch {
                    if !Task.isCancelled { self?.presentError(error) }
                }
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
        let row = rows[index]
        let cell =
            tableView.makeView(withIdentifier: SearchPeerCellView.identifier, owner: self) as? SearchPeerCellView
            ?? SearchPeerCellView()
        cell.colors = colors
        switch row.destination {
        case .chat(let id):
            if let chat = chats[id] { cell.configure(chat: chat, subtitle: row.address) }
        case .contact(let id):
            if let peer = people[id] { cell.configure(contact: peer) }
        }
        return cell
    }
}

@MainActor
private final class SwitcherPanel: NSPanel {
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        // Clicking elsewhere in the app closes it; an inactive app (offscreen snapshot) never keeps a key window.
        if NSApp.isActive { onResign?() }
    }
}
