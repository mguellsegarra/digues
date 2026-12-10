import AppKit

@MainActor
final class MacReactionPicker: NSView, NSCollectionViewDataSource, NSSearchFieldDelegate {
    static let width: CGFloat = 304
    private let columns = 8
    private let search = NSSearchField()
    private let category = NSTextField(labelWithString: "")
    private let tabs = NSSegmentedControl()
    private let empty = NSTextField(labelWithString: String(localized: "No Results"))
    private let scroll = NSScrollView()
    private let grid = NSCollectionView()
    private let flow = NSCollectionViewFlowLayout()
    private let reactions: MessageMenuReactions?
    private let choose: (String) -> Void
    private var emoji: [String] = []
    private var cursor: Int? {
        didSet {
            if let oldValue { item(at: oldValue)?.button.isCurrent = false }
            if let cursor { item(at: cursor)?.button.isCurrent = true }
        }
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(reactions: MessageMenuReactions? = nil, choose: @escaping (String) -> Void) {
        self.reactions = reactions
        self.choose = choose
        super.init(frame: .zero)
        search.placeholderString = String(localized: "Search")
        search.setAccessibilityLabel(String(localized: "Search"))
        search.focusRingType = .none
        search.delegate = self
        category.font = MacTypography.chatHeaderTitle
        category.textColor = .secondaryLabelColor
        empty.font = MacTypography.body
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        tabs.trackingMode = .selectOne
        tabs.segmentStyle = .separated
        tabs.segmentCount = EmojiCatalog.categories.count
        tabs.setAccessibilityLabel(String(localized: "Emoji"))
        tabs.target = self
        tabs.action = #selector(changeCategory)
        for (index, group) in EmojiCatalog.categories.enumerated() {
            let name = String(localized: group.title)
            tabs.setImage(NSImage(systemSymbolName: group.symbol, accessibilityDescription: name), forSegment: index)
            tabs.setToolTip(name, forSegment: index)
            tabs.setWidth(32, forSegment: index)
        }
        tabs.selectedSegment = 0
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 2
        grid.collectionViewLayout = flow
        grid.dataSource = self
        grid.backgroundColors = [.clear]
        grid.register(ReactionItem.self, forItemWithIdentifier: ReactionItem.id)
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        for child in [search, category, scroll, tabs, empty] { addSubview(child) }
        reload()
    }

    required init?(coder: NSCoder) { nil }
    func focusSearch() { window?.makeFirstResponder(search) }
    func controlTextDidChange(_ obj: Notification) { reload() }

    @objc private func changeCategory() {
        search.stringValue = ""
        reload()
        window?.makeFirstResponder(self)
    }

    private func reload() {
        cursor = nil
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = EmojiCatalog.categories[tabs.selectedSegment]
        category.stringValue = String(localized: group.title)
        category.isHidden = !query.isEmpty
        tabs.isHidden = !query.isEmpty
        emoji = query.isEmpty ? group.emoji : EmojiCatalog.search(query)
        empty.isHidden = !emoji.isEmpty
        grid.reloadData()
        scroll.contentView.scroll(to: .zero)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        search.frame = CGRect(x: 4, y: 4, width: w - 8, height: 24)
        category.frame = CGRect(x: 8, y: 36, width: w - 16, height: 18)
        let tabSize = tabs.fittingSize
        tabs.frame = CGRect(
            x: floor((w - tabSize.width) / 2), y: bounds.height - tabSize.height - 4,
            width: tabSize.width, height: tabSize.height)
        let top: CGFloat = category.isHidden ? 36 : 58
        let bottom = tabs.isHidden ? bounds.height - 4 : tabs.frame.minY - 8
        scroll.frame = CGRect(x: 0, y: top, width: w, height: max(1, bottom - top))
        let cellWidth = floor(scroll.contentSize.width / CGFloat(columns))
        if flow.itemSize.width != cellWidth { flow.itemSize = CGSize(width: cellWidth, height: 34) }
        empty.frame = CGRect(x: 4, y: scroll.frame.midY - 9, width: w - 8, height: 18)
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { emoji.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: ReactionItem.id, for: path)
        guard let cell = item as? ReactionItem else { return item }
        let value = emoji[path.item]
        cell.button.title = value
        cell.button.isMarked = reactions?.isOwn(value) == true
        cell.button.isCurrent = cursor == path.item
        cell.button.setAccessibilityLabel(value)
        cell.button.setAccessibilityValue(cell.button.isMarked ? 1 : 0)
        cell.button.invoke = { [weak self] in self?.choose(value) }
        return cell
    }

    private func item(at index: Int) -> ReactionItem? {
        grid.item(at: IndexPath(item: index, section: 0)) as? ReactionItem
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        let editing = search.currentEditor() != nil && window?.firstResponder === search.currentEditor()
        if editing, (search.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        if window?.firstResponder === tabs { return false }
        let step: Int
        switch event.keyCode {
        case 36, 76:
            let index = cursor ?? 0
            if emoji.indices.contains(index) { choose(emoji[index]) }
            return true
        case 123, 124:
            guard !editing || search.stringValue.isEmpty else { return false }
            step = event.keyCode == 123 ? -1 : 1
        case 125, 126: step = event.keyCode == 125 ? columns : -columns
        default: return false
        }
        guard !emoji.isEmpty else { return true }
        window?.makeFirstResponder(self)
        let next = cursor.map { min(max(0, $0 + step), emoji.count - 1) } ?? 0
        cursor = next
        grid.scrollToItems(at: [IndexPath(item: next, section: 0)], scrollPosition: .nearestVerticalEdge)
        return true
    }
}

@MainActor
private final class ReactionItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("reaction")
    let button = MessageMenuButton("")
    override func loadView() { view = button }
}
