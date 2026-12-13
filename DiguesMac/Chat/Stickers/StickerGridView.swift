import AppKit

/// One sticker in a grid: a file on disk, a packed animation read from a pack message, or a decoded picture.
struct StickerGridItem {
    enum Content {
        case file(String)
        /// A `.tgs` with no file yet; `key` names it in the frame caches.
        case packed(key: String, data: Data)
        case image(CGImage)
        /// A cell reserved for a sticker still being read.
        case placeholder
    }

    let id: String
    let content: Content
    let emoji: String

    var isLottie: Bool {
        switch content {
        case .file(let path): StickerPackInstall.isLottie(path)
        case .packed: true
        case .image, .placeholder: false
        }
    }
}

struct StickerGridSection {
    let id: String
    let title: String?
    let items: [StickerGridItem]
}

/// Square sticker cells in titled sections. Animated cells play on the shared clock only while on screen; a click
/// picks a sticker, and holding it shows it large until the button goes up.
@MainActor
final class StickerGridView: NSView, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    var onPick: ((StickerGridItem) -> Void)?
    /// The first section with a cell on screen, for a pack strip that follows the scroll.
    var onTopSection: ((Int) -> Void)?
    /// Extra right-click actions for a sticker.
    var stickerMenu: ((StickerGridItem) -> NSMenu?)?
    private(set) var sections: [StickerGridSection] = []
    private let columns: Int
    private let inset: CGFloat
    private let scroll = NSScrollView()
    private let grid = NSCollectionView()
    private let preview = StickerPreviewOverlay()
    private var waiting: [StickerTileItem] = []
    private var thumbnails: Task<Void, Never>?
    private var holdTimer: Timer?
    private var pressed: IndexPath?
    private var lastTopSection = -1
    override var isFlipped: Bool { true }

    init(columns: Int, inset: CGFloat = 6) {
        self.columns = columns
        self.inset = inset
        super.init(frame: .zero)
        let flow = NSCollectionViewFlowLayout()
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 0
        flow.sectionInset = NSEdgeInsets(top: 0, left: inset, bottom: 4, right: inset)
        grid.collectionViewLayout = flow
        grid.backgroundColors = [.clear]
        grid.isSelectable = false
        grid.dataSource = self
        grid.delegate = self
        grid.register(StickerTileItem.self, forItemWithIdentifier: StickerTileItem.id)
        grid.register(
            StickerSectionHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
            withIdentifier: StickerSectionHeader.id)
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        preview.isHidden = true
        addSubview(scroll)
        addSubview(preview)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        thumbnails?.cancel()
        holdTimer?.invalidate()
    }

    func show(_ sections: [StickerGridSection]) {
        self.sections = sections
        waiting.removeAll()
        grid.reloadData()
        lastTopSection = -1
        scrolled()
    }

    /// Replaces cells in place (pictures that arrived later) without moving the scroll position.
    func update(_ sections: [StickerGridSection]) {
        guard sections.map(\.items.count) == self.sections.map(\.items.count) else { return show(sections) }
        self.sections = sections
        for case let tile as StickerTileItem in grid.visibleItems() {
            guard let path = grid.indexPath(for: tile) else { continue }
            configure(tile, at: path)
        }
    }

    func scrollTo(section: Int) {
        guard sections.indices.contains(section),
            let frame = grid.layoutAttributesForSupplementaryElement(
                ofKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))?.frame
                ?? grid.layoutAttributesForItem(at: IndexPath(item: 0, section: section))?.frame
        else { return }
        let maxY = max(0, grid.frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(frame.minY, maxY)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func scrollToTop() { scroll.contentView.scroll(to: .zero) }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        preview.frame = bounds
        let width = max(0, bounds.width - inset * 2)
        let side = floor(width / CGFloat(columns))
        if let flow = grid.collectionViewLayout as? NSCollectionViewFlowLayout, flow.itemSize.width != side, side > 0 {
            flow.itemSize = NSSize(width: side, height: side)
            flow.invalidateLayout()
        }
    }

    // MARK: Data source

    func numberOfSections(in collectionView: NSCollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        let tile = collectionView.makeItem(withIdentifier: StickerTileItem.id, for: path)
        if let tile = tile as? StickerTileItem { tile.grid = self }
        return tile
    }

    func collectionView(
        _ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
        at path: IndexPath
    ) -> NSView {
        let header = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: StickerSectionHeader.id, for: path)
        (header as? StickerSectionHeader)?.label.stringValue = sections[path.section].title ?? ""
        return header
    }

    func collectionView(
        _ collectionView: NSCollectionView, layout: NSCollectionViewLayout, referenceSizeForHeaderInSection section: Int
    ) -> NSSize {
        NSSize(width: collectionView.bounds.width, height: sections[section].title == nil ? 0 : 28)
    }

    func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt path: IndexPath
    ) {
        guard let tile = item as? StickerTileItem else { return }
        configure(tile, at: path)
    }

    func collectionView(
        _ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt path: IndexPath
    ) {
        guard let tile = item as? StickerTileItem else { return }
        waiting.removeAll { $0 === tile }
        tile.clear()
    }

    private func configure(_ tile: StickerTileItem, at path: IndexPath) {
        guard sections.indices.contains(path.section), sections[path.section].items.indices.contains(path.item) else { return }
        guard tile.show(sections[path.section].items[path.item]) else { return }
        waiting.append(tile)
        guard thumbnails == nil else { return }
        // One sequential decode for every static cell, so a fast scroll never fans out.
        thumbnails = Task { [weak self] in
            while !Task.isCancelled, let tile = self?.waiting.popLast() { await tile.loadThumbnail() }
            self?.thumbnails = nil
        }
    }

    @objc private func scrolled() {
        guard let onTopSection else { return }
        let top = scroll.contentView.bounds.minY + 30
        let paths = grid.indexPathsForVisibleItems().filter {
            (grid.layoutAttributesForItem(at: $0)?.frame.maxY ?? 0) > top
        }
        guard let section = paths.map(\.section).min(), section != lastTopSection else { return }
        lastTopSection = section
        onTopSection(section)
    }

    // MARK: Press and hold

    fileprivate func pressBegan(on tile: StickerTileItem) {
        guard let path = grid.indexPath(for: tile) else { return }
        pressed = path
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.beginPreview() }
        }
    }

    fileprivate func pressMoved(to point: NSPoint) {
        guard !preview.isHidden else { return }
        let local = grid.convert(point, from: nil)
        guard let path = grid.indexPathForItem(at: local), path != pressed, let item = item(at: path) else { return }
        pressed = path
        preview.show(item)
    }

    fileprivate func pressEnded(on tile: StickerTileItem, inside: Bool) {
        holdTimer?.invalidate()
        holdTimer = nil
        defer { pressed = nil }
        if !preview.isHidden {
            preview.dismiss()
            return
        }
        guard inside, let path = grid.indexPath(for: tile), path == pressed, let item = item(at: path) else { return }
        onPick?(item)
    }

    fileprivate func contextMenu(for tile: StickerTileItem) -> NSMenu? {
        guard let path = grid.indexPath(for: tile), let item = item(at: path) else { return nil }
        return stickerMenu?(item)
    }

    fileprivate func pick(_ tile: StickerTileItem) {
        guard let path = grid.indexPath(for: tile), let item = item(at: path) else { return }
        onPick?(item)
    }

    private func beginPreview() {
        holdTimer = nil
        guard let pressed, let item = item(at: pressed) else { return }
        preview.show(item)
    }

    private func item(at path: IndexPath) -> StickerGridItem? {
        guard sections.indices.contains(path.section), sections[path.section].items.indices.contains(path.item) else {
            return nil
        }
        return sections[path.section].items[path.item]
    }
}

@MainActor
private final class StickerSectionHeader: NSView, NSCollectionViewElement {
    static let id = NSUserInterfaceItemIdentifier("stickerSectionHeader")
    let label = NSTextField(labelWithString: "")
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        label.frame = CGRect(x: 12, y: 8, width: max(0, bounds.width - 24), height: 16)
    }
}

/// One cell: an animated player or a picture, a hover highlight, and the press handling the grid turns into a pick
/// or a preview.
@MainActor
private final class StickerTileItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("stickerTile")
    weak var grid: StickerGridView?
    private var tile: StickerTileView { view as! StickerTileView }
    private var item: StickerGridItem?

    override func loadView() {
        let tile = StickerTileView()
        tile.owner = self
        view = tile
    }

    /// True when the cell waits for a static picture.
    func show(_ item: StickerGridItem) -> Bool {
        self.item = item
        tile.setAccessibilityLabel(item.emoji.isEmpty ? String(localized: "Sticker") : item.emoji)
        switch item.content {
        case .file(let path) where item.isLottie:
            tile.play(path: path, packed: nil)
            return false
        case .packed(let key, let data):
            tile.play(path: key, packed: data)
            return false
        case .file(let path):
            let cached = ChatThumbnails.cached(path)
            tile.showImage(cached)
            return cached == nil
        case .image(let image):
            tile.showImage(image)
            return false
        case .placeholder:
            tile.showPlaceholder()
            return false
        }
    }

    func loadThumbnail() async {
        guard case .file(let path) = item?.content else { return }
        let pixels = await ChatThumbnails.load(path, video: false)
        guard !Task.isCancelled, case .file(path) = item?.content else { return }
        tile.showImage(pixels)
    }

    func clear() {
        item = nil
        tile.clear()
    }

    fileprivate func pressBegan() { grid?.pressBegan(on: self) }
    fileprivate func pressMoved(_ point: NSPoint) { grid?.pressMoved(to: point) }
    fileprivate func pressEnded(inside: Bool) { grid?.pressEnded(on: self, inside: inside) }
    fileprivate func contextMenu() -> NSMenu? { grid?.contextMenu(for: self) }
    fileprivate func pick() { grid?.pick(self) }
}

@MainActor
private final class StickerTileView: NSView {
    weak var owner: StickerTileItem?
    private let highlight = CALayer()
    private let picture = CALayer()
    private let skeleton = CALayer()
    private var player: LottieFramesPlayer?
    private var hovering = false
    private var isPlaceholder = false
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let none: [String: any CAAction] = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        highlight.actions = none
        highlight.cornerRadius = 8
        highlight.cornerCurve = .continuous
        highlight.opacity = 0
        picture.actions = none
        picture.contentsGravity = .resizeAspect
        skeleton.actions = none
        skeleton.cornerCurve = .continuous
        skeleton.isHidden = true
        layer?.addSublayer(highlight)
        layer?.addSublayer(skeleton)
        layer?.addSublayer(picture)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    func play(path: String, packed: Data?) {
        setPlaceholder(false)
        picture.contents = nil
        let player = player ?? makePlayer()
        player.isHidden = false
        let animates = PowerSaving.shared.allows(.stickerAnimations)
        player.show(path: path, packed: packed, playback: animates ? .loop : .still, tier: .grid)
    }

    func showImage(_ image: CGImage?) {
        setPlaceholder(false)
        player?.clear()
        player?.isHidden = true
        picture.contents = image
    }

    func showPlaceholder() {
        showImage(nil)
        setPlaceholder(true)
    }

    func clear() {
        player?.clear()
        picture.contents = nil
        setPlaceholder(false)
        setHover(false)
    }

    private func setPlaceholder(_ on: Bool) {
        isPlaceholder = on
        skeleton.isHidden = !on
        if on { updateHighlightColor() }
    }

    private func makePlayer() -> LottieFramesPlayer {
        let made = LottieFramesPlayer(frame: contentRect)
        made.showsSkeleton = true
        addSubview(made)
        player = made
        return made
    }

    private var contentRect: CGRect { bounds.insetBy(dx: max(3, bounds.width * 0.06), dy: max(3, bounds.height * 0.06)) }

    override func layout() {
        super.layout()
        highlight.frame = bounds.insetBy(dx: 1, dy: 1)
        picture.frame = contentRect
        player?.frame = contentRect
        skeleton.frame = contentRect
        skeleton.cornerRadius = max(6, contentRect.width * 0.22)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlightColor()
    }

    private func updateHighlightColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            highlight.backgroundColor = NSColor.quaternaryLabelColor.cgColor
            skeleton.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.12).cgColor
        }
    }

    private func setHover(_ on: Bool) {
        guard hovering != on else { return }
        hovering = on
        if on { updateHighlightColor() }
        highlight.opacity = on ? 1 : 0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setHover(!isPlaceholder) }
    override func mouseExited(with event: NSEvent) { setHover(false) }
    override func mouseDown(with event: NSEvent) {
        guard !isPlaceholder else { return }
        owner?.pressBegan()
    }
    override func mouseDragged(with event: NSEvent) { owner?.pressMoved(event.locationInWindow) }

    override func mouseUp(with event: NSEvent) {
        owner?.pressEnded(inside: bounds.contains(convert(event.locationInWindow, from: nil)))
    }

    override func menu(for event: NSEvent) -> NSMenu? { owner?.contextMenu() }

    override func accessibilityPerformPress() -> Bool {
        owner?.pick()
        return true
    }
}

/// The held sticker shown large over the grid, playing at chat quality.
@MainActor
private final class StickerPreviewOverlay: NSView {
    private let backdrop = NSVisualEffectView()
    private let player = LottieFramesPlayer()
    private let picture = CALayer()
    private let emoji = NSTextField(labelWithString: "")
    /// The sticker on show, so a slow thumbnail for one held earlier doesn't replace it.
    private var shownId = ""
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        backdrop.material = .popover
        backdrop.blendingMode = .withinWindow
        backdrop.state = .active
        addSubview(backdrop)
        player.showsSkeleton = false
        addSubview(player)
        picture.contentsGravity = .resizeAspect
        picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(picture)
        emoji.font = .systemFont(ofSize: 28)
        emoji.alignment = .center
        addSubview(emoji)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ item: StickerGridItem) {
        emoji.stringValue = item.emoji
        shownId = item.id
        let animates = PowerSaving.shared.allows(.stickerAnimations)
        switch item.content {
        case .file(let path) where item.isLottie:
            picture.contents = nil
            player.show(path: path, playback: animates ? .loop : .once, tier: .chat)
        case .packed(let key, let data):
            picture.contents = nil
            player.show(path: key, packed: data, playback: animates ? .loop : .once, tier: .chat)
        case .file(let path):
            player.clear()
            picture.contents = ChatThumbnails.cached(path)
            if picture.contents == nil {
                Task { [weak self] in
                    let image = await ChatThumbnails.load(path, video: false)
                    guard let self, !self.isHidden, self.shownId == item.id else { return }
                    self.picture.contents = image
                }
            }
        case .image(let image):
            player.clear()
            picture.contents = image
        case .placeholder:
            return
        }
        guard isHidden else { return }
        alphaValue = 0
        isHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            animator().alphaValue = 1
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    func dismiss() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.alphaValue == 0 else { return }
                self.isHidden = true
                self.player.clear()
                self.picture.contents = nil
            }
        }
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let side = min(220, min(bounds.width, bounds.height) - 72)
        let sticker = CGRect(
            x: floor((bounds.width - side) / 2), y: floor((bounds.height - side) / 2) - 14, width: side, height: side)
        player.frame = sticker
        picture.frame = sticker
        emoji.frame = CGRect(x: 0, y: sticker.maxY + 8, width: bounds.width, height: 36)
    }
}

/// Pack icons above a sticker grid: a click scrolls to the pack, and the pack on screen is marked.
@MainActor
final class StickerPackStrip: NSView {
    enum Icon {
        case symbol(String, String)
        case sticker(StickerGridItem, String)
    }

    var onSelect: ((Int) -> Void)?
    private let scroll = NSScrollView()
    private let content = FlippedView()
    private var cells: [StickerStripCell] = []
    private var selected = -1
    private static let side: CGFloat = 30
    private static let spacing: CGFloat = 4
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.documentView = content
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        addSubview(scroll)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel(String(localized: "Stickers"))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ icons: [Icon]) {
        for cell in cells { cell.removeFromSuperview() }
        cells = icons.enumerated().map { index, icon in
            let cell = StickerStripCell(icon: icon)
            cell.onPress = { [weak self] in
                self?.select(index)
                self?.onSelect?(index)
            }
            content.addSubview(cell)
            return cell
        }
        selected = -1
        select(0)
        needsLayout = true
    }

    func select(_ index: Int) {
        guard index != selected, cells.indices.contains(index) else { return }
        if cells.indices.contains(selected) { cells[selected].isSelected = false }
        selected = index
        cells[index].isSelected = true
        layoutSubtreeIfNeeded()
        content.scrollToVisible(cells[index].frame.insetBy(dx: -Self.side, dy: 0))
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let y = floor((bounds.height - Self.side) / 2)
        var x: CGFloat = 8
        for cell in cells {
            cell.frame = CGRect(x: x, y: y, width: Self.side, height: Self.side)
            x += Self.side + Self.spacing
        }
        content.frame = CGRect(x: 0, y: 0, width: max(bounds.width, x + 4), height: bounds.height)
    }
}

@MainActor
private final class StickerStripCell: NSView {
    var onPress: (() -> Void)?
    var isSelected = false {
        didSet { updateHighlight() }
    }
    private let highlight = CALayer()
    private var player: LottieFramesPlayer?
    private let picture = NSImageView()
    private var loading: Task<Void, Never>?
    override var isFlipped: Bool { true }

    init(icon: StickerPackStrip.Icon) {
        super.init(frame: .zero)
        wantsLayer = true
        highlight.cornerRadius = 7
        highlight.cornerCurve = .continuous
        highlight.actions = ["bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(highlight)
        picture.imageScaling = .scaleProportionallyUpOrDown
        addSubview(picture)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        switch icon {
        case .symbol(let name, let title):
            picture.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
            picture.contentTintColor = .secondaryLabelColor
            picture.imageScaling = .scaleNone
            setAccessibilityLabel(title)
        case .sticker(let item, let title):
            setAccessibilityLabel(title)
            switch item.content {
            case .file(let path) where item.isLottie:
                let made = LottieFramesPlayer()
                made.showsSkeleton = false
                addSubview(made)
                player = made
                made.show(path: path, playback: PowerSaving.shared.allows(.stickerAnimations) ? .loop : .still, tier: .strip)
            case .file(let path):
                picture.image = ChatThumbnails.cached(path).map { NSImage(cgImage: $0, size: .zero) }
                if picture.image == nil {
                    loading = Task { [weak self] in
                        let image = await ChatThumbnails.load(path, video: false)
                        guard !Task.isCancelled, let image else { return }
                        self?.picture.image = NSImage(cgImage: image, size: .zero)
                    }
                }
            case .image(let image):
                picture.image = NSImage(cgImage: image, size: .zero)
            case .packed, .placeholder:
                break
            }
        }
        updateHighlight()
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { loading?.cancel() }

    override func layout() {
        super.layout()
        highlight.frame = bounds
        let inner = bounds.insetBy(dx: 3, dy: 3)
        picture.frame = inner
        player?.frame = inner
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlight()
    }

    private func updateHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            highlight.backgroundColor = isSelected ? NSColor.quaternaryLabelColor.cgColor : nil
        }
        setAccessibilitySelected(isSelected)
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }

    override func mouseDown(with event: NSEvent) {}

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }
}
