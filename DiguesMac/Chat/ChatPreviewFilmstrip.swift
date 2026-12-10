import AppKit

@MainActor
final class ChatPreviewFilmstrip: NSScrollView, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private static let cell = NSUserInterfaceItemIdentifier("MediaThumbnail")
    private static let side: CGFloat = 48
    private static let gap: CGFloat = 8
    private let collection = NSCollectionView()
    private var files: [ChatPreviewItem] = []
    private var selected = 0
    private var waiting: [Thumbnail] = []
    private var loader: Task<Void, Never>?
    var choose: ((Int) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasHorizontalScroller = false
        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = CGSize(width: Self.side, height: Self.side)
        layout.minimumLineSpacing = Self.gap
        layout.minimumInteritemSpacing = Self.gap
        collection.collectionViewLayout = layout
        collection.backgroundColors = [.clear]
        collection.isSelectable = true
        collection.register(Thumbnail.self, forItemWithIdentifier: Self.cell)
        collection.dataSource = self
        collection.delegate = self
        documentView = collection
        setAccessibilityLabel(String(localized: "Media"))
    }

    required init?(coder: NSCoder) { nil }

    var stripWidth: CGFloat { max(0, CGFloat(files.count) * (Self.side + Self.gap) - Self.gap) }

    func show(_ files: [ChatPreviewItem], selected: Int) {
        self.files = files
        self.selected = selected
        collection.reloadData()
        collection.frame.size = CGSize(width: max(stripWidth, bounds.width), height: Self.side)
        select(selected)
    }

    func select(_ index: Int) {
        guard files.indices.contains(index) else { return }
        selected = index
        let paths: Set = [IndexPath(item: index, section: 0)]
        collection.selectionIndexPaths = paths
        if !bounds.isEmpty { collection.scrollToItems(at: paths, scrollPosition: .centeredHorizontally) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed && !files.isEmpty {
            collection.frame.size = CGSize(width: max(stripWidth, newSize.width), height: Self.side)
            select(selected)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { files.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        collectionView.makeItem(withIdentifier: Self.cell, for: path)
    }

    func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt path: IndexPath
    ) {
        guard let cell = item as? Thumbnail, cell.show(files[path.item]) else { return }
        waiting.append(cell)
        guard loader == nil else { return }
        loader = Task { [weak self] in
            while !Task.isCancelled, let next = self?.waiting.popLast() { await next.loadThumbnail() }
            self?.loader = nil
        }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) {
        if let page = paths.first?.item { choose?(page) }
    }

    func collectionView(
        _ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt path: IndexPath
    ) {
        waiting.removeAll { $0 === item }
        item.representedObject = nil
    }

    func index(atWindowPoint point: NSPoint) -> Int? {
        guard bounds.contains(convert(point, from: nil)) else { return nil }
        return collection.indexPathForItem(at: collection.convert(point, from: nil))?.item
    }

    isolated deinit { loader?.cancel() }

    @MainActor
    private final class Thumbnail: NSCollectionViewItem {
        private let picture = NSView()
        private let marker = NSImageView()

        override func loadView() {
            view = NSView(frame: CGRect(x: 0, y: 0, width: 48, height: 48))
            view.wantsLayer = true
            view.layer?.cornerRadius = 8
            view.layer?.borderColor = NSColor.white.cgColor
            picture.frame = view.bounds.insetBy(dx: 3, dy: 3)
            picture.wantsLayer = true
            picture.layer?.cornerRadius = 5
            picture.layer?.masksToBounds = true
            picture.layer?.contentsGravity = .resizeAspectFill
            picture.layer?.backgroundColor = NSColor.darkGray.cgColor
            view.addSubview(picture)
            marker.frame = CGRect(x: 6, y: 5, width: 13, height: 13)
            marker.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
            marker.contentTintColor = .white
            view.addSubview(marker)
            view.setAccessibilityElement(true)
        }

        override var isSelected: Bool {
            didSet {
                view.layer?.borderWidth = isSelected ? 2 : 0
                view.setAccessibilityValue(isSelected)
            }
        }

        func show(_ item: ChatPreviewItem) -> Bool {
            representedObject = item
            marker.isHidden = !item.isVideo
            view.setAccessibilityLabel(
                item.previewItemTitle ?? (item.isVideo ? String(localized: "Video") : String(localized: "Photo")))
            let path = item.url.path
            let cached = ChatThumbnails.cached(path)
            picture.layer?.contents = cached
            return cached == nil
        }

        func loadThumbnail() async {
            guard let item = representedObject as? ChatPreviewItem else { return }
            let pixels = await ChatThumbnails.load(item.url.path, video: item.isVideo)
            guard !Task.isCancelled, representedObject as? ChatPreviewItem === item else { return }
            picture.layer?.contents = pixels
        }
    }
}
