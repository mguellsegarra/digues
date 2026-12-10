import AppKit

/// The composer and reaction menu share the searchable Unicode grid.
@MainActor
final class ChatMediaPicker: NSViewController, NSSearchFieldDelegate {
    private let tabs: NSSegmentedControl
    private let emoji: MacReactionPicker
    private let stickers: ChatStickerGrid
    private let search = NSSearchField()
    private let gifs = ChatAutocompleteView()
    var onResize: ((CGSize) -> Void)?
    private let emojiOnly: Bool

    init(
        store: ChatStore, emojiOnly: Bool, accent: NSColor, insert: @escaping (String) -> Void,
        sendSticker: @escaping (OutgoingAttachment) -> Void, sendGIF: @escaping (InlineResult) -> Void
    ) {
        self.emojiOnly = emojiOnly
        emoji = MacReactionPicker(choose: insert)
        stickers = ChatStickerGrid(store: store, send: sendSticker)
        tabs = NSSegmentedControl(
            labels: [String(localized: "Emoji"), String(localized: "Stickers"), String(localized: "GIFs")],
            trackingMode: .selectOne, target: nil, action: nil)
        super.init(nibName: nil, bundle: nil)
        tabs.target = self
        tabs.action = #selector(changeTab)
        tabs.selectedSegment = 0
        search.placeholderString = String(localized: "GIF Search")
        search.setAccessibilityLabel(String(localized: "GIF Search"))
        search.delegate = self
        gifs.accent = accent
        gifs.onResult = { _, result in sendGIF(result) }
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = FlippedView()
        for child in [tabs, emoji, stickers, search, gifs] as [NSView] { root.addSubview(child) }
        view = root
        tabs.isHidden = emojiOnly
        changeTab()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !emojiOnly { stickers.loadStickers() }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        gifs.update(nil)
    }

    @objc private func changeTab() {
        let tab = tabs.selectedSegment
        let width: CGFloat = 340
        let top: CGFloat = emojiOnly ? 8 : 44
        let height: CGFloat = tab == 2 ? 208 : 324
        preferredContentSize = NSSize(width: width, height: height)
        onResize?(preferredContentSize)
        view.setFrameSize(preferredContentSize)
        tabs.sizeToFit()
        tabs.setFrameOrigin(NSPoint(x: floor((width - tabs.frame.width) / 2), y: 10))
        let page = CGRect(x: 8, y: top, width: width - 16, height: height - top - 8)
        emoji.frame = page
        stickers.frame = page
        search.frame = CGRect(x: 12, y: top, width: width - 24, height: 24)
        gifs.frame = CGRect(x: 12, y: search.frame.maxY + 8, width: search.frame.width, height: 116)
        emoji.isHidden = tab != 0
        stickers.isHidden = tab != 1
        search.isHidden = tab != 2
        if tab == 1 { stickers.loadStickers() }
        gifs.update(tab == 2 ? .inline(.init(kind: .gif, query: search.stringValue)) : nil)
        if tab == 2 { view.window?.makeFirstResponder(search) }
    }

    func controlTextDidChange(_ obj: Notification) {
        gifs.update(.inline(.init(kind: .gif, query: search.stringValue)))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(moveUp(_:)), #selector(moveDown(_:)), #selector(insertNewline(_:)): return gifs.handle(command)
        default: return false
        }
    }
}

@MainActor
private final class ChatStickerGrid: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private struct Group {
        let title: String
        let items: [OutgoingAttachment]
    }
    private let store: ChatStore
    private let send: (OutgoingAttachment) -> Void
    private let packs = NSPopUpButton()
    private let scroll = NSScrollView()
    private let grid = NSCollectionView()
    private let empty = NSTextField(labelWithString: String(localized: "No Results"))
    private var groups: [Group] = []
    private var waiting: [StickerTile] = []
    private var thumbnails: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var items: [OutgoingAttachment] {
        groups.indices.contains(packs.indexOfSelectedItem) ? groups[packs.indexOfSelectedItem].items : []
    }
    override var isFlipped: Bool { true }

    init(store: ChatStore, send: @escaping (OutgoingAttachment) -> Void) {
        self.store = store
        self.send = send
        super.init(frame: .zero)
        packs.target = self
        packs.action = #selector(changePack)
        packs.setAccessibilityLabel(String(localized: "Stickers"))
        let flow = NSCollectionViewFlowLayout()
        flow.itemSize = NSSize(width: 56, height: 56)
        flow.minimumInteritemSpacing = 4
        flow.minimumLineSpacing = 4
        grid.collectionViewLayout = flow
        grid.backgroundColors = [.clear]
        grid.dataSource = self
        grid.delegate = self
        grid.register(StickerTile.self, forItemWithIdentifier: StickerTile.id)
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.isHidden = true
        for child in [packs, scroll, empty] as [NSView] { addSubview(child) }
    }

    required init?(coder: NSCoder) { nil }

    func loadStickers() {
        guard loading == nil else { return }
        let library = StickerLibrary.shared
        func groupsForPacks() -> [Group] {
            library.packs.map { pack in
                Group(
                    title: pack.name,
                    items: pack.stickers.map {
                        OutgoingAttachment(
                            url: URL(fileURLWithPath: library.path($0)), viewtype: "Sticker", filename: $0.displayName)
                    })
            }
        }
        let warm = groupsForPacks()
        if !warm.isEmpty { show(warm) }
        loading = Task { [weak self, store] in
            async let files = store.stickersInChats(chatId: store.chatId)
            await library.reload().value
            let paths = await files
            guard !Task.isCancelled, let self else { return }
            var sections = groupsForPacks()
            if !paths.isEmpty {
                sections.append(
                    Group(
                        title: String(localized: "From Chats"),
                        items: paths.map {
                            let url = URL(fileURLWithPath: $0)
                            return OutgoingAttachment(url: url, viewtype: "Sticker", filename: url.lastPathComponent)
                        }))
            }
            show(sections)
        }
    }

    private func show(_ sections: [Group]) {
        let index = max(0, packs.indexOfSelectedItem)
        groups = sections
        packs.removeAllItems()
        for section in sections { packs.menu?.addItem(withTitle: section.title, action: nil, keyEquivalent: "") }
        if !sections.isEmpty { packs.selectItem(at: min(index, sections.count - 1)) }
        packs.isHidden = sections.isEmpty
        empty.isHidden = !sections.isEmpty
        changePack()
    }

    @objc private func changePack() {
        grid.reloadData()
        scroll.contentView.scroll(to: .zero)
    }

    override func layout() {
        super.layout()
        packs.frame = CGRect(x: 4, y: 2, width: bounds.width - 8, height: 26)
        scroll.frame = CGRect(x: 8, y: 36, width: bounds.width - 16, height: max(0, bounds.height - 40))
        empty.frame = CGRect(x: 0, y: bounds.midY - 10, width: bounds.width, height: 20)
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        collectionView.makeItem(withIdentifier: StickerTile.id, for: path)
    }

    func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt path: IndexPath
    ) {
        guard let cell = item as? StickerTile, cell.show(items[path.item], send: send) else { return }
        waiting.append(cell)
        guard thumbnails == nil else { return }
        thumbnails = Task { [weak self] in
            while !Task.isCancelled, let cell = self?.waiting.popLast() { await cell.loadThumbnail() }
            self?.thumbnails = nil
        }
    }

    func collectionView(
        _ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt path: IndexPath
    ) {
        waiting.removeAll { $0 === item }
        item.representedObject = nil
    }

    isolated deinit { loading?.cancel(); thumbnails?.cancel() }
}

@MainActor
private final class StickerTile: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("stickerTile")
    private let button = NSButton()
    private var pick: (() -> Void)?

    override func loadView() {
        button.isBordered = false
        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyUpOrDown
        button.target = self
        button.action = #selector(choose)
        view = button
    }

    func show(_ item: OutgoingAttachment, send: @escaping (OutgoingAttachment) -> Void) -> Bool {
        let path = item.url.path
        representedObject = path
        pick = { send(item) }
        button.setAccessibilityLabel(String(localized: "Sticker"))
        button.setAccessibilityValue(item.filename)
        button.image = ChatThumbnails.cached(path).map { NSImage(cgImage: $0, size: .zero) }
        return button.image == nil
    }

    func loadThumbnail() async {
        guard let path = representedObject as? String else { return }
        let pixels = await ChatThumbnails.load(path, video: false)
        guard !Task.isCancelled, representedObject as? String == path else { return }
        button.image = pixels.map { NSImage(cgImage: $0, size: .zero) }
    }

    @objc private func choose() { pick?() }
}
