import SwiftUI
import UIKit

/// Horizontal pill strip for New Design Home filters (`All` and custom chat folders) with unread counts,
/// retained long-press context menu bridges, and a sliding active pill driven by `ChatFolderPagerState.onProgress`.
final class ModernFilterBar: UIView {
    struct Pill: Equatable, Hashable {
        let id: String
        let title: String
        var unreadCount: Int = 0
        var dotColor: UIColor? = nil
        var hasMenu: Bool = false
    }

    var onSelect: ((String) -> Void)?
    var menuProvider: ((String) -> UIMenu?)?
    /// When true, `setProgress` drives the sliding lens during interactive pager swipes and spring settles.
    var tracksPagerProgress = false

    private let scrollView = UIScrollView()
    private let contentContainer = UIView()
    private let stackView = PillStackView()
    private let activeLensView = UIView()

    private var pills: [Pill] = []
    private var selectedId = ""
    private var orderedButtons: [UIButton] = []
    /// Selected-style copies inside the lens, which clips them so each glyph matches the pill behind it.
    private var activeButtons: [UIButton] = []
    private var widthConstraints: [NSLayoutConstraint] = []
    private var stripAnchor: (progress: CGFloat, delta: CGFloat) = (0, 0)
    private var inactiveBackings: [UIView] = []
    /// Retained strongly because `UIContextMenuInteraction.delegate` is weak.
    private(set) var menuBridges: [ContextMenuBridge] = []
    private var progress: CGFloat = 0
    private var currentTheme = DiguesTheme.classic

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        activeLensView.layer.cornerRadius = 17
        activeLensView.layer.cornerCurve = .continuous
        activeLensView.clipsToBounds = true
        activeLensView.isUserInteractionEnabled = false
        activeLensView.accessibilityElementsHidden = true

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8
        stackView.onLayout = { [weak self] in self?.layoutBackingsAndLens() }

        addSubview(scrollView)
        scrollView.addSubview(contentContainer)
        contentContainer.addSubview(stackView)
        contentContainer.addSubview(activeLensView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),

            contentContainer.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentContainer.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),

            stackView.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 2),
            stackView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -2),
            stackView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in
            self.applyTheme(self.currentTheme)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(pills: [Pill], selectedId: String) {
        let structureChanged = pills.map(\.id) != self.pills.map(\.id) || pills.map(\.hasMenu) != self.pills.map(\.hasMenu)
        let contentChanged = pills != self.pills
        let selectionChanged = selectedId != self.selectedId
        self.pills = pills
        self.selectedId = selectedId

        if structureChanged {
            for view in stackView.arrangedSubviews {
                stackView.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            for backing in inactiveBackings {
                backing.removeFromSuperview()
            }
            for button in activeButtons {
                button.removeFromSuperview()
            }
            orderedButtons.removeAll()
            activeButtons.removeAll()
            widthConstraints.removeAll()
            inactiveBackings.removeAll()
            menuBridges.removeAll()

            for pill in pills {
                let backing = UIView()
                backing.layer.cornerCurve = .continuous
                backing.clipsToBounds = true
                backing.isUserInteractionEnabled = false
                contentContainer.insertSubview(backing, belowSubview: stackView)
                inactiveBackings.append(backing)

                let button = UIButton(configuration: .plain())
                let width = button.widthAnchor.constraint(equalToConstant: 0)
                width.isActive = true
                widthConstraints.append(width)
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
                button.addAction(
                    UIAction { [weak self] _ in
                        self?.onSelect?(pill.id)
                    }, for: .touchUpInside)
                if pill.hasMenu {
                    let bridge = ContextMenuBridge(pillId: pill.id, bar: self)
                    menuBridges.append(bridge)
                    button.addInteraction(UIContextMenuInteraction(delegate: bridge))
                }
                stackView.addArrangedSubview(button)
                orderedButtons.append(button)

                let active = UIButton(configuration: .plain())
                active.isUserInteractionEnabled = false
                activeLensView.addSubview(active)
                activeButtons.append(active)
            }
            progress = CGFloat(pills.firstIndex { $0.id == selectedId } ?? 0)
            applyContent()
            layoutIfNeeded()
            scrollLensIntoView(animated: false)
        } else if contentChanged || selectionChanged {
            applyContent()
            guard !tracksPagerProgress, selectionChanged, let index = pills.firstIndex(where: { $0.id == selectedId }) else {
                return
            }
            layoutIfNeeded()
            let animated = !UIAccessibility.isReduceMotionEnabled
            progress = CGFloat(index)
            UIView.animate(
                withDuration: animated ? 0.3 : 0, delay: 0,
                options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]
            ) {
                self.layoutLens()
            }
            scrollLensIntoView(animated: animated)
        }
    }

    /// Slides the lens during pager swipes and settles. Geometry and opacity only: no text, font or constraint changes.
    func setProgress(_ newProgress: CGFloat) {
        guard !orderedButtons.isEmpty else { return }
        let clamped = min(max(newProgress, 0), CGFloat(orderedButtons.count - 1))
        guard clamped != progress else { return }
        if progress == progress.rounded(), scrollView.bounds.width > 0 {
            stripAnchor = (progress, scrollView.contentOffset.x - centeredOffsetX())
        }
        progress = clamped
        layoutLens()
        guard scrollView.bounds.width > 0, !scrollView.isTracking, !scrollView.isDecelerating else { return }
        // Fades out any manual strip scroll over the first page instead of snapping it back to the lens.
        let remaining = max(0, 1 - abs(progress - stripAnchor.progress))
        scrollView.contentOffset.x = centeredOffsetX() + stripAnchor.delta * remaining
    }

    /// Reapplies theme colors and typography immediately when the theme or text size changes.
    func applyTheme(_ theme: DiguesTheme) {
        currentTheme = theme
        applyContent()
    }

    private func applyContent() {
        activeLensView.backgroundColor = UIColor(currentTheme.list.primaryText).resolvedColor(with: traitCollection)
        let activeText = UIColor(currentTheme.chatList.background).resolvedColor(with: traitCollection)
        let inactiveBackground = UIColor(currentTheme.list.blockCardBackground).resolvedColor(with: traitCollection)
        let inactiveText = UIColor(currentTheme.chatList.previewText).resolvedColor(with: traitCollection)
        for (index, pill) in pills.enumerated() where index < orderedButtons.count {
            inactiveBackings[index].backgroundColor = inactiveBackground
            let button = orderedButtons[index]
            let activeButton = activeButtons[index]
            button.configuration = configuration(for: pill, color: inactiveText, weight: .medium)
            activeButton.configuration = configuration(for: pill, color: activeText, weight: .semibold)
            // Reserve each pill's semibold width so selecting it never shifts its neighbours.
            widthConstraints[index].constant = ceil(activeButton.intrinsicContentSize.width)
            button.accessibilityLabel = pill.title
            button.accessibilityValue = pill.unreadCount > 0 ? String(localized: "\(pill.unreadCount) unread") : nil
            if pill.id == selectedId {
                button.accessibilityTraits.insert(.selected)
            } else {
                button.accessibilityTraits.remove(.selected)
            }
        }
        stackView.setNeedsLayout()
    }

    private func configuration(for pill: Pill, color: UIColor, weight: UIFont.Weight) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        config.baseForegroundColor = color
        let font = DiguesSystemFont.uiFont(
            size: DiguesTypography.scaled(13.5, compatibleWith: traitCollection), weight: weight)
        let label = pill.unreadCount > 0 ? "\(pill.title)  \(pill.unreadCount)" : pill.title
        config.attributedTitle = AttributedString(label, attributes: AttributeContainer([.font: font]))
        if let dotColor = pill.dotColor {
            config.image = UIImage(
                systemName: "circle.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 7, weight: .regular))?
                .withTintColor(dotColor, renderingMode: .alwaysOriginal)
            config.imagePadding = 6
        }
        return config
    }

    private func layoutBackingsAndLens() {
        for (index, button) in orderedButtons.enumerated() where index < inactiveBackings.count {
            let frame = stackView.convert(button.frame, to: contentContainer)
            inactiveBackings[index].frame = frame
            inactiveBackings[index].layer.cornerRadius = frame.height / 2
            activeButtons[index].frame = frame
        }
        layoutLens()
    }

    private func layoutLens() {
        guard !orderedButtons.isEmpty else {
            activeLensView.isHidden = true
            return
        }
        let maxIndex = orderedButtons.count - 1
        let clamped = min(max(progress, 0), CGFloat(maxIndex))
        let lower = Int(floor(clamped))
        let upper = min(lower + 1, maxIndex)
        let fraction = clamped - CGFloat(lower)
        let from = inactiveBackings[lower].frame
        let to = inactiveBackings[upper].frame
        guard from.width > 0 else { return }

        let frame = CGRect(
            x: from.minX + (to.minX - from.minX) * fraction,
            y: from.minY,
            width: from.width + (to.width - from.width) * fraction,
            height: from.height)
        activeLensView.isHidden = false
        activeLensView.frame = frame
        // Keeps the active copies stationary in container coordinates while the lens slides over them.
        activeLensView.bounds.origin = frame.origin
        activeLensView.layer.cornerRadius = frame.height / 2
        for (index, backing) in inactiveBackings.enumerated() {
            backing.alpha = min(1, abs(clamped - CGFloat(index)))
        }
    }

    private func centeredOffsetX() -> CGFloat {
        let visibleWidth = scrollView.bounds.width
        let insets = scrollView.adjustedContentInset
        let maxOffsetX = max(-insets.left, scrollView.contentSize.width - visibleWidth + insets.right)
        return min(max(activeLensView.frame.midX - visibleWidth / 2, -insets.left), maxOffsetX)
    }

    private func scrollLensIntoView(animated: Bool) {
        guard scrollView.bounds.width > 0 else { return }
        scrollView.setContentOffset(CGPoint(x: centeredOffsetX(), y: 0), animated: animated)
    }

    /// Test hooks for verifying pill geometry and lens alignment without exposing internal views.
    var pillFramesForTesting: [CGRect] {
        inactiveBackings.map(\.frame)
    }

    var activeLensFrameForTesting: CGRect {
        activeLensView.frame
    }

    var inactiveBackingAlphasForTesting: [CGFloat] {
        inactiveBackings.map(\.alpha)
    }

    /// Reports when Auto Layout has placed the buttons, so the backings and lens never use a stale frame.
    private final class PillStackView: UIStackView {
        var onLayout: (() -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    final class ContextMenuBridge: NSObject, UIContextMenuInteractionDelegate {
        let pillId: String
        weak var bar: ModernFilterBar?

        init(pillId: String, bar: ModernFilterBar) {
            self.pillId = pillId
            self.bar = bar
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let menu = bar?.menuProvider?(pillId) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
        }
    }
}
