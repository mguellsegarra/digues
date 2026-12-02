import AppKit
import Chatmail

@MainActor
final class ChatHistoryView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Anchor {
        case bottom
        case rows([(String, CGFloat)])
    }

    private struct Measured {
        let width: CGFloat
        let options: ChatRowOptions
        let layout: ChatRowLayout
    }

    private let wallpaper = ChatWallpaperView()
    private var theme: DiguesTheme?
    private var palette: MacPalette?
    private var themeLoop: ObservationLoop?
    private var playingCells: Set<ChatRowView> = []
    private var playbackLoop: ObservationLoop?
    private var editingId: Int?
    private var revealed: Set<Int> = []
    private var searchQuery = ""
    private var selectedHit: Int?
    var onType: ((NSEvent) -> Bool)? { didSet { table.onType = onType } }
    var onAccent: ((NSColor) -> Void)?
    var onAction: ((ChatMessage, ChatRowAction) -> Void)?
    var contextMenu: ((ChatMessage, URL?) -> NSMenu?)?
    let player = ChatVoicePlayer()
    private let store: ChatStore
    private let table = ChatMessageTable()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("message"))
    private let scroll = OverlayScrollView()
    private let day = NSTextField(labelWithString: "")
    private let dayPill = NSView()
    private let latestGlass = NSGlassEffectView.chatChrome()
    // A hidden glass view still draws its glass; hiding its container hides both.
    private let latestBox = NSView()
    private let latest = NSButton()
    private let latestCount = UnreadBadge()
    /// Room the floating header and composer take at the top and bottom; the rows scroll underneath.
    private var insets = NSEdgeInsets()
    private var style = ChatRowStyle()
    private var entries: [ChatHistoryEntry] = []
    private var cache: [String: Measured] = [:]
    private var heights: [CGFloat] = []
    private var loop: ObservationLoop?
    private var viewport = CGSize.zero
    private var resizing: Anchor?
    private var mutating = false
    private var unreadId: Int?
    private var pendingJump: Int?
    private var followsLatest = false
    private var arrivals: Set<Int> = []
    private var displayedNewest = true
    private var lastOldEdge: Int?
    private var lastNewEdge: Int?

    init(store: ChatStore) {
        self.store = store
        super.init(frame: CGRect(x: 0, y: 0, width: 640, height: 600))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.allowsColumnReordering = false
        table.selectionHighlightStyle = .none
        table.usesAutomaticRowHeights = false
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        scroll.automaticallyAdjustsContentInsets = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(wallpaper)
        addSubview(scroll)
        day.font = MacTypography.datePill
        day.alignment = .center
        dayPill.wantsLayer = true
        dayPill.isHidden = true
        dayPill.addSubview(day)
        addSubview(dayPill)
        latest.isBordered = false
        latest.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        latest.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        latest.imagePosition = .imageOnly
        latest.setAccessibilityLabel(String(localized: "Jump to Latest"))
        latest.toolTip = String(localized: "Jump to Latest")
        latest.target = self
        latest.action = #selector(jumpToLatest)
        latestGlass.cornerRadius = 20
        latestGlass.contentView = latest
        latestBox.isHidden = true
        latestBox.addSubview(latestGlass)
        addSubview(latestBox)
        addSubview(latestCount)
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
    }

    required init?(coder: NSCoder) { nil }

    func prepareWallpaper() async { await wallpaper.prepareForDisplay() }

    func bind() {
        unreadId = store.messages.first(where: { !$0.isOutgoing && $0.state == 10 })?.id
        player.onChange = { [weak self] in
            guard let self else { return }
            for index in visibleRows() where entries[index].message?.viewType == "Voice" {
                (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView)?.playbackChanged()
            }
        }
        themeLoop = ObservationLoop { [weak self] in self?.applyTheme() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(systemChanged(_:)), name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard)
        NotificationCenter.default.addObserver(
            self, selector: #selector(preferencesChanged), name: NSColor.systemColorsDidChangeNotification, object: nil)
        for name in [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(systemChanged(_:)), name: name, object: nil)
        }
        loop = ObservationLoop { [weak self] in self?.update() }
        playbackLoop = ObservationLoop { [weak self] in
            _ = PowerSaving.shared.allows(.autoplayGifs)
            self?.updatePlayback()
        }
    }

    isolated deinit { loop?.cancel(); themeLoop?.cancel(); playbackLoop?.cancel() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePlayback()
    }

    private func updatePlayback() {
        let visible =
            window == nil
            ? []
            : Set(
                visibleRows().compactMap { index -> ChatRowView? in
                    guard let type = entries[index].message?.viewType, ["Gif", "Video", "Sticker"].contains(type) else {
                        return nil
                    }
                    return table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView
                })
        for cell in playingCells.subtracting(visible) { cell.setInlinePlayback(false) }
        for cell in visible { cell.setInlinePlayback(true) }
        playingCells = visible
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        guard entries.indices.contains(row), let type = entries[row].message?.viewType,
            ["Gif", "Video", "Sticker"].contains(type),
            let cell = rowView.view(atColumn: 0) as? ChatRowView, window != nil, visibleRows().contains(row)
        else { return }
        playingCells.insert(cell)
        cell.setInlinePlayback(true)
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        if let cell = rowView.view(atColumn: 0) as? ChatRowView { playingCells.remove(cell); cell.setInlinePlayback(false) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateGeometry()
    }

    /// Day, clock, locale and defaults changes can arrive on any thread (the midnight one always does).
    @objc nonisolated private func systemChanged(_ note: Notification) {
        let preferences = note.name == UserDefaults.didChangeNotification
        Task { @MainActor [weak self] in
            if preferences { self?.preferencesChanged() } else { self?.invalidateGeometry() }
        }
    }

    private func invalidateGeometry() {
        guard loop != nil else { return }
        cache.removeAll()
        update()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if loop != nil { applyTheme() }
    }

    @objc private func preferencesChanged() {
        if !LinkPreviewStore.isEnabled { LinkPreviewStore.cancelAll() }
        applyTheme()
        update()
    }

    private func applyTheme() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId)
        var next = AppearanceStore.shared.theme(isDark: dark, chat: key)
        let reference = AppearanceStore.shared.macPalette(isDark: dark, chat: key)
        let size = MacChatAppearance.fontSize
        let radius = MacChatAppearance.cornerRadius
        guard next != theme || reference != palette || size != style.font.pointSize || radius != style.corner else { return }
        theme = next
        palette = reference
        onAccent?(reference?.accent ?? NSColor(next.accent))
        latestCount.colors = SidebarColors(next, palette: reference)
        style.incoming = NSColor(next.bubbles.incomingFill)
        style.outgoing = NSColor(next.bubbles.outgoingFill)
        style.outgoingGradient = next.bubbles.outgoingFillColors.map(NSColor.init)
        style.incomingText = NSColor(next.bubbles.incomingText)
        style.outgoingText = NSColor(next.bubbles.outgoingText)
        style.incomingMeta = NSColor(next.bubbles.incomingSecondaryText)
        style.outgoingMeta = NSColor(next.bubbles.outgoingSecondaryText)
        style.outgoingCheck = NSColor(next.bubbles.outgoingCheckmark)
        style.failed = NSColor(next.bubbles.failedIndicator)
        style.accent = NSColor(next.bubbles.incomingAccentText)
        style.outgoingAccent = NSColor(next.bubbles.outgoingAccentText)
        style.pill = NSColor(next.bubbles.servicePillBackground)
        style.pillText = NSColor(next.bubbles.pillText)
        style.bubbleBorder = nil
        if let reference {
            style.incoming = reference.incoming
            style.outgoing = reference.outgoing
            style.outgoingGradient = []
            style.bubbleBorder = reference.bubbleBorder
            style.incomingText = reference.incomingText
            style.outgoingText = reference.outgoingText
            style.incomingMeta = reference.incomingMeta
            style.outgoingMeta = reference.outgoingMeta
            style.outgoingCheck = reference.outgoingCheck
            style.failed = reference.failed
            style.accent = reference.incomingAccent
            style.outgoingAccent = reference.outgoingAccent
            // Without a wallpaper the reference sets dates and service lines as plain text on the chat background.
            style.pill = .clear
            style.pillText = reference.text
            next.wallpaper = reference.wallpaper
        }
        style.font = .systemFont(ofSize: size)
        style.corner = radius
        wallpaper.apply(next.wallpaper)
        cache.removeAll()
        update()
    }

    func markEditing(_ id: Int?) {
        guard editingId != id else { return }
        editingId = id
        update()
    }

    func reveal(_ id: Int) { revealed.insert(id); update() }
    func highlight(_ query: String, selection: Int?) {
        guard searchQuery != query || selectedHit != selection else { return }
        searchQuery = query
        selectedHit = selection
        update()
    }

    func setInsets(top: CGFloat, bottom: CGFloat) {
        guard insets.top != top || insets.bottom != bottom else { return }
        if resizing == nil, !entries.isEmpty { resizing = anchor() }
        insets = NSEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        scroll.contentInsets = insets
        needsLayout = true
    }

    /// The part of the clip view between the floating header and composer.
    private var visibleSize: CGSize {
        CGSize(width: scroll.contentSize.width, height: max(0, scroll.contentSize.height - insets.top - insets.bottom))
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size, resizing == nil, !entries.isEmpty { resizing = anchor() }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        let saved = resizing ?? anchor()
        resizing = nil
        mutating = true
        wallpaper.frame = bounds
        scroll.frame = bounds
        scroll.tile()
        mutating = false
        if viewport != visibleSize {
            viewport = visibleSize
            update(keeping: saved)
        }
        layoutControls()
    }

    private func update(keeping saved: Anchor? = nil) {
        guard !mutating else { return }
        let items = store.historyItems
        var next: [ChatHistoryEntry] = [.spacer]
        for item in items {
            if let unreadId, item.messageId == unreadId { next.append(.unread) }
            next.append(.item(item))
        }
        let anchor = saved ?? self.anchor()
        let old = entries, oldCache = cache, oldHeights = heights
        let oldLast = old.last?.messageId
        let newestWasLoaded = displayedNewest
        mutating = true
        defer { mutating = false }
        let width = max(1, scroll.contentSize.width)
        var newCache: [String: Measured] = [:]
        var needsRebind: Set<String> = []
        let largeEmoji = MediaPreferences.showsLargeEmoji
        let previews = LinkPreviewStore.isEnabled
        let calls = store.calls
        heights = next.map { entry in
            let group: Bool
            if case .item(.message(_, _, _, _, let column, _)) = entry { group = column } else { group = false }
            let available = ChatRowLayout.textWidth(pane: width, group: group)
            var options = ChatRowOptions()
            if let message = entry.message {
                options.call = calls[message.id]
                options.editing = editingId == message.id
                options.revealed = revealed.contains(message.id)
                options.query = !searchQuery.isEmpty && message.text.localizedStandardContains(searchQuery) ? searchQuery : ""
                options.selected = selectedHit == message.id
                options.largeEmoji = largeEmoji
                if previews, message.file == nil,
                    !LinkPreviewStore.isHidden(
                        accountId: store.accountId, messageId: message.id,
                        in: store.linkPreviewDefaults)
                {
                    options.preview = MessageLinks.firstWebURL(in: message.text)
                }
            }
            let measured: Measured
            if let hit = oldCache[entry.id], hit.width == available, hit.layout.entry == entry, hit.options == options {
                measured = hit
            } else {
                needsRebind.insert(entry.id)
                measured = Measured(
                    width: available, options: options,
                    layout: ChatRowLayout(entry: entry, width: available, style: style, options: options))
            }
            newCache[entry.id] = measured
            return measured.layout.height
        }
        heights[0] = max(1, viewport.height - heights.dropFirst().reduce(0, +) - 8)
        if heights.count > 1 { heights[heights.count - 1] += 8 }
        cache = newCache
        displayedNewest = !store.hasNewer
        entries = next
        let ids = next.map(\.id), oldIds = old.map(\.id)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            column.width = width
            if old.isEmpty {
                table.reloadData()
            } else {
                let difference = ids.difference(from: oldIds)
                if !difference.isEmpty {
                    table.beginUpdates()
                    for change in difference {
                        switch change {
                        case .remove(let offset, _, _): table.removeRows(at: [offset], withAnimation: [])
                        case .insert(let offset, _, _): table.insertRows(at: [offset], withAnimation: [])
                        }
                    }
                    table.endUpdates()
                }
                let previous = Dictionary(uniqueKeysWithValues: zip(oldIds, oldHeights))
                let changed = IndexSet(next.indices.filter { previous[ids[$0]] != heights[$0] })
                if !changed.isEmpty { table.noteHeightOfRows(withIndexesChanged: changed) }
                for index in visibleRows() where needsRebind.contains(ids[index]) {
                    guard let layout = cache[ids[index]]?.layout,
                        let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView
                    else { continue }
                    cell.show(layout)
                }
            }
            table.layoutSubtreeIfNeeded()
            guard viewport.width > 0, viewport.height > 0 else { return }
            if let id = pendingJump, let index = next.firstIndex(where: { $0.messageId == id }) {
                pendingJump = nil
                scrollTo(y: table.rect(ofRow: index).midY - viewport.height / 2)
            } else if let id = pendingJump, store.loadedAnchor == id {
                pendingJump = nil
                restore(anchor)
            } else if followsLatest, !store.hasNewer {
                followsLatest = false
                restore(.bottom)
            } else {
                restore(anchor)
            }
        }
        if case .rows = anchor, newestWasLoaded, let last = oldLast, let at = next.firstIndex(where: { $0.messageId == last }),
            !store.hasNewer
        {
            arrivals.formUnion(
                next.suffix(from: next.index(after: at)).compactMap { $0.message?.isOutgoing == false ? $0.messageId : nil })
        }
        updateControls()
    }

    private func visibleRows() -> Range<Int> {
        let range = table.rows(in: scroll.documentVisibleRect)
        guard range.location != NSNotFound, range.location < entries.count else { return 0..<0 }
        return range.location..<min(entries.count, NSMaxRange(range))
    }

    private var atBottom: Bool {
        table.bounds.maxY - (scroll.documentVisibleRect.maxY - insets.bottom) <= 2
    }

    private func anchor() -> Anchor {
        guard viewport.width > 0, viewport.height > 0, !entries.isEmpty, !(atBottom && displayedNewest) else { return .bottom }
        let top = scroll.documentVisibleRect.minY + insets.top
        let neighbors = visibleRows().compactMap { index -> (String, CGFloat)? in
            let entry = entries[index]
            guard entry.messageId != nil else { return nil }
            return (entry.id, table.rect(ofRow: index).minY - top)
        }
        return .rows(neighbors)
    }

    /// Puts document `y` at the top of the visible part, below the floating header.
    private func scrollTo(y: CGFloat) {
        let lowest = table.bounds.height + insets.bottom - scroll.contentSize.height
        let origin = max(-insets.top, min(y - insets.top, lowest))
        scroll.contentView.scroll(to: CGPoint(x: 0, y: origin))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func restore(_ anchor: Anchor) {
        switch anchor {
        case .bottom: scrollTo(y: table.bounds.height)
        case .rows(let neighbors):
            for (id, offset) in neighbors {
                if let index = entries.firstIndex(where: { $0.id == id }) {
                    scrollTo(y: table.rect(ofRow: index).minY - offset)
                    return
                }
            }
        }
    }

    @objc private func scrolled() {
        guard !mutating, resizing == nil, viewport == visibleSize, window != nil else { return }
        updateControls()
        guard store.historyReadError == nil, pendingJump == nil, !followsLatest else { return }
        let visible = scroll.documentVisibleRect
        if visible.minY < viewport.height, store.hasOlder, let first = store.oldestPageId, lastOldEdge != first {
            lastOldEdge = first
            store.loadOlder()
        } else if table.bounds.height - visible.maxY < viewport.height, store.hasNewer,
            let last = store.newestPageId, lastNewEdge != last
        {
            lastNewEdge = last
            store.loadNewer()
        }
    }

    private func updateControls() {
        updatePlayback()
        let visible = visibleRows()
        store.protectVisible(Set(visible.compactMap { entries[$0].messageId }))
        if atBottom && !store.hasNewer { arrivals.removeAll() }
        latestBox.isHidden = atBottom && !store.hasNewer
        let waiting = max(arrivals.count, store.hasNewer ? store.chat?.freshMessageCounter ?? 0 : 0)
        latestCount.count = latestBox.isHidden ? 0 : waiting
        var below = scroll.documentVisibleRect
        below.origin.y += insets.top
        let first = table.rows(in: below).location
        if first != NSNotFound, entries.indices.contains(first), case .item(.message(let m, _, _, _, _, _)) = entries[first] {
            day.stringValue = HistoryItem.dateLabel(m.sortDate)
            dayPill.isHidden = false
        } else {
            dayPill.isHidden = true
        }
        latest.contentTintColor = .labelColor
        day.textColor = style.pillText
        dayPill.layer?.backgroundColor = (palette?.datePill ?? style.pill).cgColor
        layoutControls()
    }

    private func layoutControls() {
        // Date capsule: text + 16 wide, text + 6 tall, centred in a 30 pt band below the header.
        let label = day.intrinsicContentSize
        let pill = CGSize(width: ceil(label.width) + 16, height: ceil(label.height) + 6)
        dayPill.frame = CGRect(
            x: floor((bounds.width - pill.width) / 2), y: floor(bounds.height - insets.top - 15 - pill.height / 2),
            width: pill.width, height: pill.height)
        dayPill.layer?.cornerRadius = pill.height / 2
        day.frame = CGRect(x: 0, y: 3, width: pill.width, height: ceil(label.height))
        latestBox.frame = CGRect(x: bounds.width - 12 - 40, y: insets.bottom + 18, width: 40, height: 40)
        latestGlass.frame = latestBox.bounds
        let badge = latestCount.fittingSize
        latestCount.frame = CGRect(
            x: latestBox.frame.midX - badge.width / 2, y: latestBox.frame.maxY - badge.height / 2,
            width: badge.width, height: badge.height)
    }

    func incoming(_ id: Int) {
        guard !entries.isEmpty, !displayedNewest || !atBottom else { return }
        arrivals.insert(id)
        if unreadId == nil { unreadId = id }
        updateControls()
    }

    func mediaFrame(for id: Int) -> CGRect {
        guard let index = entries.firstIndex(where: { $0.messageId == id }),
            let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView,
            let box = cell.row?.imageRect ?? cell.row?.symbol?.rect
        else { return .zero }
        return cell.screenFrame(for: box)
    }

    func jump(to id: Int) {
        pendingJump = id
        followsLatest = false
        if entries.contains(where: { $0.messageId == id }) { update() } else { store.include(id) }
    }

    @objc func jumpToLatest() {
        pendingJump = nil
        followsLatest = true
        store.showNewest()
        update()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { heights.indices.contains(row) ? heights[row] : 1 }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row), let layout = cache[entries[row].id]?.layout else { return nil }
        let cell = table.makeView(withIdentifier: ChatRowView.reuse, owner: nil) as? ChatRowView ?? ChatRowView()
        cell.onAction = onAction
        cell.contextMenu = contextMenu
        cell.player = player
        cell.show(layout)
        return cell
    }
}

@MainActor
private final class ChatMessageTable: NSTableView {
    var onType: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .function]).isEmpty,
            let characters = event.characters, !characters.isEmpty,
            characters.rangeOfCharacter(from: .controlCharacters) == nil,
            onType?(event) == true
        else { super.keyDown(with: event); return }
    }
}
