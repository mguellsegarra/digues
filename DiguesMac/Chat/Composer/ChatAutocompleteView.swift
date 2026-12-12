import AppKit
import ImageIO

/// Floats over the history; the editor keeps keyboard focus while the selection moves.
@MainActor
final class ChatAutocompleteView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum Content: Equatable {
        case suggestions(MentionRoster.Query, [ComposerSuggestion])
        case inline(InlineQuery)
        case emoji(NSRange, [String])
        /// The user's stickers tagged with the emoji that is the whole text.
        case stickers([Sticker])

        private static var emojiToken: Regex<(Substring, Substring, Substring)> { /(?:^|\s)(:([\p{L}]{2,}))$/ }

        static func forInput(
            _ text: String, selection: NSRange, roster: MentionRoster, allowsSearch: Bool, stickers: [Sticker] = [],
            rank: ([ComposerSuggestion]) -> [ComposerSuggestion] = { $0 }
        ) -> Self? {
            guard selection.length == 0 else { return nil }
            if allowsSearch, let query = InlineQuery.parse(text) { return .inline(query) }
            if allowsSearch, !stickers.isEmpty { return .stickers(stickers) }
            if let caret = Range(selection, in: text)?.lowerBound,
                caret == text.endIndex || !text[caret].isLetter,
                let token = text[..<caret].firstMatch(of: emojiToken)
            {
                let hits = Array(EmojiCatalog.search(String(token.2)).prefix(8))
                return hits.isEmpty ? nil : .emoji(NSRange(token.1.startIndex..<caret, in: text), hits)
            }
            guard let query = MentionRoster.query(in: text, caret: selection.location) else { return nil }
            let bots = allowsSearch && NSMaxRange(query.range) == text.utf16.count ? InlineQuery.suggestions(for: text) : []
            let choices = bots.map(ComposerSuggestion.search) + roster.suggestions(for: query.text).map(ComposerSuggestion.member)
            return choices.isEmpty ? nil : .suggestions(query, rank(choices))
        }
    }

    var onSuggestion: ((MentionRoster.Query, ComposerSuggestion) -> Void)?
    var onEmoji: ((NSRange, String) -> Void)?
    var onResult: ((InlineQuery, InlineResult) -> Void)?
    var onSticker: ((Sticker) -> Void)?
    var onResize: (() -> Void)?
    private let search: @Sendable (InlineQuery, Int) async throws -> InlinePage
    private let preview: @Sendable (URL) async throws -> Data
    private let background = NSBox()
    private let scroll = OverlayScrollView()
    private let table = SuggestionTable()
    private let column = NSTableColumn(identifier: .init("suggestion"))
    private let strip = FlippedView()
    private let emojiStrip = EmojiSegments()
    private final class EmojiSegments: NSSegmentedControl {
        override var acceptsFirstResponder: Bool { false }
    }
    private static let emojiWidth: CGFloat = 40
    private let status = NSTextField(labelWithString: "")
    private let attribution = NSTextField(labelWithString: "Powered by GIPHY")
    private var content: Content?
    private var dismissed: Content?
    private var options: [ComposerSuggestion] = []
    private var results: [InlineResult] = []
    private var tiles: [ChatResultTile] = []
    var accent = NSColor.controlAccentColor { didSet { for tile in tiles { tile.layer?.borderColor = accent.cgColor } } }
    private var selection = 0
    private var nextPage: Int?
    private var loadedQuery: InlineQuery?
    private var searchTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private let previews = NSCache<NSURL, CGImage>()
    private static let inset: CGFloat = 6
    private static let rowHeight: CGFloat = 38
    private static let tileHeight: CGFloat = 88
    override var isFlipped: Bool { true }

    init(
        search: @escaping @Sendable (InlineQuery, Int) async throws -> InlinePage = InlineSearch.search,
        preview: @escaping @Sendable (URL) async throws -> Data = InlineSearch.previewData
    ) {
        self.search = search
        self.preview = preview
        super.init(frame: .zero)
        isHidden = true
        background.boxType = .custom
        background.titlePosition = .noTitle
        background.contentViewMargins = .zero
        background.cornerRadius = 12
        background.fillColor = .windowBackgroundColor
        background.borderColor = .separatorColor
        background.borderWidth = 1
        addSubview(background)
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        background.contentView?.addSubview(scroll)
        emojiStrip.target = self
        emojiStrip.action = #selector(clickEmoji)
        emojiStrip.setAccessibilityLabel(String(localized: "Emoji"))
        emojiStrip.segmentStyle = .rounded
        emojiStrip.font = .systemFont(ofSize: 20)
        table.headerView = nil
        table.style = .plain
        table.rowSizeStyle = .custom
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clickSuggestion)
        status.alignment = .center
        status.font = MacTypography.body
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 3
        status.lineBreakMode = .byWordWrapping
        background.contentView?.addSubview(status)
        attribution.font = MacTypography.chatHeaderStatus
        attribution.alignment = .right
        attribution.isHidden = true
        background.contentView?.addSubview(attribution)
        previews.totalCostLimit = 12 << 20
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.contentView.postsBoundsChangedNotifications = true
    }

    required init?(coder: NSCoder) { nil }

    func update(_ next: Content?) {
        guard next != dismissed || next == nil else { return }
        dismissed = nil
        guard next != content else { return }
        let previous = content
        searchTask?.cancel()
        searchTask = nil
        previewTask?.cancel()
        nextPage = nil
        loadedQuery = nil
        content = next
        selection = 0
        options = []
        isHidden = next == nil
        switch next {
        case .emoji(_, let items):
            clearTiles()
            scroll.hasHorizontalScroller = true
            scroll.hasVerticalScroller = false
            emojiStrip.segmentCount = items.count
            for (index, item) in items.enumerated() {
                emojiStrip.setLabel(item, forSegment: index)
                emojiStrip.setWidth(Self.emojiWidth, forSegment: index)
            }
            emojiStrip.sizeToFit()
            scroll.documentView = emojiStrip
            scroll.contentView.scroll(to: .zero)
            select(0)
            status.isHidden = true
        case .suggestions(_, let items):
            clearTiles()
            options = items
            scroll.hasHorizontalScroller = false
            scroll.hasVerticalScroller = true
            scroll.documentView = table
            table.reloadData()
            select(0)
            status.isHidden = true
        case .inline(let query):
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = true
            scroll.documentView = strip
            if case .inline(let old) = previous, old.kind == query.kind {
                // Keep the strip in place while typing, but only the new query's results can be sent.
                for tile in tiles { tile.isEnabled = false }
            } else {
                clearTiles()
            }
            if query.kind == .gif, InlineSearch.provider(for: .gif) == nil {
                showStatus(String(localized: "Set up GIF search in Settings → Privacy and Security"))
            } else if query.kind == .pic && query.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                showStatus(InlineSearch.placeholder(for: .pic))
            } else {
                if tiles.isEmpty { showStatus(String(localized: "Searching")) }
                load(query, page: InlineSearch.firstPage(for: query.kind), first: true)
            }
        case .stickers(let items):
            clearTiles()
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = true
            scroll.documentView = strip
            scroll.contentView.scroll(to: .zero)
            status.isHidden = true
            showStickers(items)
        case nil:
            clearTiles()
        }
        needsLayout = true
        onResize?()
    }

    @discardableResult
    func dismiss() -> Bool {
        guard let content else { return false }
        update(nil)
        dismissed = content
        return true
    }

    func place(above field: CGRect, availableTop: CGFloat) {
        let inset = Self.inset
        let width: CGFloat, height: CGFloat
        switch content {
        case .emoji:
            width = min(field.width, emojiStrip.frame.width + 2 * inset)
            height = emojiStrip.frame.height + 2 * inset
        case .suggestions:
            width = min(field.width, 420)
            height = CGFloat(min(5, options.count)) * Self.rowHeight + 2 * inset
        case .inline, .stickers:
            width = field.width
            height = Self.tileHeight + 2 * inset + (attribution.isHidden ? 0 : 18)
        case nil: return
        }
        let bottom = field.minY - 6, room = max(0, bottom - availableTop)
        frame = CGRect(x: field.minX, y: bottom - min(room, height), width: width, height: min(room, height))
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        let area = background.bounds.insetBy(dx: Self.inset, dy: Self.inset)
        // A closed list has no size; insetting that gives the null rect, whose origin is infinite.
        guard !area.isNull else { return }
        let credit: CGFloat = attribution.isHidden ? 0 : 18
        attribution.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: credit)
        let lines = status.cell?.cellSize(forBounds: area).height ?? 18
        status.frame = CGRect(x: area.minX, y: floor(area.midY - lines / 2), width: area.width, height: lines)
        scroll.frame = CGRect(x: area.minX, y: area.minY + credit, width: area.width, height: max(0, area.height - credit))
        if scroll.documentView === table {
            column.width = scroll.contentSize.width
            table.setFrameSize(CGSize(width: column.width, height: CGFloat(options.count) * Self.rowHeight))
        }
    }

    func handle(_ command: Selector) -> Bool {
        // Return and the arrows keep working on the emoji itself; a sticker is picked with the pointer.
        guard content != nil else { return false }
        if case .stickers = content { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)): select(selection - 1)
        case #selector(NSResponder.moveDown(_:)): select(selection + 1)
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)):
            guard scroll.documentView === emojiStrip || !tiles.isEmpty else { return false }
            select(selection + (command == #selector(NSResponder.moveLeft(_:)) ? -1 : 1))
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertNewline(_:)),
            #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            pick(selection)
        default: return false
        }
        return true
    }

    private func pick(_ index: Int) {
        switch content {
        case .emoji(let range, let items) where items.indices.contains(index): onEmoji?(range, items[index])
        case .suggestions(let query, let items) where items.indices.contains(index): onSuggestion?(query, items[index])
        case .inline(let query) where loadedQuery == query && results.indices.contains(index): onResult?(query, results[index])
        case .stickers(let items) where items.indices.contains(index): onSticker?(items[index])
        default: break
        }
    }

    private func select(_ index: Int) {
        if case .emoji(_, let items) = content {
            selection = min(max(0, index), items.count - 1)
            emojiStrip.selectedSegment = selection
            emojiStrip.scrollToVisible(
                CGRect(x: CGFloat(selection) * Self.emojiWidth, y: 0, width: Self.emojiWidth, height: emojiStrip.bounds.height))
            return
        }
        let count = options.isEmpty ? tiles.count : options.count
        guard count > 0 else { return }
        selection = min(max(0, index), count - 1)
        if !options.isEmpty {
            table.selectRowIndexes([selection], byExtendingSelection: false)
            table.scrollRowToVisible(selection)
        } else {
            for (i, tile) in tiles.enumerated() {
                tile.layer?.borderWidth = i == selection ? 3 : 0
                tile.setAccessibilitySelected(i == selection)
            }
            strip.scrollToVisible(tiles[selection].frame)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { options.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("option")
        let view = tableView.makeView(withIdentifier: identifier, owner: self) as? ChatSuggestionRow ?? ChatSuggestionRow()
        view.identifier = identifier
        view.show(options[row])
        view.onPick = { [weak self, weak view] in
            guard let self, let view else { return }
            pick(table.row(for: view))
        }
        return view
    }

    @objc private func clickEmoji() { pick(emojiStrip.selectedSegment) }
    @objc private func clickSuggestion() { pick(table.clickedRow) }
    @objc private func clickResult(_ sender: NSButton) { pick(sender.tag) }

    @objc private func scrolled() {
        guard case .inline(let query) = content, loadedQuery == query, searchTask == nil, let nextPage,
            strip.visibleRect.maxX + 2 * Self.tileHeight >= strip.bounds.maxX
        else { return }
        load(query, page: nextPage, first: false)
    }

    private func load(_ query: InlineQuery, page: Int, first: Bool) {
        nextPage = nil
        searchTask = Task { [weak self, search] in
            do {
                if first { try await Task.sleep(for: .milliseconds(400)) }
                let batch = try await search(query, page)
                guard !Task.isCancelled, let self, content == .inline(query) else { return }
                if first { clearTiles() }
                loadedQuery = query
                append(batch.results, kind: query.kind, first: first)
                nextPage = batch.next
                searchTask = nil
                if results.isEmpty { showStatus(String(localized: "No Results")) }
            } catch {
                guard !Task.isCancelled, let self, content == .inline(query) else { return }
                searchTask = nil
                if first { showStatus(error.localizedDescription) }
            }
        }
    }

    private func clearTiles() {
        for tile in tiles { tile.removeFromSuperview() }
        tiles.removeAll()
        results.removeAll()
        attribution.isHidden = true
    }

    private func showStatus(_ text: String) {
        clearTiles()
        status.stringValue = text
        status.toolTip = text
        status.isHidden = false
        needsLayout = true
        onResize?()
    }

    private func append(_ batch: [InlineResult], kind: InlineQuery.Kind, first: Bool) {
        var ids = Set(results.map(\.id))
        for result in batch where ids.insert(result.id).inserted {
            let tile = ChatResultTile(
                target: self, action: #selector(clickResult(_:)),
                label: kind == .gif ? String(localized: "GIF") : String(localized: "Photo"))
            tile.layer?.borderColor = accent.cgColor
            let side = Self.tileHeight
            let aspect = result.size.height > 0 && result.size.width > 0 ? result.size.width / result.size.height : 1
            let width = (side * min(1.5, max(0.65, aspect))).rounded()
            tile.frame = CGRect(x: tiles.last.map { $0.frame.maxX + 4 } ?? 0, y: 0, width: width, height: side)
            tile.tag = results.count
            tile.picture.contents = previews.object(forKey: result.preview as NSURL)
            strip.addSubview(tile)
            tiles.append(tile)
            results.append(result)
        }
        strip.setFrameSize(CGSize(width: tiles.last?.frame.maxX ?? 0, height: Self.tileHeight))
        status.isHidden = true
        if case .giphy = InlineSearch.provider(for: kind) { attribution.isHidden = false }
        if !tiles.isEmpty {
            if first { select(0) }
            loadPreviews()
        }
        needsLayout = true
        onResize?()
    }

    private func showStickers(_ items: [Sticker]) {
        let side = Self.tileHeight
        let paths = items.map(StickerLibrary.shared.path)
        for (index, path) in paths.enumerated() {
            let tile = ChatResultTile(target: self, action: #selector(clickResult(_:)), label: String(localized: "Sticker"))
            tile.layer?.borderColor = accent.cgColor
            tile.layer?.backgroundColor = nil
            tile.picture.contentsGravity = .resizeAspect
            tile.picture.contents = ChatThumbnails.cached(path)
            tile.frame = CGRect(x: CGFloat(index) * (side + 4), y: 0, width: side, height: side)
            tile.tag = index
            strip.addSubview(tile)
            tiles.append(tile)
        }
        strip.setFrameSize(CGSize(width: tiles.last?.frame.maxX ?? 0, height: side))
        previewTask = Task { [weak self] in
            for (index, path) in paths.enumerated() where ChatThumbnails.cached(path) == nil {
                let pixels = await ChatThumbnails.load(path, video: false)
                guard !Task.isCancelled, let self, case .stickers = content, tiles.indices.contains(index) else { return }
                tiles[index].picture.contents = pixels
            }
        }
    }

    private func loadPreviews() {
        previewTask?.cancel()
        let missing = results.enumerated().filter { previews.object(forKey: $0.element.preview as NSURL) == nil }
        previewTask = Task { [weak self, preview] in
            await withTaskGroup(of: (Int, URL, CGImage?).self) { [weak self] group in
                var iterator = missing.makeIterator()
                func addNext() {
                    guard !Task.isCancelled, let (index, item) = iterator.next() else { return }
                    group.addTask {
                        let pixels = await Self.thumbnail(for: item.preview, using: preview)
                        return (index, item.preview, pixels)
                    }
                }
                for _ in 0..<4 { addNext() }
                for await (index, url, pixels) in group {
                    guard !Task.isCancelled, let self, results.indices.contains(index), results[index].preview == url else {
                        return
                    }
                    if let pixels {
                        previews.setObject(pixels, forKey: url as NSURL, cost: pixels.bytesPerRow * pixels.height)
                        tiles[index].picture.contents = pixels
                    }
                    addNext()
                }
            }
        }
    }

    @concurrent private static func thumbnail(for url: URL, using preview: @Sendable (URL) async throws -> Data) async -> CGImage?
    {
        guard let data = try? await preview(url), !Task.isCancelled,
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 300,
            ] as CFDictionary)
    }

    isolated deinit { searchTask?.cancel(); previewTask?.cancel() }
}

@MainActor
private final class SuggestionTable: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

@MainActor
private final class ChatResultTile: NSButton {
    let picture = CALayer()

    init(target: AnyObject, action: Selector, label: String) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        refusesFirstResponder = true
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        picture.contentsGravity = .resizeAspectFill
        layer?.addSublayer(picture)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        picture.frame = bounds
    }
}
