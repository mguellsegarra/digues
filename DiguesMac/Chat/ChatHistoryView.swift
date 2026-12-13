import AppKit
import Chatmail

@MainActor
final class ChatHistoryView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private enum Anchor {
        case bottom
        case rows([(String, CGFloat)])
    }

    private struct Measured {
        var width: CGFloat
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
    private var selection = ChatMessageSelection()
    var selectionChanged: ((Int) -> Void)?
    var isSelectingMessages: Bool { !selection.ids.isEmpty }
    var selectedMessages: [ChatMessage] { store.messages.filter { selection.ids.contains($0.id) } }
    var onAccent: ((NSColor) -> Void)?
    var onAction: ((ChatMessage, ChatRowAction) -> Void)?
    var onReply: ((ChatMessage) -> Void)?
    var contextMenu: ((ChatMessage, URL?, CGPoint) -> Void)?
    /// The profile's own name, for our quotes and `/me` actions.
    var selfName: () -> String? = { nil }
    let player = ChatVoicePlayer()
    weak var locations: ChatLocations?
    private let store: ChatStore
    private let table = ChatMessageTable()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("message"))
    private let scroll = OverlayScrollView()
    private let day = ChatFloatingDate()
    private let latestGlass = NSGlassEffectView.chatChrome()
    // A hidden glass view still draws its glass; hiding its container hides both.
    private let latestBox = NSView()
    private let latest = ChatHistoryButton()
    private let latestCount = UnreadBadge()
    let activityButtons = ActivityJumpButtons()
    /// Room the floating header and composer take at the top and bottom; the rows scroll underneath.
    private var insets = NSEdgeInsets()
    private var style = ChatRowStyle()
    private var entries: [ChatHistoryEntry] = []
    private var cache: [String: Measured] = [:]
    /// Links with no stored preview, so each update doesn't look for their file again.
    private var previewMisses: Set<URL> = []
    private var heights: [CGFloat] = []
    private var loop: ObservationLoop?
    private var viewport = CGSize.zero
    private var resizing: Anchor?
    private var mutating = false
    private var unreadId: Int?
    private var needsOpeningPosition = true
    private var hasBound = false
    private var pendingJump: Int?
    private var flashOnDisplay: Int?
    private var arrivalsOnDisplay: Set<String> = []
    private var arrivalMotion: (shift: CGFloat, sent: Bool) = (0, false)
    /// The composer's text field in window coordinates, where a sent bubble starts its flight.
    var composerField: () -> CGRect? = { nil }
    private var scrollMotion: (start: CGFloat, end: CGFloat, began: CFTimeInterval, message: Int?)?
    private var scrollTimer: Timer?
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
        addSubview(day)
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
        addSubview(activityButtons)
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(stopScrollMotion), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        NotificationCenter.default.addObserver(
            self, selector: #selector(userScrolled), name: NSScrollView.didLiveScrollNotification, object: scroll)
    }

    required init?(coder: NSCoder) { nil }

    func prepareWallpaper() async {
        async let prepared: Void = wallpaper.prepareForDisplay()
        await prepareUnreadBoundary()
        await prepared
    }

    /// A large unread backlog can start before the preloaded page. Find its boundary before the pane is presented.
    private func prepareUnreadBoundary() async {
        guard store.loadedAnchor == nil, !store.hasNewer, store.hasOlder, let count = store.chat?.freshMessageCounter,
            count > 0
        else { return }
        func freshIds() -> [Int] { store.messages.compactMap { !$0.isOutgoing && $0.state == 10 ? $0.id : nil } }
        var known = Set(freshIds())
        guard known.count < count else { return }
        while known.count < count, store.hasOlder, store.historyReadError == nil, let previous = store.oldestPageId {
            store.loadOlder()
            await store.loadNow()
            guard !Task.isCancelled, store.loadedAnchor == nil, pendingJump == nil, !followsLatest else { return }
            guard store.oldestPageId != previous else { break }
            let fresh = freshIds()
            known.formUnion(fresh)
            if let first = fresh.first { unreadId = first }
        }
        needsOpeningPosition = true
        update()
    }

    func bind() {
        hasBound = true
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
            _ = PowerSaving.shared.allows(.stickerAnimations)
            self?.updatePlayback()
        }
    }

    isolated deinit { loop?.cancel(); themeLoop?.cancel(); playbackLoop?.cancel() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopScrollMotion() }
        updatePlayback()
    }

    private func updatePlayback() {
        let visible =
            window == nil
            ? []
            : Set(
                visibleRows().compactMap { index -> ChatRowView? in
                    guard entries[index].hasInlinePlayback else { return nil }
                    return table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView
                })
        for cell in playingCells.subtracting(visible) { cell.setInlinePlayback(false) }
        for cell in visible { cell.setInlinePlayback(true) }
        playingCells = visible
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        guard entries.indices.contains(row), entries[row].hasInlinePlayback,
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
        style.mediaPill = NSColor(next.bubbles.mediaOverlayPillBackground)
        style.mediaPillText = NSColor(next.bubbles.mediaOverlayPillText)
        style.unreadBar = reference?.unreadBar ?? NSColor(next.bubbles.unreadBannerBackground)
        style.unreadText = reference?.unreadText ?? NSColor(next.bubbles.unreadBannerText)
        style.incomingSelection = reference?.incomingSelection ?? .selectedTextBackgroundColor
        style.outgoingSelection = reference?.outgoingSelection ?? .selectedTextBackgroundColor
        style.plainSelection = reference?.plainSelection ?? .selectedTextBackgroundColor
        style.peerNames = reference?.peerNames ?? next.bubbles.groupAuthorPalette.map(NSColor.init)
        style.voiceTheme = next
        style.isDark = dark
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

    func select(_ message: ChatMessage, modifiers: NSEvent.ModifierFlags = []) {
        let order = entries.filter { $0.message != nil }.flatMap(\.messageIds).filter { $0 > 0 }
        selection.click(message.id, in: order, extending: modifiers.contains(.shift), adding: modifiers.contains(.command))
        refreshSelection()
    }

    func cancelSelection() {
        guard !selection.ids.isEmpty else { return }
        selection = ChatMessageSelection()
        refreshSelection()
    }

    func deselectMessages(_ ids: [Int]) {
        guard !selection.ids.isDisjoint(with: ids) else { return }
        selection.retain(selection.ids.subtracting(ids))
        refreshSelection()
    }

    private func refreshSelection() {
        for index in visibleRows() {
            if let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView {
                cell.showSelection(selection.ids)
            }
        }
        selectionChanged?(selection.ids.count)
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

    private var visibleHistory: CGRect {
        CGRect(x: 0, y: scroll.documentVisibleRect.minY + insets.top, width: visibleSize.width, height: visibleSize.height)
    }

    var lastVisibleEditableMessage: ChatMessage? {
        guard displayedNewest, !store.hasNewer, atBottom, visibleHistory.height > 0 else { return nil }
        return rows(in: visibleHistory).reversed().lazy.compactMap { self.entries[$0].message }.first {
            $0.id > 0 && $0.isOutgoing && $0.viewType == "Text" && !$0.isInfo && $0.systemMessageType == "Unknown"
        }
    }

    func scrollLine(older: Bool) {
        let base = scrollMotion?.end ?? visibleHistory.minY
        pendingJump = nil
        followsLatest = false
        move(to: base + (older ? -30 : 30))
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
        if !selection.ids.isEmpty {
            let old = selection.ids
            selection.retain(Set(store.messages.map(\.id)))
            if selection.ids != old { refreshSelection() }
        }
        let items = store.historyItems
        let opening = hasBound && needsOpeningPosition && store.chat != nil && (store.historyReadError == nil || !items.isEmpty)
        if opening, unreadId == nil {
            unreadId = store.messages.first(where: { !$0.isOutgoing && $0.state == 10 })?.id
        }
        var next: [ChatHistoryEntry] = [.spacer]
        for item in items {
            if let unreadId, item.messageIds.contains(unreadId) { next.append(.unread) }
            next.append(.item(item))
        }
        let anchor = saved ?? self.anchor()
        let old = entries, oldCache = cache, oldHeights = heights
        let newestWasLoaded = displayedNewest
        let appended: ArraySlice<ChatHistoryEntry>
        if newestWasLoaded, !store.hasNewer, let last = old.last?.id, last != next.last?.id,
            let index = next.lastIndex(where: { $0.id == last })
        {
            appended = next.suffix(from: index + 1)
        } else {
            appended = []
        }
        let nextIds = Set(next.map(\.id))
        // Rows only went away (a deletion): the rest glide into the gap.
        let removal = !old.isEmpty && nextIds.isSubset(of: old.map(\.id)) && nextIds.count < old.count
        let animate =
            (!appended.isEmpty || removal) && !needsOpeningPosition && pendingJump == nil && scrollMotion == nil
            && window != nil && !PowerSaving.reducesMotion
        var oldPositions: [String: CGFloat] = [:]
        if animate {
            for index in visibleRows() {
                let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView
                oldPositions[old[index].id] = table.rect(ofRow: index).minY - visibleHistory.minY + (cell?.arrivalOffset ?? 0)
            }
        }
        mutating = true
        defer { mutating = false }
        let width = max(1, scroll.contentSize.width)
        var newCache: [String: Measured] = [:]
        var needsRebind: Set<String> = []
        let largeEmoji = MediaPreferences.showsLargeEmoji
        let previews = LinkPreviewStore.isEnabled
        let calls = store.calls
        let reactors = store.reactors
        // shortcut: a quote of our own message outside the loaded page keeps core's "Me", until quotes carry a sender id.
        let ownIds = Set(store.messages.lazy.filter { $0.sender.id == 1 }.map(\.id))
        let media = Dictionary(
            uniqueKeysWithValues: store.messages.compactMap { message -> (Int, ChatRowOptions.QuotedMedia)? in
                guard ["Image", "Gif", "Sticker", "Video"].contains(message.viewType) else { return nil }
                return (message.id, .init(file: message.file, isVideo: message.viewType == "Video"))
            })
        heights = next.map { entry in
            let group: Bool
            if case .item(.message(_, _, _, _, let column, _, _)) = entry { group = column } else { group = false }
            let available = entry == .unread ? max(1, width - 20) : ChatRowLayout.textWidth(pane: width, group: group)
            var options = ChatRowOptions()
            if let message = entry.message {
                if message.viewType == "Webxdc" {
                    options.webxdc = WebxdcBubble(
                        accountId: store.accountId, messageId: message.id,
                        isPack: StickerPackInstall.isPack(message.fileName))
                }
                if message.viewType == "Voice", let file = message.file {
                    options.voice = ChatBubbleVoice.Options(file: file, id: message.id, speed: player.speed)
                }
                options.call = calls[message.id]
                for id in entry.messageIds { options.reactors[id] = reactors[id] }
                options.editing = editingId.map { entry.messageIds.contains($0) } ?? false
                options.revealed = revealed.contains(message.id)
                options.query = !searchQuery.isEmpty && message.text.localizedStandardContains(searchQuery) ? searchQuery : ""
                options.selected = selectedHit == message.id
                options.largeEmoji = largeEmoji
                if message.sender.id == 1 { options.selfName = selfName() }
                if let id = entry.quote?.messageId, ownIds.contains(id) { options.quotedSelfName = selfName() }
                if let quote = entry.quote, quote.image == nil, let id = quote.messageId,
                    quote.chatId == nil || quote.chatId == message.chatId
                {
                    options.quotedMedia = media[id]
                    if options.quotedMedia == nil, let previous = oldCache[entry.id],
                        previous.layout.entry.quote == quote
                    {
                        // Keep the reserved thumbnail when the original leaves the loaded page.
                        options.quotedMedia = previous.options.quotedMedia
                    }
                }
                if previews, message.file == nil,
                    !LinkPreviewStore.isHidden(
                        accountId: store.accountId, messageId: message.id,
                        in: store.linkPreviewDefaults)
                {
                    options.preview = MessageLinks.firstWebURL(in: message.text)
                    if let url = options.preview {
                        if let warm = LinkPreviewStore.warm(url) {
                            options.linkPreview = warm
                            // Fetched since: the file exists from now on, also after the memory cache drops it.
                            previewMisses.remove(url)
                        } else if !previewMisses.contains(url) {
                            options.linkPreview = LinkPreviewStore.cached(url)
                            if options.linkPreview == nil { previewMisses.insert(url) }
                        }
                    }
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
        var landed: Int?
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
                    cell.showSelection(selection.ids)
                }
            }
            table.layoutSubtreeIfNeeded()
            guard viewport.width > 0, viewport.height > 0 else { return }
            if opening { needsOpeningPosition = false }
            if let id = pendingJump, let index = next.firstIndex(where: { $0.messageIds.contains(id) }) {
                pendingJump = nil
                scrollTo(y: table.rect(ofRow: index).midY - viewport.height / 2)
                landed = id
            } else if let id = pendingJump, store.loadedAnchor == id {
                pendingJump = nil
                restore(anchor)
            } else if followsLatest, !store.hasNewer {
                followsLatest = false
                restore(.bottom)
            } else if opening, let index = next.firstIndex(of: .unread) {
                scrollTo(y: table.rect(ofRow: index).minY)
            } else {
                restore(anchor)
            }
        }
        if let landed { flash(landed) }
        if animate {
            let inserted = Set(appended.filter { $0.message != nil }.map(\.id)).subtracting(oldIds)
            let sent = appended.contains { $0.message?.isOutgoing == true && inserted.contains($0.id) }
            let visible = rows(in: visibleHistory)
            let moved = visible.lazy.compactMap { index in
                oldPositions[ids[index]].map { $0 - (self.table.rect(ofRow: index).minY - self.visibleHistory.minY) }
            }
            .first
            let shift = moved ?? next.indices.filter { inserted.contains(ids[$0]) }.reduce(0) { $0 + heights[$1] }
            arrivalMotion = (shift, sent)
            for index in visible {
                let id = ids[index]
                if inserted.contains(id) {
                    arrivalsOnDisplay.insert(id)
                    table.view(atColumn: 0, row: index, makeIfNecessary: false)?.needsDisplay = true
                } else if let y = oldPositions[id],
                    let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView
                {
                    cell.animateDisplacement(from: y - (table.rect(ofRow: index).minY - visibleHistory.minY), sent: sent)
                }
            }
        }
        if case .rows = anchor {
            arrivals.formUnion(appended.filter { $0.message?.isOutgoing == false }.flatMap(\.messageIds))
        }
        updateControls()
    }

    /// Messages the user can see now: the window is key and the row is not under the header or composer.
    var seenIds: Set<Int> {
        guard store.isVisible, window != nil else { return [] }
        return Set(rows(in: visibleHistory).flatMap { entries[$0].messageIds })
    }

    private func visibleRows() -> Range<Int> {
        rows(in: scroll.documentVisibleRect)
    }

    private func rows(in rect: CGRect) -> Range<Int> {
        let range = table.rows(in: rect)
        guard range.location != NSNotFound, range.location < entries.count else { return 0..<0 }
        return range.location..<min(entries.count, NSMaxRange(range))
    }

    private var atBottom: Bool {
        table.bounds.maxY - (scroll.documentVisibleRect.maxY - insets.bottom) <= 2
    }

    private func anchor() -> Anchor {
        guard viewport.width > 0, viewport.height > 0, !entries.isEmpty, !(atBottom && displayedNewest) else { return .bottom }
        // Keep the row's position in the window when a floating bar changes the top inset.
        let top = scroll.documentVisibleRect.minY
        let neighbors = rows(in: visibleHistory).compactMap { index -> (String, CGFloat)? in
            let entry = entries[index]
            guard entry.messageId != nil || entry == .unread else { return nil }
            return (entry.id, table.rect(ofRow: index).minY - top)
        }
        return .rows(neighbors)
    }

    /// Puts document `y` at the top of the visible part, below the floating header.
    private func scrollTo(y: CGFloat) {
        scroll.contentView.scroll(to: CGPoint(x: 0, y: clampedTop(y) - insets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func clampedTop(_ y: CGFloat) -> CGFloat { max(0, min(y, table.bounds.height - visibleSize.height)) }

    private func restore(_ anchor: Anchor) {
        switch anchor {
        case .bottom: scrollTo(y: table.bounds.height)
        case .rows(let neighbors):
            for (id, offset) in neighbors {
                if let index = entries.firstIndex(where: { $0.id == id }) {
                    scrollTo(y: table.rect(ofRow: index).minY - offset + insets.top)
                    return
                }
            }
        }
    }

    @objc private func scrolled() {
        guard !mutating, resizing == nil, viewport == visibleSize, window != nil else { return }
        updateControls()
        guard store.historyReadError == nil, pendingJump == nil, scrollMotion == nil, !followsLatest else { return }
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

    @objc private func userScrolled() {
        stopScrollMotion()
        day.didScroll()
    }

    private func updateControls() {
        updatePlayback()
        if flashOnDisplay != nil || !arrivalsOnDisplay.isEmpty {
            let visible = rows(in: visibleHistory).map { entries[$0] }
            arrivalsOnDisplay.formIntersection(visible.map(\.id))
            if let id = flashOnDisplay, !visible.contains(where: { $0.messageIds.contains(id) }) { flashOnDisplay = nil }
        }
        let visible = visibleRows()
        store.protectVisible(Set(visible.flatMap { entries[$0].messageIds }))
        activityButtons.markSeen(seenIds)
        if atBottom && !store.hasNewer { arrivals.removeAll() }
        latestBox.isHidden = atBottom && !store.hasNewer
        let waiting = max(arrivals.count, store.hasNewer ? store.chat?.freshMessageCounter ?? 0 : 0)
        latestCount.count = latestBox.isHidden ? 0 : waiting
        let first = table.rows(in: visibleHistory).location
        let date = entries.indices.contains(first) ? entries[first].message?.sortDate : nil
        day.show(date.map { HistoryItem.dateLabel($0) }, background: palette?.datePill ?? style.pill, text: style.pillText)
        latest.contentTintColor = .labelColor
        layoutControls()
    }

    private func layoutControls() {
        day.place(in: bounds, topInset: insets.top)
        latestBox.frame = CGRect(x: bounds.width - 12 - 40, y: insets.bottom + 18, width: 40, height: 40)
        let right = latestBox.isHidden ? bounds.maxX - 12 : latestBox.frame.minX - 8
        activityButtons.frame = CGRect(x: right - 88, y: latestBox.frame.minY, width: 88, height: 52)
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
        guard let index = entries.firstIndex(where: { $0.messageIds.contains(id) }),
            let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ChatRowView,
            let box = cell.row?.mediaTiles.first(where: { $0.message.id == id })?.rect ?? cell.row?.symbol?.rect
        else { return .zero }
        return cell.screenFrame(for: box)
    }

    func jump(to id: Int) {
        stopScrollMotion()
        flashOnDisplay = nil
        followsLatest = false
        if viewport.height > 0, let index = entries.firstIndex(where: { $0.messageIds.contains(id) }) {
            pendingJump = nil
            move(to: table.rect(ofRow: index).midY - viewport.height / 2, message: id)
        } else {
            pendingJump = id
            store.include(id)
        }
    }

    @objc func jumpToLatest() {
        stopScrollMotion()
        flashOnDisplay = nil
        pendingJump = nil
        followsLatest = true
        store.showNewest()
        update()
    }

    private func flash(_ id: Int) {
        guard let index = entries.firstIndex(where: { $0.messageIds.contains(id) }) else { return }
        flashOnDisplay = id
        table.view(atColumn: 0, row: index, makeIfNecessary: false)?.needsDisplay = true
    }

    private func willDisplay(_ cell: ChatRowView) {
        guard flashOnDisplay != nil || !arrivalsOnDisplay.isEmpty,
            let entry = cell.row?.entry, entry.messageId != nil, cell.window?.isVisible == true,
            !cell.isHiddenOrHasHiddenAncestor,
            visibleHistory.intersects(cell.convert(cell.bounds, to: table))
        else { return }
        if arrivalsOnDisplay.remove(entry.id) != nil {
            let sent = arrivalMotion.sent
            cell.animateArrival(
                shift: arrivalMotion.shift, sent: sent,
                field: sent && entry.message?.isOutgoing == true ? composerField() : nil)
        }
        if let flashOnDisplay, entry.messageIds.contains(flashOnDisplay) {
            self.flashOnDisplay = nil
            cell.flash(MacPalette.focus)
        }
    }

    private func move(to y: CGFloat, message: Int? = nil) {
        stopScrollMotion()
        let start = visibleHistory.minY, end = clampedTop(y)
        guard abs(end - start) > 1, window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            scrollTo(y: end)
            if window != nil, abs(end - start) > 1 { day.didScroll() }
            if let message { flash(message) }
            return
        }
        scrollMotion = (start, end, CACurrentMediaTime(), message)
        let fps = max(60, window?.screen?.maximumFramesPerSecond ?? 60)
        let timer = Timer(
            timeInterval: 1 / Double(fps), target: self, selector: #selector(scrollFrame(_:)), userInfo: nil,
            repeats: true)
        scrollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func scrollFrame(_ timer: Timer) {
        guard timer === scrollTimer, let motion = scrollMotion else { return }
        var end = motion.end
        if let id = motion.message {
            guard let index = entries.firstIndex(where: { $0.messageIds.contains(id) }) else { stopScrollMotion(); return }
            end = clampedTop(table.rect(ofRow: index).midY - viewport.height / 2)
        }
        let t = min(1, max(0, (CACurrentMediaTime() - motion.began) / 0.35))
        let progress = motion.message == nil ? t : t * t * (3 - 2 * t)
        scrollTo(y: motion.start + (end - motion.start) * progress)
        day.didScroll()
        if t >= 1 {
            stopScrollMotion()
            if let id = motion.message { flash(id) }
        }
    }

    @objc private func stopScrollMotion() {
        scrollTimer?.invalidate()
        scrollTimer = nil
        scrollMotion = nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { heights.indices.contains(row) ? heights[row] : 1 }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row), let layout = cache[entries[row].id]?.layout else { return nil }
        let cell = table.makeView(withIdentifier: ChatRowView.reuse, owner: nil) as? ChatRowView ?? ChatRowView()
        cell.locations = locations
        cell.onAction = onAction
        cell.onReply = onReply
        cell.selectMessage = { [weak self] in self?.select($0, modifiers: $1) }
        cell.contextMenu = contextMenu
        cell.player = player
        cell.onDisplay = { [weak self] in self?.willDisplay($0) }
        cell.onLinkPreview = { [weak self] in self?.update() }
        cell.onPictureSize = { [weak self, id = entries[row].id] in
            // The row was measured with the fallback size; a width no row has makes the update measure it again.
            self?.cache[id]?.width = -1
            self?.update()
        }
        cell.show(layout)
        cell.showSelection(selection.ids)
        return cell
    }
}

@MainActor
final class ChatHistoryButton: NSButton {
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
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
