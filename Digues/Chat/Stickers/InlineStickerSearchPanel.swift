// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import SwiftUI
import UIKit

/// Extracts a single-emoji sticker suggestion query from the composer text, matching upstream's
/// `textInputStateContextQueryRangeAndType` rule: no active selection, fewer than 3 characters, and a single emoji
/// after trimming trailing spaces.
nonisolated enum EmojiStickerQuery {
    static func extract(from text: String, hasSelection: Bool = false) -> String? {
        guard !hasSelection, !text.isEmpty, text.count < 3 else { return nil }
        let trimmed = trimmingTrailingSpaces(text)
        guard trimmed.count == 1, BubbleContentKind.isLargeEmoji(trimmed) else { return nil }
        return trimmed
    }

    private static func trimmingTrailingSpaces(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let previous = text.index(before: end)
            if text[previous] == " " {
                end = previous
            } else {
                break
            }
        }
        return String(text[..<end])
    }
}

/// Precomputed grid geometry for the inline emoji-to-sticker suggestion sheet.
nonisolated struct InlineStickerSearchLayout: Equatable {
    static let cornerRadius: CGFloat = 20
    static let backgroundBottomOverflow: CGFloat = 32
    static let sideInset: CGFloat = 2
    static let itemSpacing: CGFloat = 2
    static let topOffset: CGFloat = 7
    static let bottomContentPadding: CGFloat = 4
    static let bottomGapAboveComposer: CGFloat = 8
    static let preloadMargin: CGFloat = 200
    static let cellMediaInset: CGFloat = 2

    let itemsPerRow: Int
    let itemSize: CGFloat
    let itemFrames: [CGRect]

    init(width: CGFloat, itemCount: Int) {
        let clampedWidth = max(0, width)
        let columns = min(8, max(5, Int(clampedWidth / 80)))
        itemsPerRow = columns
        let size = max(
            0,
            floor((clampedWidth - Self.sideInset * 2 - Self.itemSpacing * CGFloat(columns - 1)) / CGFloat(columns))
        )
        itemSize = size

        var frames: [CGRect] = []
        frames.reserveCapacity(itemCount)
        var columnIndex = 0
        var topOffset = Self.topOffset
        for _ in 0..<itemCount {
            frames.append(
                CGRect(
                    x: Self.sideInset + CGFloat(columnIndex) * (size + Self.itemSpacing),
                    y: topOffset,
                    width: size,
                    height: size
                ))
            columnIndex += 1
            if columnIndex == columns {
                columnIndex = 0
                topOffset += size + Self.itemSpacing
            }
        }
        itemFrames = frames
    }

    /// Computes the scroll view's top inset (where the glass sheet begins at rest) and total content height.
    /// Shows 1.5 rows initially when there are multiple rows, or the exact single-row height when one row fits.
    func scrollMetrics(containerSize: CGSize, bottomInset: CGFloat) -> (topInset: CGFloat, contentHeight: CGFloat) {
        guard let lastFrame = itemFrames.last else {
            return (containerSize.height, containerSize.height)
        }
        let maxY = lastFrame.maxY + Self.bottomContentPadding
        var topInset = containerSize.height - bottomInset - floor(lastFrame.height * 1.5)
        if topInset + maxY < containerSize.height - bottomInset {
            topInset = containerSize.height - bottomInset - maxY
        }
        let contentHeight = topInset + maxY + bottomInset
        return (topInset, max(contentHeight, containerSize.height))
    }

    static func backgroundOffset(contentOffsetY: CGFloat, topInset: CGFloat) -> CGFloat {
        max(0, -contentOffsetY + topInset)
    }
}

/// Composer event sent when a suggested emoji sticker is tapped (clear) or fails to send (restore).
enum EmojiStickerSendEvent: Equatable {
    case clear(String)
    case restore(String)
}

/// SwiftUI overlay hosting the UIKit inline sticker suggestion sheet over the chat history and behind the composer.
struct InlineStickerSearchOverlay: UIViewRepresentable {
    let stickers: [Sticker]
    let query: String?
    let leftInset: CGFloat
    let rightInset: CGFloat
    let bottomInset: CGFloat
    let isDark: Bool
    let stickerFlight: StickerFlight?
    let onSelect: (Sticker) -> Void

    @Environment(\.self) private var environment
    @State private var peek = StickerPeek()

    func makeUIView(context: Context) -> InlineStickerSearchHostView {
        InlineStickerSearchHostView()
    }

    func updateUIView(_ hostView: InlineStickerSearchHostView, context: Context) {
        hostView.environment = environment
        hostView.peek = peek
        hostView.stickerFlight = stickerFlight
        hostView.onSelect = onSelect
        hostView.update(
            stickers: stickers,
            query: query,
            leftInset: leftInset,
            rightInset: rightInset,
            bottomInset: bottomInset,
            isDark: isDark,
            animateLayout: { work in
                context.animate(changes: work)
            }
        )
    }

    static func dismantleUIView(_ hostView: InlineStickerSearchHostView, coordinator: ()) {
        hostView.tearDown()
    }
}

/// Manages active and animating-out `InlineStickerSearchPanelView` instances so dismissal runs its full slide-out
/// animation even if the user clears the emoji or immediately switches to another one.
@MainActor final class InlineStickerSearchHostView: UIView {
    var environment: EnvironmentValues?
    var peek: StickerPeek?
    var stickerFlight: StickerFlight?
    var onSelect: ((Sticker) -> Void)?

    private var activePanel: InlineStickerSearchPanelView?
    private var departingPanels: [InlineStickerSearchPanelView] = []
    private var currentStickers: [Sticker] = []
    private var currentQuery: String?
    private var leftInset: CGFloat = 0
    private var rightInset: CGFloat = 0
    private var bottomInset: CGFloat = 0
    private var isDark = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(
        stickers: [Sticker],
        query: String?,
        leftInset: CGFloat,
        rightInset: CGFloat,
        bottomInset: CGFloat,
        isDark: Bool,
        animateLayout: (@escaping () -> Void) -> Void
    ) {
        let insetsChanged =
            self.leftInset != leftInset || self.rightInset != rightInset || self.bottomInset != bottomInset
        let appearanceChanged = self.isDark != isDark
        let stickersChanged = currentStickers != stickers
        let queryChanged = currentQuery != query

        self.leftInset = leftInset
        self.rightInset = rightInset
        self.bottomInset = bottomInset
        self.isDark = isDark
        currentStickers = stickers
        currentQuery = query

        if stickers.isEmpty {
            if let panel = activePanel {
                activePanel = nil
                dismiss(panel)
            }
            return
        }

        if let panel = activePanel {
            panel.environment = environment
            panel.peek = peek
            panel.stickerFlight = stickerFlight
            panel.onSelect = onSelect
            if stickersChanged || queryChanged {
                panel.updateResults(stickers, resetScroll: queryChanged)
            }
            if insetsChanged || appearanceChanged {
                let apply = {
                    panel.updateLayout(
                        size: self.bounds.size,
                        leftInset: leftInset,
                        rightInset: rightInset,
                        bottomInset: bottomInset,
                        isDark: isDark,
                        animated: false
                    )
                }
                if insetsChanged && !bounds.size.equalTo(.zero) {
                    animateLayout(apply)
                } else {
                    apply()
                }
            }
        } else {
            let panel = InlineStickerSearchPanelView(isDark: isDark)
            panel.environment = environment
            panel.peek = peek
            panel.stickerFlight = stickerFlight
            panel.onSelect = onSelect
            panel.frame = bounds
            addSubview(panel)
            activePanel = panel
            panel.updateResults(stickers, resetScroll: true)
            if !bounds.size.equalTo(.zero) {
                panel.updateLayout(
                    size: bounds.size,
                    leftInset: leftInset,
                    rightInset: rightInset,
                    bottomInset: bottomInset,
                    isDark: isDark,
                    animated: false
                )
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let panel = activePanel {
            panel.frame = bounds
            if !bounds.size.equalTo(.zero), panel.lastLayoutSize != bounds.size {
                panel.updateLayout(
                    size: bounds.size,
                    leftInset: leftInset,
                    rightInset: rightInset,
                    bottomInset: bottomInset,
                    isDark: isDark,
                    animated: false
                )
            }
        }
        for panel in departingPanels {
            panel.frame = bounds
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let panel = activePanel else { return nil }
        return panel.hitTest(convert(point, to: panel), with: event)
    }

    func tearDown() {
        peek?.close()
        activePanel?.removeFromSuperview()
        activePanel = nil
        for panel in departingPanels {
            panel.layer.removeAllAnimations()
            panel.removeFromSuperview()
        }
        departingPanels.removeAll()
    }

    private func dismiss(_ panel: InlineStickerSearchPanelView) {
        peek?.close()
        panel.isUserInteractionEnabled = false
        departingPanels.append(panel)
        panel.animateOut { [weak self, weak panel] in
            guard let panel else { return }
            panel.removeFromSuperview()
            self?.departingPanels.removeAll { $0 === panel }
        }
    }
}

/// The floating Liquid Glass sticker suggestion sheet, adapted directly from upstream's `InlineReactionSearchPanel`.
@MainActor final class InlineStickerSearchPanelView: UIView {
    private let containerView = UIView()
    private let backgroundContainerView = UIView()
    private let backgroundView = UIVisualEffectView(effect: nil)
    private let stickersView = InlineStickerSearchGridView()

    private var appliedDark: Bool?
    private var validLayout: (size: CGSize, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat)?
    var lastLayoutSize: CGSize? { validLayout?.size }

    var environment: EnvironmentValues? {
        get { stickersView.environment }
        set { stickersView.environment = newValue }
    }
    var peek: StickerPeek? {
        get { stickersView.peek }
        set { stickersView.peek = newValue }
    }
    var stickerFlight: StickerFlight? {
        get { stickersView.stickerFlight }
        set { stickersView.stickerFlight = newValue }
    }
    var onSelect: ((Sticker) -> Void)? {
        get { stickersView.onSelect }
        set { stickersView.onSelect = newValue }
    }

    private static var allowsAnimations: Bool {
        !UIAccessibility.isReduceMotionEnabled && PowerSaving.shared.allows(.interfaceEffects)
    }

    init(isDark: Bool) {
        super.init(frame: .zero)

        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = true

        backgroundView.isUserInteractionEnabled = false
        backgroundView.cornerConfiguration = .corners(radius: .fixed(InlineStickerSearchLayout.cornerRadius))
        backgroundContainerView.isUserInteractionEnabled = false
        backgroundContainerView.addSubview(backgroundView)

        stickersView.layer.cornerRadius = InlineStickerSearchLayout.cornerRadius
        stickersView.layer.cornerCurve = .continuous
        stickersView.clipsToBounds = true

        containerView.addSubview(backgroundContainerView)
        containerView.addSubview(stickersView)
        addSubview(containerView)

        applyGlassEffect(isDark: isDark)

        stickersView.updateBackgroundOffset = { [weak self] offset, animateIn, animated in
            guard let self, self.validLayout != nil else { return }
            let targetFrame = CGRect(origin: CGPoint(x: 0, y: offset), size: .zero)
            if animateIn, Self.allowsAnimations {
                Self.animateSpring {
                    self.backgroundContainerView.frame = targetFrame
                }
            } else if animated, Self.allowsAnimations {
                Self.animateSpring {
                    self.backgroundContainerView.frame = targetFrame
                }
            } else if abs(self.backgroundContainerView.frame.origin.y - offset) > .ulpOfOne {
                self.backgroundContainerView.frame = targetFrame
            }
        }
        stickersView.onWillSend = { [weak self] in
            self?.isUserInteractionEnabled = false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func updateResults(_ stickers: [Sticker], resetScroll: Bool) {
        stickersView.updateItems(stickers, resetScroll: resetScroll)
    }

    func updateLayout(
        size: CGSize,
        leftInset: CGFloat,
        rightInset: CGFloat,
        bottomInset: CGFloat,
        isDark: Bool,
        animated: Bool
    ) {
        validLayout = (size, leftInset, rightInset, bottomInset)
        applyGlassEffect(isDark: isDark)

        containerView.frame = CGRect(origin: .zero, size: size)

        let backgroundSize = CGSize(
            width: size.width,
            height: size.height + InlineStickerSearchLayout.backgroundBottomOverflow
        )
        backgroundView.frame = CGRect(origin: .zero, size: backgroundSize)

        let gridSize = CGSize(width: max(0, size.width - leftInset - rightInset), height: size.height)
        stickersView.frame = CGRect(origin: CGPoint(x: leftInset, y: 0), size: gridSize)
        stickersView.update(size: gridSize, bottomInset: bottomInset, animated: animated)
    }

    /// Slides the visible sheet down out of view over 0.2 s, matching upstream `InlineReactionSearchPanel.animateOut`.
    func animateOut(completion: @escaping () -> Void) {
        guard Self.allowsAnimations else {
            completion()
            return
        }
        let distance = max(0, containerView.bounds.height - backgroundContainerView.frame.minY)
        guard distance > 0 else {
            completion()
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let slide = CABasicAnimation(keyPath: "position.y")
        slide.fromValue = 0.0
        slide.toValue = distance
        slide.duration = 0.2
        slide.isAdditive = true
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        containerView.layer.add(slide, forKey: "inlineStickerSearch.animateOut")
        CATransaction.commit()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let pointInBackground = convert(point, to: backgroundView)
        guard backgroundView.bounds.contains(pointInBackground) else { return nil }
        return super.hitTest(point, with: event)
    }

    private func applyGlassEffect(isDark: Bool) {
        guard appliedDark != isDark else { return }
        appliedDark = isDark
        let effect = UIGlassEffect(style: .regular)
        effect.tintColor = UIColor(white: 1.0, alpha: isDark ? 0.025 : 0.1)
        backgroundView.effect = effect
        backgroundView.overrideUserInterfaceStyle = isDark ? .dark : .light
    }

    /// Upstream `.animated(duration: 0.3, curve: .spring)` timing (`usingSpringWithDamping: 500`, overdamped spring).
    fileprivate static func animateSpring(_ animations: @escaping () -> Void) {
        UIView.animate(
            withDuration: 0.3,
            delay: 0,
            usingSpringWithDamping: 500,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction],
            animations: animations
        )
    }

    /// Upstream `transition.animateOffsetAdditive` on the scroll view layer (nil key so rapid updates stack).
    fileprivate static func animateSpringOffsetAdditive(layer: CALayer, offset: CGFloat) {
        let spring = CASpringAnimation(keyPath: "bounds.origin.y")
        spring.mass = 3
        spring.stiffness = 1000
        spring.damping = 500
        spring.initialVelocity = 0
        spring.fromValue = offset
        spring.toValue = 0.0
        spring.isAdditive = true
        spring.duration = 0.3
        layer.add(spring, forKey: nil)
    }
}

/// Vertical scrollable grid inside `InlineStickerSearchPanelView`, adapted from upstream's
/// `InlineReactionSearchStickersNode`.
@MainActor private final class InlineStickerSearchGridView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let scrollView = UIScrollView()
    private var tapRecognizer: UITapGestureRecognizer?

    private var items: [Sticker] = []
    private var gridLayout = InlineStickerSearchLayout(width: 0, itemCount: 0)
    private var topInset: CGFloat?
    private var itemViews: [String: StickerGridCellView] = [:]

    private var validLayout: (size: CGSize, bottomInset: CGFloat)?
    private var ignoreScrolling = false
    private var animateInOnLayout = false

    var environment: EnvironmentValues?
    var peek: StickerPeek?
    var stickerFlight: StickerFlight?
    var updateBackgroundOffset: ((CGFloat, Bool, Bool) -> Void)?
    var onWillSend: (() -> Void)?
    var onSelect: ((Sticker) -> Void)?

    private static var allowsAnimations: Bool {
        !UIAccessibility.isReduceMotionEnabled && PowerSaving.shared.allows(.interfaceEffects)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.scrollsToTop = false
        scrollView.delaysContentTouches = false
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        addSubview(scrollView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        scrollView.addGestureRecognizer(tap)
        tapRecognizer = tap

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.4
        scrollView.addGestureRecognizer(longPress)
        tap.require(toFail: longPress)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === tapRecognizer, scrollView.isDecelerating {
            return false
        }
        return true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !ignoreScrolling else { return }
        updateVisibleItems(synchronous: false)
        updateBackground(animateIn: false, animated: false)
    }

    private func updateBackground(animateIn: Bool, animated: Bool) {
        guard let topInset else { return }
        let offset = InlineStickerSearchLayout.backgroundOffset(
            contentOffsetY: scrollView.contentOffset.y,
            topInset: topInset
        )
        updateBackgroundOffset?(offset, animateIn, animated)
    }

    private func updateScrollViewMetrics() {
        guard let (size, bottomInset) = validLayout else { return }
        let metrics = gridLayout.scrollMetrics(containerSize: size, bottomInset: bottomInset)
        topInset = metrics.topInset
        scrollView.contentSize = CGSize(width: size.width, height: metrics.contentHeight)
    }

    func updateItems(_ stickers: [Sticker], resetScroll: Bool) {
        items = stickers

        let previousBackgroundOffset: CGFloat? =
            if let topInset {
                InlineStickerSearchLayout.backgroundOffset(
                    contentOffsetY: scrollView.contentOffset.y,
                    topInset: topInset
                )
            } else {
                validLayout?.size.height
            }

        if let (size, _) = validLayout {
            gridLayout = InlineStickerSearchLayout(width: size.width, itemCount: stickers.count)
            ignoreScrolling = true
            updateScrollViewMetrics()
            if resetScroll, scrollView.contentOffset.y != 0 {
                scrollView.contentOffset = .zero
            }
            ignoreScrolling = false
        }

        updateVisibleItems(synchronous: true)

        if let previousBackgroundOffset, let topInset {
            let currentBackgroundOffset = InlineStickerSearchLayout.backgroundOffset(
                contentOffsetY: scrollView.contentOffset.y,
                topInset: topInset
            )
            if abs(currentBackgroundOffset - previousBackgroundOffset) > .ulpOfOne {
                if Self.allowsAnimations {
                    InlineStickerSearchPanelView.animateSpringOffsetAdditive(
                        layer: scrollView.layer,
                        offset: currentBackgroundOffset - previousBackgroundOffset
                    )
                }
                updateBackground(animateIn: false, animated: true)
            }
        } else {
            animateInOnLayout = true
        }
    }

    func update(size: CGSize, bottomInset: CGFloat, animated: Bool) {
        let previousBackgroundOffset: CGFloat? =
            if let topInset {
                InlineStickerSearchLayout.backgroundOffset(
                    contentOffsetY: scrollView.contentOffset.y,
                    topInset: topInset
                )
            } else {
                validLayout?.size.height
            }

        let previousLayout = validLayout
        validLayout = (size, bottomInset)

        if animateInOnLayout {
            updateBackgroundOffset?(size.height, false, false)
        }

        let synchronous =
            previousLayout?.size.width != size.width || previousLayout?.bottomInset != bottomInset
            || gridLayout.itemFrames.count != items.count
        if synchronous {
            gridLayout = InlineStickerSearchLayout(width: size.width, itemCount: items.count)
        }

        ignoreScrolling = true
        scrollView.frame = CGRect(origin: .zero, size: size)
        updateScrollViewMetrics()
        ignoreScrolling = false

        updateVisibleItems(synchronous: synchronous || animateInOnLayout)

        var animateIn = false
        var backgroundAnimated = animated
        if animateInOnLayout {
            animateIn = true
            animateInOnLayout = false
            backgroundAnimated = true
            if let topInset, Self.allowsAnimations {
                let currentBackgroundOffset = InlineStickerSearchLayout.backgroundOffset(
                    contentOffsetY: scrollView.contentOffset.y,
                    topInset: topInset
                )
                let finalBounds = scrollView.bounds
                scrollView.bounds = finalBounds.offsetBy(dx: 0, dy: currentBackgroundOffset - size.height)
                InlineStickerSearchPanelView.animateSpring {
                    self.scrollView.bounds = finalBounds
                }
            }
        } else if let previousBackgroundOffset, let topInset {
            let currentBackgroundOffset = InlineStickerSearchLayout.backgroundOffset(
                contentOffsetY: scrollView.contentOffset.y,
                topInset: topInset
            )
            if abs(currentBackgroundOffset - previousBackgroundOffset) > .ulpOfOne, animated, Self.allowsAnimations {
                InlineStickerSearchPanelView.animateSpringOffsetAdditive(
                    layer: scrollView.layer,
                    offset: currentBackgroundOffset - previousBackgroundOffset
                )
            }
        }

        updateBackground(animateIn: animateIn, animated: backgroundAnimated)
    }

    private func updateVisibleItems(synchronous: Bool) {
        guard validLayout != nil, let topInset else { return }

        let minVisibleY = scrollView.bounds.minY - InlineStickerSearchLayout.preloadMargin
        let maxVisibleY = scrollView.bounds.maxY + InlineStickerSearchLayout.preloadMargin

        var validIds = Set<String>()
        for index in 0..<min(items.count, gridLayout.itemFrames.count) {
            let sticker = items[index]
            let itemFrame = gridLayout.itemFrames[index].offsetBy(dx: 0, dy: topInset)

            if itemFrame.maxY >= minVisibleY {
                let cellView: StickerGridCellView
                let path = StickerLibrary.shared.path(sticker)
                if let existing = itemViews[sticker.id] {
                    cellView = existing
                } else {
                    cellView = StickerGridCellView(frame: itemFrame)
                    cellView.mediaInset = InlineStickerSearchLayout.cellMediaInset
                    itemViews[sticker.id] = cellView
                    scrollView.addSubview(cellView)
                }
                cellView.configure(path: path, emoji: sticker.emoji, synchronousImage: synchronous)
                if cellView.frame != itemFrame {
                    cellView.frame = itemFrame
                }
                validIds.insert(sticker.id)
            }
            if itemFrame.minY > maxVisibleY {
                break
            }
        }

        var removeIds: [String] = []
        for (id, cellView) in itemViews where !validIds.contains(id) {
            removeIds.append(id)
            cellView.removeFromSuperview()
        }
        for id in removeIds {
            itemViews.removeValue(forKey: id)
        }
    }

    private func hitItem(at pointInScrollView: CGPoint) -> (Sticker, StickerGridCellView)? {
        guard let topInset else { return nil }
        for index in 0..<min(items.count, gridLayout.itemFrames.count) {
            let itemFrame = gridLayout.itemFrames[index].offsetBy(dx: 0, dy: topInset)
            if itemFrame.contains(pointInScrollView), let cellView = itemViews[items[index].id] {
                return (items[index], cellView)
            }
        }
        return nil
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let point = recognizer.location(in: scrollView)
        guard let (sticker, cell) = hitItem(at: point) else { return }
        triggerSend(sticker, from: cell)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            let point = recognizer.location(in: scrollView)
            guard let (sticker, cell) = hitItem(at: point),
                let window = cell.window,
                let environment,
                let peek
            else { return }
            let path = StickerLibrary.shared.path(sticker)
            let source = cell.mediaFrame(in: window)
            let sendAction = StickerPeek.Action(
                id: "send",
                title: String(localized: "Send Sticker"),
                systemImage: "paperplane",
                run: { [weak self, weak cell] in
                    guard let self else { return }
                    if let cell {
                        self.triggerSend(sticker, from: cell)
                    } else {
                        self.onSelect?(sticker)
                    }
                }
            )
            let peekSticker = StickerPeek.Sticker(
                id: "inline:\(sticker.id)",
                emoji: sticker.emoji,
                view: AnyView(StickerThumbnail(path: path)),
                send: { [weak self] in self?.onSelect?(sticker) },
                actions: [sendAction]
            )
            peek.beginLongPress(peekSticker, source: source, environment: environment)
        case .ended, .cancelled, .failed:
            peek?.endLongPress()
        default:
            break
        }
    }

    private func triggerSend(_ sticker: Sticker, from cell: StickerGridCellView) {
        onWillSend?()
        let path = StickerLibrary.shared.path(sticker)
        if let window = cell.window {
            stickerFlight?.launch(
                path: path,
                frame: cell.mediaFrame(in: window),
                sourceView: cell,
                snapshot: cell.makeFlightSnapshot(),
                lottieElapsed: cell.currentLottieElapsed,
                holdInWindow: window
            )
        }
        onSelect?(sticker)
    }
}
