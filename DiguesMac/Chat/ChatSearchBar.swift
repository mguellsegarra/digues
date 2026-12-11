import AppKit
import Chatmail

@MainActor
final class ChatSearchBar: NSView, NSSearchFieldDelegate {
    private let client: any CoreClient
    private let store: ChatStore
    private let search = ChatSearch()
    private var work: Task<Void, Never>?
    private let popover = NSPopover()
    private let datePicker = NSDatePicker()
    private lazy var calendar = chatButton(
        "calendar", String(localized: "Jump to Date"), target: self, action: #selector(pickDate))
    private let field = NSSearchField()
    private let glass = NSGlassEffectView.chatChrome()
    private let count = NSTextField(labelWithString: "")
    private lazy var older = chatButton(
        "chevron.up", String(localized: "Previous result"), target: self, action: #selector(previous))
    private lazy var newer = chatButton("chevron.down", String(localized: "Next result"), target: self, action: #selector(next))
    private lazy var close = chatButton("xmark", String(localized: "Close search"), target: self, action: #selector(hide))
    private lazy var senders = chatButton(
        "person.crop.circle.badge.magnifyingglass", String(localized: "Search by Sender"), target: self,
        action: #selector(pickSender))
    private var membersTask: Task<Void, Never>?
    private var buttons: [NSButton] { [senders, calendar, older, newer, close].filter { !$0.isHidden } }
    private var selectedId: Int?
    private var selectedFilter: ChatSearch.Filter?
    var onJump: ((Int) -> Void)?
    var onQuery: ((String, Int?) -> Void)?
    var onClose: (() -> Void)?

    init(client: any CoreClient, store: ChatStore) {
        self.client = client
        self.store = store
        super.init(frame: .zero)
        isHidden = true
        field.placeholderString = String(localized: "Search in chat")
        field.delegate = self
        count.font = MacTypography.chatListDate
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        count.lineBreakMode = .byTruncatingTail
        glass.cornerRadius = 20
        for child in [glass, field, count, senders, calendar, older, newer, close] { addSubview(child) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        // A floating glass bar 12 from the sides, under the header capsules.
        glass.frame = CGRect(x: 12, y: (bounds.height - 40) / 2, width: bounds.width - 24, height: 40)
        let buttons = CGFloat(self.buttons.count * 28) + 22
        let reserved = min(count.intrinsicContentSize.width + 12, max(0, bounds.width - buttons - 118))
        field.frame = CGRect(
            x: 22, y: (bounds.height - 24) / 2, width: max(80, bounds.width - buttons - reserved - 38), height: 24)
        count.frame = CGRect(x: field.frame.maxX + 4, y: (bounds.height - 16) / 2, width: reserved, height: 16)
        for (i, button) in self.buttons.enumerated() {
            button.frame = CGRect(x: bounds.width - buttons + CGFloat(i * 28), y: (bounds.height - 28) / 2, width: 28, height: 28)
        }
    }

    func show() {
        isHidden = false
        senders.isHidden = store.chat?.chatType != "Group"
        superview?.needsLayout = true
        window?.makeFirstResponder(field)
        field.selectText(nil)
        update()
    }

    @objc func hide() { closeSearch(restoresFocus: true) }

    func closeSearch(restoresFocus: Bool) {
        guard !isHidden else { return }
        work?.cancel()
        membersTask?.cancel()
        popover.performClose(nil)
        selectedFilter = nil
        selectedId = nil
        search.query = ""
        setSender(nil)
        field.stringValue = ""
        isHidden = true
        onQuery?("", nil)
        if restoresFocus { onClose?() }
        superview?.needsLayout = true
    }

    func controlTextDidChange(_ notification: Notification) {
        search.query = field.stringValue
        resolve()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(cancelOperation(_:)): hide()
        case #selector(insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { next() } else { previous() }
        default: return false
        }
        return true
    }

    func handle(_ event: CoreEvent) {
        guard !isHidden else { return }
        let before = search.revision
        search.handle(event, accountId: store.accountId, chatId: store.chatId)
        if search.revision != before { resolve() }
    }

    @objc private func pickDate() {
        if popover.isShown { popover.performClose(nil); return }
        let picker = datePicker
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.dateValue = .now
        picker.setAccessibilityLabel(String(localized: "Jump to Date"))
        let go = NSButton(title: String(localized: "Go"), target: self, action: #selector(jumpToDay(_:)))
        go.keyEquivalent = "\r"
        let stack = NSStackView(views: [picker, go])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        let controller = NSViewController()
        controller.view = stack
        controller.preferredContentSize = stack.fittingSize
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.show(relativeTo: calendar.bounds, of: calendar, preferredEdge: .minY)
    }

    @objc private func jumpToDay(_ sender: NSButton) {
        let date = datePicker.dateValue
        popover.performClose(nil)
        work?.cancel()
        work = Task { [weak self, client, store] in
            do {
                let id = try await ChatSearch.firstMessage(client, accountId: store.accountId, chatId: store.chatId, onDay: date)
                guard !Task.isCancelled, let self, !isHidden else { return }
                if let id {
                    hide()
                    onJump?(id)
                } else {
                    count.stringValue = String(localized: "No results")
                    needsLayout = true
                }
            } catch {
                guard !Task.isCancelled, let self, !isHidden else { return }
                count.stringValue = error.localizedDescription
                needsLayout = true
            }
        }
    }

    @objc private func pickSender() {
        membersTask?.cancel()
        membersTask = Task { [weak self, client, store] in
            do {
                let members = try await client.chatMembers(accountId: store.accountId, chatId: store.chatId)
                guard !Task.isCancelled, let self, !isHidden else { return }
                let menu = NSMenu()
                let anyone = menu.addItem(
                    withTitle: String(localized: "Any Sender"), action: #selector(chooseSender(_:)), keyEquivalent: "")
                anyone.state = search.sender == nil ? .on : .off
                menu.addItem(.separator())
                for member in members {
                    let name = member.id == 1 ? String(localized: "You") : member.displayName
                    let item = menu.addItem(withTitle: name, action: #selector(chooseSender(_:)), keyEquivalent: "")
                    item.representedObject = member
                    item.state = search.sender?.id == member.id ? .on : .off
                }
                for item in menu.items { item.target = self }
                menu.popUp(positioning: nil, at: NSPoint(x: senders.bounds.minX, y: senders.bounds.maxY), in: senders)
            } catch {
                guard !Task.isCancelled, let self, !isHidden else { return }
                count.stringValue = error.localizedDescription
                needsLayout = true
            }
        }
    }

    @objc private func chooseSender(_ item: NSMenuItem) {
        setSender(item.representedObject as? PeerContact)
        resolve()
    }

    private func setSender(_ sender: PeerContact?) {
        search.sender = sender
        senders.contentTintColor = sender == nil ? nil : .controlAccentColor
        let name = sender.map { $0.id == 1 ? String(localized: "You") : $0.displayName }
        field.placeholderString =
            name.map { String(localized: "Search messages from \($0)") } ?? String(localized: "Search in chat")
    }

    private func resolve() {
        work?.cancel()
        if selectedFilter != search.filter { onQuery?(search.filter.query, nil) }
        update()
        work = Task { [weak self, search, store, client] in
            let id = await search.resolve(client, accountId: store.accountId, chatId: store.chatId, knownMessages: store.messages)
            guard !Task.isCancelled, let self, !self.isHidden else { return }
            self.update()
            let changed = self.selectedFilter != search.filter || self.selectedId != id
            self.selectedFilter = search.filter
            self.selectedId = id
            self.onQuery?(search.filter.query, id)
            if let id, changed { self.onJump?(id) }
        }
    }

    private func update() {
        let n = search.ids.count
        if let error = search.error {
            count.stringValue = error
        } else if search.filter.isEmpty || !search.isCurrent {
            count.stringValue = ""
        } else if n == 0 {
            count.stringValue = String(localized: "No results")
        } else {
            count.stringValue = String(localized: "\(search.index + 1) of \(n)")
        }
        older.isEnabled = search.isCurrent && search.index + 1 < n
        newer.isEnabled = search.isCurrent && search.index > 0
        needsLayout = true
    }

    private func select(_ index: Int) {
        if let id = search.choose(index) {
            selectedId = id
            onQuery?(search.filter.query, id)
            onJump?(id)
        }
        update()
    }

    @objc private func previous() { select(search.index + 1) }
    @objc private func next() { select(search.index - 1) }
    isolated deinit {
        work?.cancel()
        membersTask?.cancel()
    }
}
