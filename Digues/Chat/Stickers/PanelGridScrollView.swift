// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE
import SwiftUI
import UIKit

/// Marker container around `PanelSearchRow` so `ComposerLift` and `StickerPages` respect its horizontal scroll view.
final class PanelSearchHostView: UIView {}

/// UIKit vertical grid scroll view + top section strip for both the Stickers and Emoji pages.
/// Scrolling updates the strip highlight directly in UIKit without SwiftUI body re-evaluations.
@MainActor final class PanelPageContainerView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    struct Section: Equatable {
        let id: String
        let title: String?
        let hasClearButton: Bool
        let items: [Item]
    }

    enum Item: Equatable {
        case sticker(key: String, path: String, sticker: Sticker?, emoji: String)
        case emoji(String)
    }

    enum Mode: Equatable {
        case stickers(columns: Int, horizontalInset: CGFloat)
        case emoji(columns: Int, horizontalInset: CGFloat, rowHeight: CGFloat)
    }

    private struct CellKey: Hashable {
        let sectionID: String
        let index: Int
    }

    let stripView = PanelSectionStripView()
    let scrollView = UIScrollView()

    var onTapSticker: ((StickerGridCellView, String, Sticker?) -> Void)?
    var onTapEmoji: ((String) -> Void)?
    var onClearSection: ((String) -> Void)?
    var onClearMood: (() -> Void)?
    var onLongPressSticker: ((StickerGridCellView, String, Sticker, UIGestureRecognizer.State) -> Void)?

    private var mode: Mode = .stickers(columns: 5, horizontalInset: 6)
    private var sections: [Section] = []
    private var stripItems: [PanelSectionStripView.Item] = []
    private var layout = PanelGridLayout(
        width: 0, topHeaderHeight: 0, bottomInset: 0, columns: 5, horizontalInset: 6, fixedRowHeight: nil, sections: [])
    private var bottomInset: CGFloat = 0
    private var hasMoodFilter = false
    private var emptyMessage: String?

    private let searchHostContainer = PanelSearchHostView()
    private var searchHost: UIHostingController<AnyView>?
    private let emptyLabel = UILabel()

    private var visibleHeaders: [String: GridHeaderView] = [:]
    private var visibleStickerCells: [CellKey: StickerGridCellView] = [:]
    private var visibleEmojiCells: [CellKey: EmojiGridCellView] = [:]
    private var outgoingTransitionViews: [UIView] = []
    private var transitionGeneration = 0

    private var ignoreScrolling = false
    private var activeSectionID: String?
    private var pinnedSectionID: String?
    private var pendingJumpSectionID: String?

    private var longPressedCell: (view: StickerGridCellView, path: String, sticker: Sticker)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        addSubview(stripView)
        stripView.onSelect = { [weak self] id in
            self?.handleStripSelect(id)
        }

        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.scrollsToTop = false
        scrollView.alwaysBounceVertical = true
        scrollView.delaysContentTouches = false
        scrollView.delegate = self
        addSubview(scrollView)

        searchHostContainer.backgroundColor = .clear
        scrollView.addSubview(searchHostContainer)

        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.isHidden = true
        scrollView.addSubview(emptyLabel)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleGridTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        scrollView.addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleGridLongPress(_:)))
        longPress.minimumPressDuration = 0.4
        longPress.allowableMovement = 12
        longPress.cancelsTouchesInView = true
        longPress.delegate = self
        scrollView.addGestureRecognizer(longPress)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in
            self.applyDynamicTraits()
        }
        applyDynamicTraits()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(
        mode: Mode,
        stripItems: [PanelSectionStripView.Item],
        sections: [Section],
        hasMoodFilter: Bool,
        bottomInset: CGFloat,
        emptyMessage: String?,
        searchView: AnyView
    ) {
        let geometryChanged = mode != self.mode || abs(bottomInset - self.bottomInset) > 0.5
        self.mode = mode
        self.bottomInset = bottomInset
        self.emptyMessage = emptyMessage

        if let searchHost {
            searchHost.rootView = searchView
        } else {
            let host = UIHostingController(rootView: searchView)
            host.view.backgroundColor = .clear
            host.safeAreaRegions = []
            searchHostContainer.addSubview(host.view)
            searchHost = host
        }

        let sectionsChanged = sections != self.sections || hasMoodFilter != self.hasMoodFilter || geometryChanged
        let stripChanged = stripItems != self.stripItems
        self.sections = sections
        self.stripItems = stripItems
        self.hasMoodFilter = hasMoodFilter

        stripView.isHidden = stripItems.isEmpty
        if stripChanged {
            let preferred =
                activeSectionID.flatMap { id in stripItems.contains { $0.id == id } ? id : nil } ?? stripItems.first?.id
            activeSectionID = preferred
            stripView.update(items: stripItems, selectedID: preferred, animated: false)
        }

        if sectionsChanged {
            if let pinned = pinnedSectionID, !sections.contains(where: { $0.id == pinned }) {
                pinnedSectionID = nil
            }
            rebuildLayout(preserveOffset: !hasMoodFilter)
            updateVisibleItems()
            if !hasMoodFilter, let pending = pendingJumpSectionID {
                pendingJumpSectionID = nil
                scrollToSection(pending, animated: true)
            } else {
                syncActiveSection(animated: false)
            }
        }
        updateEmptyState()
        setNeedsLayout()
    }

    func resetToTop() {
        clearOutgoingTransitions()
        pinnedSectionID = nil
        pendingJumpSectionID = nil
        ignoreScrolling = true
        scrollView.setContentOffset(.zero, animated: false)
        ignoreScrolling = false
        updateVisibleItems()
        let first = stripItems.first?.id
        activeSectionID = first
        stripView.setSelected(first, animated: false)
    }

    func scrollToSection(_ id: String, animated: Bool) {
        guard let target = layout.targetOffsetY(for: id, viewportHeight: scrollView.bounds.height) else { return }
        clearOutgoingTransitions()
        let oldOffsetY = scrollView.bounds.minY

        // Stop any running deceleration before jumping, matching the reference client's `scrollToItemGroup`.
        ignoreScrolling = true
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        pinnedSectionID = target.clampedToBottom ? id : nil

        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled && abs(target.y - oldOffsetY) > 0.5
        var prevItemOrigins: [CellKey: (view: UIView, viewportFrame: CGRect)] = [:]
        var prevHeaderOrigins: [String: (view: UIView, viewportFrame: CGRect)] = [:]

        if shouldAnimate {
            for (key, cell) in visibleStickerCells where scrollView.bounds.intersects(cell.frame) {
                prevItemOrigins[key] = (cell, cell.frame.offsetBy(dx: 0, dy: -oldOffsetY))
            }
            for (key, cell) in visibleEmojiCells where scrollView.bounds.intersects(cell.frame) {
                prevItemOrigins[key] = (cell, cell.frame.offsetBy(dx: 0, dy: -oldOffsetY))
            }
            for (headerID, header) in visibleHeaders where scrollView.bounds.intersects(header.frame) {
                prevHeaderOrigins[headerID] = (header, header.frame.offsetBy(dx: 0, dy: -oldOffsetY))
            }
        }

        // Capture lightweight snapshots of items that will leave the viewport during the spring jump.
        var departingSnapshots: [(snapshot: UIView, oldViewportFrame: CGRect)] = []
        if shouldAnimate {
            let newBounds = CGRect(origin: CGPoint(x: 0, y: target.y), size: scrollView.bounds.size)
            for (_, entry) in prevItemOrigins {
                let candidateFrameInContent = entry.viewportFrame.offsetBy(dx: 0, dy: oldOffsetY)
                if !newBounds.intersects(candidateFrameInContent), let snap = entry.view.snapshotView(afterScreenUpdates: false) {
                    departingSnapshots.append((snap, entry.viewportFrame))
                }
            }
            for (_, entry) in prevHeaderOrigins {
                let candidateFrameInContent = entry.viewportFrame.offsetBy(dx: 0, dy: oldOffsetY)
                if !newBounds.intersects(candidateFrameInContent), let snap = entry.view.snapshotView(afterScreenUpdates: false) {
                    departingSnapshots.append((snap, entry.viewportFrame))
                }
            }
        }

        scrollView.setContentOffset(CGPoint(x: 0, y: target.y), animated: false)
        ignoreScrolling = false
        updateVisibleItems()

        activeSectionID = id
        stripView.setSelected(id, animated: animated)

        guard shouldAnimate else { return }

        // If any cell or header remained visible across the jump, animate by its exact delta; otherwise slide by one
        // viewport height in the jump direction so far jumps feel immediate without crossing intermediate packs.
        var commonOffset: CGFloat?
        for (key, entry) in prevItemOrigins {
            if let current = visibleStickerCells[key] ?? visibleEmojiCells[key] {
                let newViewportY = current.frame.minY - target.y
                commonOffset = entry.viewportFrame.minY - newViewportY
                break
            }
        }
        if commonOffset == nil {
            for (headerID, entry) in prevHeaderOrigins {
                if let current = visibleHeaders[headerID] {
                    let newViewportY = current.frame.minY - target.y
                    commonOffset = entry.viewportFrame.minY - newViewportY
                    break
                }
            }
        }

        let delta = oldOffsetY - target.y
        let directionSign: CGFloat = target.y > oldOffsetY ? 1 : -1
        let maxSlide = max(scrollView.bounds.height, 240)
        let incomingOffset = commonOffset ?? (abs(delta) < maxSlide ? -delta : directionSign * maxSlide)
        let outgoingToOffset = -incomingOffset

        let duration: CFTimeInterval = 0.4
        transitionGeneration += 1
        let generation = transitionGeneration

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.transitionGeneration == generation else { return }
            self.clearOutgoingTransitions()
        }

        for cell in visibleStickerCells.values {
            cell.layer.add(
                DiguesHistoryMotion.listSpring(keyPath: "position.y", from: incomingOffset, duration: duration), forKey: "jump.y")
        }
        for cell in visibleEmojiCells.values {
            cell.layer.add(
                DiguesHistoryMotion.listSpring(keyPath: "position.y", from: incomingOffset, duration: duration), forKey: "jump.y")
        }
        for header in visibleHeaders.values {
            header.layer.add(
                DiguesHistoryMotion.listSpring(keyPath: "position.y", from: incomingOffset, duration: duration), forKey: "jump.y")
        }
        if scrollView.bounds.intersects(searchHostContainer.frame) {
            searchHostContainer.layer.add(
                DiguesHistoryMotion.listSpring(keyPath: "position.y", from: incomingOffset, duration: duration), forKey: "jump.y")
        }

        for (snap, oldViewportFrame) in departingSnapshots {
            snap.isUserInteractionEnabled = false
            snap.frame = oldViewportFrame.offsetBy(dx: 0, dy: target.y + outgoingToOffset)
            scrollView.addSubview(snap)
            outgoingTransitionViews.append(snap)
            snap.layer.add(
                DiguesHistoryMotion.listSpring(keyPath: "position.y", from: -outgoingToOffset, duration: duration),
                forKey: "jump.y")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.2
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            snap.layer.add(fade, forKey: "jump.alpha")
        }

        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let stripHeight: CGFloat = stripView.isHidden ? 0 : PanelStripLayout.height
        stripView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: stripHeight)

        let gridFrame = CGRect(x: 0, y: stripHeight, width: bounds.width, height: max(0, bounds.height - stripHeight))
        let widthChanged = abs(layout.width - gridFrame.width) > 0.5
        if scrollView.frame != gridFrame {
            ignoreScrolling = true
            scrollView.frame = gridFrame
            ignoreScrolling = false
        }
        searchHostContainer.frame = CGRect(x: 0, y: 0, width: gridFrame.width, height: PanelGridLayout.searchRowHeight)
        searchHost?.view.frame = searchHostContainer.bounds

        if widthChanged {
            rebuildLayout(preserveOffset: true)
        }
        updateVisibleItems()
        updateEmptyState()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        pinnedSectionID = nil
        clearOutgoingTransitions()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !ignoreScrolling else { return }
        updateVisibleItems()
        syncActiveSection(animated: true)
    }

    private func handleStripSelect(_ id: String) {
        if hasMoodFilter {
            pendingJumpSectionID = id
            onClearMood?()
            return
        }
        scrollToSection(id, animated: true)
    }

    private func rebuildLayout(preserveOffset: Bool) {
        let width = bounds.width
        let specs = sections.map {
            PanelGridLayout.SectionSpec(id: $0.id, itemCount: $0.items.count, hasHeader: $0.title != nil)
        }
        let next: PanelGridLayout
        switch mode {
        case .stickers(let columns, let horizontalInset):
            next = PanelGridLayout(
                width: width, topHeaderHeight: PanelGridLayout.searchRowHeight, bottomInset: bottomInset,
                columns: columns, horizontalInset: horizontalInset, fixedRowHeight: nil, sections: specs)
        case .emoji(let columns, let horizontalInset, let rowHeight):
            next = PanelGridLayout(
                width: width, topHeaderHeight: PanelGridLayout.searchRowHeight, bottomInset: bottomInset,
                columns: columns, horizontalInset: horizontalInset, fixedRowHeight: rowHeight, sections: specs)
        }
        layout = next
        ignoreScrolling = true
        scrollView.contentSize = CGSize(width: width, height: max(next.contentHeight, scrollView.bounds.height))
        if preserveOffset {
            let maxOffset = max(0, scrollView.contentSize.height - scrollView.bounds.height)
            if scrollView.contentOffset.y > maxOffset {
                scrollView.contentOffset.y = maxOffset
            }
        } else {
            scrollView.contentOffset = .zero
        }
        ignoreScrolling = false
    }

    private func updateVisibleItems() {
        guard scrollView.bounds.width > 0, scrollView.bounds.height > 0 else { return }
        let overscan: CGFloat = 120
        let visibleRect = scrollView.bounds.insetBy(dx: 0, dy: -overscan)
        let sectionRange = layout.visibleSectionIndices(in: visibleRect)

        var keepHeaders = Set<String>()
        var keepStickers = Set<CellKey>()
        var keepEmojis = Set<CellKey>()

        for sectionIndex in sectionRange {
            let section = sections[sectionIndex]
            let sectionLayout = layout.sections[sectionIndex]

            if let title = section.title, sectionLayout.headerFrame.intersects(visibleRect) {
                keepHeaders.insert(section.id)
                let header: GridHeaderView
                if let existing = visibleHeaders[section.id] {
                    header = existing
                } else {
                    header = GridHeaderView()
                    scrollView.addSubview(header)
                    visibleHeaders[section.id] = header
                }
                header.frame = sectionLayout.headerFrame
                header.configure(
                    title: title,
                    onClear: section.hasClearButton ? { [weak self] in self?.onClearSection?(section.id) } : nil,
                    isDark: isDark)
            }

            let itemRange = layout.visibleItemIndices(in: visibleRect, sectionIndex: sectionIndex)
            for itemIndex in itemRange {
                let item = section.items[itemIndex]
                let key = CellKey(sectionID: section.id, index: itemIndex)
                let frame = layout.itemFrame(sectionIndex: sectionIndex, itemIndex: itemIndex)
                switch item {
                case .sticker(_, let path, _, let emoji):
                    keepStickers.insert(key)
                    let cell: StickerGridCellView
                    if let existing = visibleStickerCells[key] {
                        cell = existing
                    } else {
                        cell = StickerGridCellView()
                        scrollView.addSubview(cell)
                        visibleStickerCells[key] = cell
                    }
                    cell.frame = frame
                    cell.configure(path: path, emoji: emoji)
                case .emoji(let text):
                    keepEmojis.insert(key)
                    let cell: EmojiGridCellView
                    if let existing = visibleEmojiCells[key] {
                        cell = existing
                    } else {
                        cell = EmojiGridCellView()
                        scrollView.addSubview(cell)
                        visibleEmojiCells[key] = cell
                    }
                    cell.frame = frame
                    cell.configure(emoji: text)
                }
            }
        }

        for (id, header) in visibleHeaders where !keepHeaders.contains(id) {
            header.removeFromSuperview()
            visibleHeaders.removeValue(forKey: id)
        }
        for (key, cell) in visibleStickerCells where !keepStickers.contains(key) {
            cell.stop()
            cell.removeFromSuperview()
            visibleStickerCells.removeValue(forKey: key)
        }
        for (key, cell) in visibleEmojiCells where !keepEmojis.contains(key) {
            cell.removeFromSuperview()
            visibleEmojiCells.removeValue(forKey: key)
        }
    }

    private func syncActiveSection(animated: Bool) {
        guard !hasMoodFilter else { return }
        let next = layout.activeSectionID(
            forOffsetY: scrollView.contentOffset.y,
            viewportHeight: scrollView.bounds.height,
            pinnedSectionID: pinnedSectionID)
        guard next != activeSectionID else { return }
        activeSectionID = next
        stripView.setSelected(next, animated: animated)
    }

    private func clearOutgoingTransitions() {
        for view in outgoingTransitionViews {
            view.layer.removeAllAnimations()
            view.removeFromSuperview()
        }
        outgoingTransitionViews.removeAll()
    }

    private func updateEmptyState() {
        guard let emptyMessage, sections.isEmpty else {
            emptyLabel.isHidden = true
            return
        }
        emptyLabel.isHidden = false
        emptyLabel.text = emptyMessage
        let inset: CGFloat = 32
        let width = max(0, scrollView.bounds.width - inset * 2)
        let size = emptyLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        emptyLabel.frame = CGRect(x: inset, y: PanelGridLayout.searchRowHeight + inset, width: width, height: size.height)
    }

    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    private func applyDynamicTraits() {
        let footerSize = DiguesTypography.scaled(13, compatibleWith: traitCollection)
        emptyLabel.font = DiguesSystemFont.uiFont(size: footerSize)
        for header in visibleHeaders.values {
            header.updatePalette(isDark: isDark)
        }
    }

    // MARK: - Gestures

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A tap while decelerating only stops scrolling; never send a sticker or insert an emoji on tap-to-stop.
        if scrollView.isDecelerating { return false }
        // Let the search bar and header clear buttons handle their own touches.
        if let touched = touch.view {
            if touched.isDescendant(of: searchHostContainer) { return false }
            if touched is UIControl { return false }
        }
        return true
    }

    @objc private func handleGridTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let point = recognizer.location(in: scrollView)
        guard let hit = layout.item(at: point),
            sections.indices.contains(hit.sectionIndex),
            sections[hit.sectionIndex].items.indices.contains(hit.itemIndex)
        else { return }
        let section = sections[hit.sectionIndex]
        let key = CellKey(sectionID: section.id, index: hit.itemIndex)
        switch section.items[hit.itemIndex] {
        case .sticker(_, let path, let sticker, _):
            guard let cell = visibleStickerCells[key] else { return }
            onTapSticker?(cell, path, sticker)
        case .emoji(let value):
            visibleEmojiCells[key]?.pulseTap()
            onTapEmoji?(value)
        }
    }

    @objc private func handleGridLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            let point = recognizer.location(in: scrollView)
            guard let hit = layout.item(at: point),
                sections.indices.contains(hit.sectionIndex),
                sections[hit.sectionIndex].items.indices.contains(hit.itemIndex),
                case .sticker(_, let path, let sticker?, _) = sections[hit.sectionIndex].items[hit.itemIndex],
                let cell = visibleStickerCells[CellKey(sectionID: sections[hit.sectionIndex].id, index: hit.itemIndex)]
            else { return }
            longPressedCell = (cell, path, sticker)
            onLongPressSticker?(cell, path, sticker, .began)
        case .ended, .cancelled, .failed:
            guard let active = longPressedCell else { return }
            longPressedCell = nil
            onLongPressSticker?(active.view, active.path, active.sticker, recognizer.state)
        default:
            break
        }
    }
}

// MARK: - Grid Header View

@MainActor private final class GridHeaderView: UIView {
    private let label = UILabel()
    private let clearButton = UIButton(type: .system)
    private var onClear: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.accessibilityTraits = .header
        addSubview(label)

        let config = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        clearButton.setImage(UIImage(systemName: "xmark", withConfiguration: config), for: .normal)
        clearButton.accessibilityLabel = String(localized: "Clear Recently Used")
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)
        clearButton.isHidden = true
        addSubview(clearButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, onClear: (() -> Void)?, isDark: Bool) {
        label.text = title.uppercased(with: .current)
        self.onClear = onClear
        clearButton.isHidden = onClear == nil
        updatePalette(isDark: isDark)
    }

    func updatePalette(isDark: Bool) {
        let color =
            isDark
            ? UIColor(white: 0.553, alpha: 1)
            : UIColor(red: 0.565, green: 0.6, blue: 0.635, alpha: 1)
        let headerSize = DiguesTypography.scaled(13, compatibleWith: traitCollection)
        label.font = DiguesSystemFont.uiFont(size: headerSize, weight: .semibold)
        label.textColor = color
        clearButton.tintColor = color
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = CGRect(x: 40, y: 0, width: max(0, bounds.width - 80), height: bounds.height)
        clearButton.frame = CGRect(x: max(0, bounds.width - 40), y: 0, width: 40, height: bounds.height)
    }

    @objc private func clearTapped() { onClear?() }
}

// MARK: - Sticker Grid Cell View

@MainActor final class StickerGridCellView: UIView {
    let mediaContainer = UIView()
    var mediaInset: CGFloat = 6 {
        didSet { if mediaInset != oldValue { setNeedsLayout() } }
    }
    private let imageView = UIImageView()
    private var lottiePlayer: LottieFramesPlayer?
    private var currentPath: String?
    private var loadTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        mediaContainer.isUserInteractionEnabled = false
        addSubview(mediaContainer)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        mediaContainer.addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = max(0, min(bounds.width, bounds.height) - mediaInset * 2)
        mediaContainer.frame = CGRect(
            x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        imageView.frame = mediaContainer.bounds
        lottiePlayer?.frame = mediaContainer.bounds
    }

    func configure(path: String, emoji: String, synchronousImage: Bool = false) {
        accessibilityLabel = emoji.isEmpty ? String(localized: "Sticker") : emoji
        guard currentPath != path else { return }
        currentPath = path
        loadTask?.cancel()
        loadTask = nil

        if path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") {
            imageView.isHidden = true
            imageView.image = nil
            let player = lottiePlayer ?? makeLottiePlayer()
            let playback: LottieFramesPlayer.Playback =
                PowerSaving.shared.allows(.stickerAnimations) ? .loop : .still
            if let animation = LottieSticker.cached(path) {
                player.show(animation, key: path, playback: playback, tier: .grid)
            } else {
                player.stop()
                player.layer.contents = LottieSticker.poster(path)?.cgImage
                loadTask = Task { [weak self, weak player] in
                    let animation = await LottieSticker.animation(path)
                    guard !Task.isCancelled, let self, let player, self.currentPath == path, let animation else { return }
                    player.show(animation, key: path, playback: playback, tier: .grid)
                }
            }
        } else {
            tearDownLottie()
            imageView.isHidden = false
            if let cached = BubbleImageCache.cached(path)?.image {
                imageView.image = cached
            } else if synchronousImage, let image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: 240) {
                imageView.image = image
            } else {
                imageView.image = nil
                loadTask = Task { [weak self] in
                    var loaded = await BubbleImageCache.load(path, isVideo: false)
                    if loaded == nil {
                        // One retry for a file still being written (a pack copied in while the panel opens).
                        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                        loaded = await BubbleImageCache.load(path, isVideo: false)
                    }
                    guard !Task.isCancelled, let self, self.currentPath == path else { return }
                    self.imageView.image = loaded?.image
                    // Still nothing: forget the path so the next layout pass tries again.
                    if loaded == nil { self.currentPath = nil }
                }
            }
        }
    }

    /// The exact frame of the sticker content inside the window (for `StickerFlight` and `StickerPeek`).
    func mediaFrame(in window: UIWindow) -> CGRect {
        mediaContainer.convert(mediaContainer.bounds, to: window)
    }

    /// Captures the currently displayed frame (Lottie or static image) as a lightweight view for send crossfading.
    func makeFlightSnapshot() -> UIView? {
        if let lottiePlayer, let contents = lottiePlayer.layer.contents {
            let snap = UIView(frame: mediaContainer.bounds)
            snap.isUserInteractionEnabled = false
            snap.layer.contentsGravity = .resizeAspect
            snap.layer.contents = contents
            return snap
        }
        if let image = imageView.image {
            let snap = UIImageView(image: image)
            snap.contentMode = .scaleAspectFit
            snap.frame = mediaContainer.bounds
            snap.isUserInteractionEnabled = false
            return snap
        }
        return nil
    }

    /// Elapsed playback seconds of the grid's Lottie player, so the sent flight continues on the exact same phase.
    var currentLottieElapsed: CFTimeInterval? {
        lottiePlayer?.currentElapsed
    }

    /// Reference client's source-cell pop-back after a sticker flies into the chat:
    /// scale 0.1 -> 1.0 over 0.5 s spring, opacity 0 -> 1 over 0.4 s.
    func playPopBack() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let targetLayer = mediaContainer.layer
        let scale = CASpringAnimation(keyPath: "transform.scale")
        scale.mass = 3
        scale.stiffness = 1000
        scale.damping = 500
        scale.fromValue = 0.1
        scale.toValue = 1.0
        scale.duration = 0.5
        targetLayer.add(scale, forKey: "sticker.popBack.scale")

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0
        fade.duration = 0.4
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        targetLayer.add(fade, forKey: "sticker.popBack.alpha")
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        lottiePlayer?.stop()
    }

    private func makeLottiePlayer() -> LottieFramesPlayer {
        let player = LottieFramesPlayer()
        mediaContainer.addSubview(player)
        lottiePlayer = player
        setNeedsLayout()
        return player
    }

    private func tearDownLottie() {
        lottiePlayer?.stop()
        lottiePlayer?.removeFromSuperview()
        lottiePlayer = nil
    }
}

// MARK: - Emoji Grid Cell View

@MainActor private final class EmojiGridCellView: UIView {
    private let label = UILabel()
    private var currentEmoji: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 32)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
    }

    func configure(emoji: String) {
        guard currentEmoji != emoji else { return }
        currentEmoji = emoji
        label.text = emoji
        accessibilityLabel = emoji
    }

    func pulseTap() {
        label.alpha = 0.4
        UIView.animate(withDuration: 0.18, delay: 0, options: [.allowUserInteraction]) {
            self.label.alpha = 1
        }
    }
}
