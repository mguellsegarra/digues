import SwiftUI
import UIKit

/// Horizontal pill strip for New Design Home filters (`All` and custom chat folders) with unread counts,
/// retained long-press context menu bridges, and a sliding active pill driven by `ChatFolderPagerState.onProgress`.
final class ModernFilterBar: UIView {
    struct Pill: Equatable, Hashable {
        let id: String
        let title: String
        var unreadCount: Int = 0
        var hasUnmutedUnread: Bool = true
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
    private var orderedPills: [FilterPillView] = []
    /// Selected-style copies inside the lens, which clips them so each glyph matches the pill behind it.
    private var activePills: [FilterPillView] = []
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
            for pillView in activePills {
                pillView.removeFromSuperview()
            }
            orderedPills.removeAll()
            activePills.removeAll()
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

                let pillView = FilterPillView()
                let width = pillView.widthAnchor.constraint(equalToConstant: 0)
                width.isActive = true
                widthConstraints.append(width)
                pillView.addAction(
                    UIAction { [weak self] _ in
                        self?.onSelect?(pill.id)
                    }, for: .touchUpInside)
                if pill.hasMenu {
                    let bridge = ContextMenuBridge(pillId: pill.id, bar: self)
                    menuBridges.append(bridge)
                    pillView.addInteraction(UIContextMenuInteraction(delegate: bridge))
                }
                stackView.addArrangedSubview(pillView)
                orderedPills.append(pillView)

                let active = FilterPillView()
                active.isUserInteractionEnabled = false
                active.isAccessibilityElement = false
                activeLensView.addSubview(active)
                activePills.append(active)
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
        guard !orderedPills.isEmpty else { return }
        let clamped = min(max(newProgress, 0), CGFloat(orderedPills.count - 1))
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
        let activeBadgeBackground = UIColor(currentTheme.chatList.unreadBadgeActiveBackground)
            .resolvedColor(with: traitCollection)
        let mutedBadgeBackground = UIColor(currentTheme.chatList.unreadBadgeMutedBackground)
            .resolvedColor(with: traitCollection)
        let badgeText = UIColor(currentTheme.chatList.unreadBadgeText).resolvedColor(with: traitCollection)
        let fontSize = DiguesTypography.scaled(13.5, compatibleWith: traitCollection)
        let inactiveFont = DiguesSystemFont.uiFont(size: fontSize, weight: .medium)
        let activeFont = DiguesSystemFont.uiFont(size: fontSize, weight: .semibold)
        let badgeFont = DiguesSystemFont.uiFont(size: 12, weight: .semibold)

        for (index, pill) in pills.enumerated() where index < orderedPills.count {
            inactiveBackings[index].backgroundColor = inactiveBackground
            let pillView = orderedPills[index]
            let activePill = activePills[index]
            let badgeBackground = pill.hasUnmutedUnread ? activeBadgeBackground : mutedBadgeBackground
            pillView.configure(
                pill: pill,
                textColor: inactiveText,
                font: inactiveFont,
                badgeBackground: badgeBackground,
                badgeTextColor: badgeText,
                badgeFont: badgeFont)
            activePill.configure(
                pill: pill,
                textColor: activeText,
                font: activeFont,
                badgeBackground: badgeBackground,
                badgeTextColor: badgeText,
                badgeFont: badgeFont)
            // Reserve each pill's semibold width so selecting it never shifts its neighbours.
            widthConstraints[index].constant = ceil(activePill.intrinsicContentSize.width)
            pillView.accessibilityLabel = pill.title
            pillView.accessibilityValue = pill.unreadCount > 0 ? String(localized: "\(pill.unreadCount) unread") : nil
            if pill.id == selectedId {
                pillView.accessibilityTraits.insert(.selected)
            } else {
                pillView.accessibilityTraits.remove(.selected)
            }
        }
        stackView.setNeedsLayout()
    }

    private func layoutBackingsAndLens() {
        for (index, pillView) in orderedPills.enumerated() where index < inactiveBackings.count {
            let frame = stackView.convert(pillView.frame, to: contentContainer)
            inactiveBackings[index].frame = frame
            inactiveBackings[index].layer.cornerRadius = frame.height / 2
            activePills[index].frame = frame
        }
        layoutLens()
    }

    private func layoutLens() {
        guard !orderedPills.isEmpty else {
            activeLensView.isHidden = true
            return
        }
        let maxIndex = orderedPills.count - 1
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

    /// Test hooks for verifying pill geometry, lens alignment and badge state without exposing internal views.
    var pillFramesForTesting: [CGRect] {
        inactiveBackings.map(\.frame)
    }

    var activeLensFrameForTesting: CGRect {
        activeLensView.frame
    }

    var inactiveBackingAlphasForTesting: [CGFloat] {
        inactiveBackings.map(\.alpha)
    }

    struct BadgeStateForTesting {
        let isHidden: Bool
        let text: String?
        let backgroundColor: UIColor?
    }

    var pillBadgesForTesting: [BadgeStateForTesting] {
        orderedPills.map {
            BadgeStateForTesting(
                isHidden: $0.badgeContainer.isHidden,
                text: $0.badgeLabel.text,
                backgroundColor: $0.badgeContainer.backgroundColor)
        }
    }

    private final class FilterPillView: UIControl {
        private let contentStack = UIStackView()
        private let dotView = UIView()
        private let titleLabel = UILabel()
        let badgeContainer = UIView()
        let badgeLabel = UILabel()

        private var leadingConstraint: NSLayoutConstraint!
        private var trailingConstraint: NSLayoutConstraint!
        private var centerXConstraint: NSLayoutConstraint!
        private var badgeLeadingConstraint: NSLayoutConstraint!
        private var badgeTrailingConstraint: NSLayoutConstraint!

        private static let dotSize: CGFloat = 7
        private static let baseHeight: CGFloat = 34
        private static let horizontalInset: CGFloat = 14
        private static let badgeTrailingInset: CGFloat = 8
        private static let badgeHeight: CGFloat = 18

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityTraits = .button

            contentStack.translatesAutoresizingMaskIntoConstraints = false
            contentStack.axis = .horizontal
            contentStack.alignment = .center
            contentStack.spacing = 6
            contentStack.isUserInteractionEnabled = false

            dotView.translatesAutoresizingMaskIntoConstraints = false
            dotView.layer.cornerRadius = Self.dotSize / 2
            dotView.clipsToBounds = true
            dotView.isHidden = true

            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

            badgeContainer.translatesAutoresizingMaskIntoConstraints = false
            badgeContainer.layer.cornerRadius = Self.badgeHeight / 2
            badgeContainer.layer.cornerCurve = .continuous
            badgeContainer.clipsToBounds = true
            badgeContainer.isHidden = true
            badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
            badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            badgeLabel.textAlignment = .center
            badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
            badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            badgeContainer.addSubview(badgeLabel)

            contentStack.addArrangedSubview(dotView)
            contentStack.addArrangedSubview(titleLabel)
            contentStack.addArrangedSubview(badgeContainer)
            addSubview(contentStack)

            leadingConstraint = contentStack.leadingAnchor.constraint(
                greaterThanOrEqualTo: leadingAnchor, constant: Self.horizontalInset)
            trailingConstraint = contentStack.trailingAnchor.constraint(
                lessThanOrEqualTo: trailingAnchor, constant: -Self.horizontalInset)
            centerXConstraint = contentStack.centerXAnchor.constraint(equalTo: centerXAnchor)
            centerXConstraint.priority = UILayoutPriority(750)

            badgeLeadingConstraint = badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor)
            badgeTrailingConstraint = badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor)

            NSLayoutConstraint.activate([
                heightAnchor.constraint(greaterThanOrEqualToConstant: Self.baseHeight),
                dotView.widthAnchor.constraint(equalToConstant: Self.dotSize),
                dotView.heightAnchor.constraint(equalToConstant: Self.dotSize),

                contentStack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 7),
                contentStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -7),
                contentStack.centerYAnchor.constraint(equalTo: centerYAnchor),
                leadingConstraint,
                trailingConstraint,
                centerXConstraint,

                badgeContainer.heightAnchor.constraint(equalToConstant: Self.badgeHeight),
                badgeContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.badgeHeight),
                badgeLeadingConstraint,
                badgeTrailingConstraint,
                badgeLabel.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func configure(
            pill: Pill,
            textColor: UIColor,
            font: UIFont,
            badgeBackground: UIColor,
            badgeTextColor: UIColor,
            badgeFont: UIFont
        ) {
            titleLabel.text = pill.title
            titleLabel.font = font
            titleLabel.textColor = textColor

            if let dotColor = pill.dotColor {
                dotView.backgroundColor = dotColor
                dotView.isHidden = false
            } else {
                dotView.isHidden = true
            }

            let hasBadge = pill.unreadCount > 0
            badgeContainer.isHidden = !hasBadge
            if hasBadge {
                badgeLabel.text = pill.unreadCount > 999 ? "999+" : "\(pill.unreadCount)"
                badgeLabel.font = badgeFont
                badgeLabel.textColor = badgeTextColor
                badgeContainer.backgroundColor = badgeBackground
                let pad: CGFloat = pill.unreadCount < 10 ? 0 : 5
                badgeLeadingConstraint.constant = pad
                badgeTrailingConstraint.constant = -pad
                trailingConstraint.constant = -Self.badgeTrailingInset
                centerXConstraint.constant = (Self.horizontalInset - Self.badgeTrailingInset) / 2
            } else {
                badgeLabel.text = nil
                trailingConstraint.constant = -Self.horizontalInset
                centerXConstraint.constant = 0
            }
            invalidateIntrinsicContentSize()
        }

        override var intrinsicContentSize: CGSize {
            let titleSize = titleLabel.intrinsicContentSize
            let hasDot = !dotView.isHidden
            let hasBadge = !badgeContainer.isHidden

            var contentWidth = ceil(titleSize.width)
            if hasDot {
                contentWidth += Self.dotSize + contentStack.spacing
            }
            if hasBadge {
                let textWidth = ceil(badgeLabel.intrinsicContentSize.width)
                let horizontalPad = badgeLeadingConstraint.constant - badgeTrailingConstraint.constant
                let badgeWidth = max(Self.badgeHeight, textWidth + horizontalPad)
                contentWidth += contentStack.spacing + badgeWidth
            }

            let trailing = hasBadge ? Self.badgeTrailingInset : Self.horizontalInset
            let width = Self.horizontalInset + contentWidth + trailing
            let contentHeight = max(ceil(titleSize.height), hasBadge ? Self.badgeHeight : 0)
            let height = max(Self.baseHeight, contentHeight + 14)
            return CGSize(width: width, height: height)
        }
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
