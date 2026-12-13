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
        // The panel opens on the tab it was left on.
        tabs.selectedSegment = emojiOnly ? 0 : min(2, max(0, UserDefaults.standard.integer(forKey: Self.tabKey)))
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

    private static let tabKey = "mediaPickerTab"

    @objc private func changeTab() {
        let tab = tabs.selectedSegment
        if !emojiOnly { UserDefaults.standard.set(tab, forKey: Self.tabKey) }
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
private final class ChatStickerGrid: NSView {
    private let store: ChatStore
    private let send: (OutgoingAttachment) -> Void
    private let strip = StickerPackStrip()
    private let grid = StickerGridView(columns: 5, inset: 2)
    private let empty = NSTextField(labelWithString: String(localized: "No Results"))
    private var loading: Task<Void, Never>?
    private let library = StickerLibrary.shared
    override var isFlipped: Bool { true }

    init(store: ChatStore, send: @escaping (OutgoingAttachment) -> Void) {
        self.store = store
        self.send = send
        super.init(frame: .zero)
        grid.onPick = { [weak self] item in self?.pick(item) }
        grid.onTopSection = { [weak self] section in self?.strip.select(section) }
        strip.onSelect = { [weak self] section in self?.grid.scrollTo(section: section) }
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.isHidden = true
        for child in [strip, grid, empty] as [NSView] { addSubview(child) }
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { loading?.cancel() }

    func loadStickers() {
        guard loading == nil else { return }
        // What was sent last time shows now, never under the pointer while choosing.
        library.applyStoredOrder()
        let warm = sections(chatFiles: [])
        if !warm.isEmpty { show(warm) }
        loading = Task { [weak self, store, library] in
            async let files = store.stickersInChats(chatId: store.chatId)
            await library.reload().value
            library.applyStoredOrder()
            let paths = await files
            guard !Task.isCancelled, let self else { return }
            show(sections(chatFiles: paths))
        }
    }

    private func sections(chatFiles: [String]) -> [StickerGridSection] {
        func item(_ sticker: Sticker, in section: String) -> StickerGridItem {
            StickerGridItem(id: "\(section)/\(sticker.fileName)", content: .file(library.path(sticker)), emoji: sticker.emoji)
        }
        var sections: [StickerGridSection] = []
        let recent = library.recentStickers
        if !recent.isEmpty {
            sections.append(
                StickerGridSection(
                    id: "recent", title: String(localized: "Recently Used"), items: recent.map { item($0, in: "recent") }))
        }
        for pack in library.packs {
            sections.append(
                StickerGridSection(
                    id: "pack/\(pack.name)", title: pack.name, items: pack.stickers.map { item($0, in: "pack") }))
        }
        if !chatFiles.isEmpty {
            sections.append(
                StickerGridSection(
                    id: "chats", title: String(localized: "From Chats"),
                    items: chatFiles.map { StickerGridItem(id: "chats/\($0)", content: .file($0), emoji: "") }))
        }
        return sections
    }

    private func show(_ sections: [StickerGridSection]) {
        let same =
            sections.map(\.id) == grid.sections.map(\.id) && sections.map(\.items.count) == grid.sections.map(\.items.count)
        if !same {
            grid.show(sections)
            strip.show(
                sections.map { section in
                    switch section.id {
                    case "recent": .symbol("clock", section.title ?? "")
                    case "chats": .symbol("bubble.left.and.bubble.right", section.title ?? "")
                    default: section.items.first.map { .sticker($0, section.title ?? "") } ?? .symbol("square", "")
                    }
                })
        }
        empty.isHidden = !sections.isEmpty
        strip.isHidden = sections.isEmpty
    }

    private func pick(_ item: StickerGridItem) {
        guard case .file(let path) = item.content else { return }
        let url = URL(fileURLWithPath: path)
        // Library stickers go under their library name, which carries the pack to whoever keeps them.
        let inLibrary = url.deletingLastPathComponent().standardizedFileURL.path == library.directory.standardizedFileURL.path
        if let sticker = Sticker(fileName: url.lastPathComponent), inLibrary {
            library.noteSent(sticker)
            send(OutgoingAttachment(url: url, viewtype: "Sticker", filename: sticker.fileName))
        } else {
            send(OutgoingAttachment(url: url, viewtype: "Sticker", filename: url.lastPathComponent))
        }
    }

    override func layout() {
        super.layout()
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 34)
        grid.frame = CGRect(x: 0, y: 38, width: bounds.width, height: max(0, bounds.height - 38))
        empty.frame = CGRect(x: 0, y: bounds.midY - 10, width: bounds.width, height: 20)
    }
}
