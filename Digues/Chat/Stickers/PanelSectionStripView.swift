// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE
import SwiftUI
import UIKit

/// Marker subclass so `ComposerLift` and `StickerPages` can arbitrate gestures with the top strip cleanly.
final class PanelStripScrollView: UIScrollView {}

/// UIKit top section strip: fixed 28pt frames, a single spring-sliding highlight pill, viewport-only recycled icons,
/// and two-neighbor `scrollRectToVisible` following that never jumps under the user's finger.
@MainActor final class PanelSectionStripView: UIView, UIScrollViewDelegate {
    struct Item: Equatable {
        enum Content: Equatable {
            case symbol(String)
            case sticker(path: String?)
        }

        let id: String
        let content: Content
        let isRound: Bool
        let accessibilityLabel: String
    }

    let scrollView = PanelStripScrollView()
    var onSelect: ((String) -> Void)?

    private var items: [Item] = []
    private var layout = PanelStripLayout(count: 0)
    private var selectedID: String?
    private var ignoreScrolling = false
    private let highlightView = UIView()
    private var visibleViews: [String: StripIconView] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.scrollsToTop = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.delaysContentTouches = false
        scrollView.delegate = self
        addSubview(scrollView)

        highlightView.isUserInteractionEnabled = false
        highlightView.layer.cornerCurve = .continuous
        highlightView.isHidden = true
        scrollView.addSubview(highlightView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        scrollView.addGestureRecognizer(tap)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyPalette()
        }
        applyPalette()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(items: [Item], selectedID: String?, animated: Bool) {
        let itemsChanged = items != self.items
        if itemsChanged {
            self.items = items
            layout = PanelStripLayout(count: items.count)
            ignoreScrolling = true
            scrollView.contentSize = CGSize(width: layout.contentWidth, height: PanelStripLayout.height)
            ignoreScrolling = false
            // Drop views whose ids were removed.
            let valid = Set(items.map(\.id))
            for (id, view) in visibleViews where !valid.contains(id) {
                view.stop()
                view.removeFromSuperview()
                visibleViews.removeValue(forKey: id)
            }
            updateVisibleItems()
        }
        setSelected(selectedID, animated: animated && !itemsChanged)
    }

    func setSelected(_ id: String?, animated: Bool) {
        let changed = selectedID != id
        selectedID = id
        updateHighlight(animated: animated && changed)
        updateSymbolTints()
        if changed, let id, let index = items.firstIndex(where: { $0.id == id }),
            !scrollView.isDragging, !scrollView.isDecelerating, scrollView.bounds.width > 0
        {
            let target = layout.scrollToVisibleRect(for: index)
            scrollView.scrollRectToVisible(target, animated: animated)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard scrollView.frame != bounds else { return }
        ignoreScrolling = true
        scrollView.frame = bounds
        scrollView.contentSize = CGSize(width: layout.contentWidth, height: PanelStripLayout.height)
        ignoreScrolling = false
        updateVisibleItems()
        updateHighlight(animated: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !ignoreScrolling else { return }
        updateVisibleItems()
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let point = recognizer.location(in: scrollView)
        guard let index = layout.itemIndex(atX: point.x), items.indices.contains(index) else { return }
        onSelect?(items[index].id)
    }

    private func updateVisibleItems() {
        guard scrollView.bounds.width > 0 else { return }
        let expanded = scrollView.bounds.insetBy(dx: -64, dy: 0)
        let indices = layout.visibleIndices(in: expanded)
        var keep = Set<String>()
        keep.reserveCapacity(indices.count)

        for index in indices {
            let item = items[index]
            keep.insert(item.id)
            let frame = layout.itemFrame(at: index)
            let view: StripIconView
            if let existing = visibleViews[item.id] {
                view = existing
            } else {
                view = StripIconView()
                scrollView.addSubview(view)
                visibleViews[item.id] = view
            }
            view.frame = frame
            view.configure(item: item, selected: item.id == selectedID, isDark: isDark)
        }

        for (id, view) in visibleViews where !keep.contains(id) {
            view.stop()
            view.removeFromSuperview()
            visibleViews.removeValue(forKey: id)
        }
    }

    private func updateHighlight(animated: Bool) {
        guard let selectedID, let index = items.firstIndex(where: { $0.id == selectedID }) else {
            highlightView.isHidden = true
            return
        }
        let item = items[index]
        let frame = layout.itemFrame(at: index)
        let radius: CGFloat = item.isRound ? PanelStripLayout.itemSide / 2 : 10
        let wasHidden = highlightView.isHidden
        highlightView.isHidden = false

        if animated, !wasHidden, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.highlightView.frame = frame
                self.highlightView.layer.cornerRadius = radius
            }
        } else {
            highlightView.layer.removeAllAnimations()
            highlightView.frame = frame
            highlightView.layer.cornerRadius = radius
        }
    }

    private func updateSymbolTints() {
        for item in items {
            visibleViews[item.id]?.updateSelection(item.id == selectedID, isDark: isDark)
        }
    }

    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    private func applyPalette() {
        highlightView.backgroundColor =
            isDark
            ? UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.25)
            : UIColor(red: 0.522, green: 0.557, blue: 0.6, alpha: 0.2)
        updateSymbolTints()
    }
}

@MainActor private final class StripIconView: UIView {
    private let imageView = UIImageView()
    private var lottiePlayer: LottieFramesPlayer?
    private var currentContent: PanelSectionStripView.Item.Content?
    private var loadTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = (bounds.width - PanelStripLayout.iconSide) / 2
        let iconFrame = CGRect(x: inset, y: inset, width: PanelStripLayout.iconSide, height: PanelStripLayout.iconSide)
        imageView.frame = iconFrame
        lottiePlayer?.frame = iconFrame
    }

    func configure(item: PanelSectionStripView.Item, selected: Bool, isDark: Bool) {
        accessibilityLabel = item.accessibilityLabel
        accessibilityTraits = selected ? [.button, .selected] : .button
        guard currentContent != item.content else {
            updateSelection(selected, isDark: isDark)
            return
        }
        currentContent = item.content
        loadTask?.cancel()
        loadTask = nil

        switch item.content {
        case .symbol(let name):
            tearDownLottie()
            let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
            imageView.image = UIImage(systemName: name, withConfiguration: config)
            imageView.isHidden = false
            updateSelection(selected, isDark: isDark)
        case .sticker(let path):
            guard let path else {
                tearDownLottie()
                imageView.image = nil
                imageView.isHidden = true
                return
            }
            if path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") {
                imageView.isHidden = true
                let player = lottiePlayer ?? makeLottiePlayer()
                let playback: LottieFramesPlayer.Playback =
                    PowerSaving.shared.allows(.stickerAnimations) ? .loop : .still
                if let animation = LottieSticker.cached(path) {
                    player.show(animation, key: path, playback: playback, tier: .strip)
                } else {
                    player.stop()
                    player.layer.contents = LottieSticker.poster(path)?.cgImage
                    loadTask = Task { [weak self, weak player] in
                        let animation = await LottieSticker.animation(path)
                        guard !Task.isCancelled, let self, let player, self.currentContent == .sticker(path: path),
                            let animation
                        else { return }
                        player.show(animation, key: path, playback: playback, tier: .strip)
                    }
                }
            } else {
                tearDownLottie()
                imageView.isHidden = false
                if let cached = BubbleImageCache.cached(path)?.image {
                    imageView.image = cached
                } else {
                    imageView.image = nil
                    loadTask = Task { [weak self] in
                        let loaded = await BubbleImageCache.load(path, isVideo: false)
                        guard !Task.isCancelled, let self, self.currentContent == .sticker(path: path) else { return }
                        self.imageView.image = loaded?.image
                    }
                }
            }
        }
    }

    func updateSelection(_ selected: Bool, isDark: Bool) {
        accessibilityTraits = selected ? [.button, .selected] : .button
        guard case .symbol = currentContent else { return }
        imageView.tintColor =
            selected
            ? (isDark ? UIColor(white: 0.627, alpha: 1) : UIColor(red: 0.302, green: 0.333, blue: 0.38, alpha: 1))
            : (isDark ? UIColor(white: 0.573, alpha: 1) : UIColor(red: 0.522, green: 0.557, blue: 0.6, alpha: 1))
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        lottiePlayer?.stop()
    }

    private func makeLottiePlayer() -> LottieFramesPlayer {
        let player = LottieFramesPlayer()
        addSubview(player)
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
