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
    private let stackView = UIStackView()
    private let activeLensView = UIView()

    private var pills: [Pill] = []
    private var selectedId = ""
    private var orderedButtons: [UIButton] = []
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
        activeLensView.clipsToBounds = true
        activeLensView.isUserInteractionEnabled = false

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8

        addSubview(scrollView)
        scrollView.addSubview(contentContainer)
        contentContainer.addSubview(activeLensView)
        contentContainer.addSubview(stackView)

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

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutBackingsAndLens()
    }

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
            orderedButtons.removeAll()
            inactiveBackings.removeAll()
            menuBridges.removeAll()

            for pill in pills {
                let backing = UIView()
                backing.clipsToBounds = true
                backing.isUserInteractionEnabled = false
                contentContainer.insertSubview(backing, belowSubview: activeLensView)
                inactiveBackings.append(backing)

                var config = UIButton.Configuration.plain()
                config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
                let button = UIButton(configuration: config)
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
            }
            if let index = pills.firstIndex(where: { $0.id == selectedId }) {
                progress = CGFloat(index)
            } else {
                progress = 0
            }
            applyProgressAppearance(scrollIntoView: false)
            setNeedsLayout()
        } else if contentChanged || selectionChanged {
            let shouldScroll = !tracksPagerProgress && selectionChanged
            if shouldScroll, let index = pills.firstIndex(where: { $0.id == selectedId }) {
                progress = CGFloat(index)
            }
            applyProgressAppearance(
                scrollIntoView: shouldScroll,
                animated: shouldScroll && !UIAccessibility.isReduceMotionEnabled)
            setNeedsLayout()
        }
    }

    /// Drives the sliding active capsule continuously during interactive pager swipes and spring settles.
    func setProgress(_ newProgress: CGFloat) {
        guard !orderedButtons.isEmpty else { return }
        let clamped = min(max(newProgress, 0), CGFloat(orderedButtons.count - 1))
        progress = clamped
        applyProgressAppearance(scrollIntoView: true)
    }

    /// Reapplies theme colors and Inter typography immediately when the theme or text size changes.
    func applyTheme(_ theme: DiguesTheme) {
        currentTheme = theme
        applyProgressAppearance(scrollIntoView: false)
        setNeedsLayout()
    }

    private func applyProgressAppearance(scrollIntoView: Bool, animated: Bool = false) {
        let activeBackground = UIColor(currentTheme.list.primaryText).resolvedColor(with: traitCollection)
        let activeText = UIColor(currentTheme.chatList.background).resolvedColor(with: traitCollection)
        let inactiveBackground = UIColor(currentTheme.list.blockCardBackground).resolvedColor(with: traitCollection)
        let inactiveText = UIColor(currentTheme.chatList.previewText).resolvedColor(with: traitCollection)

        activeLensView.backgroundColor = activeBackground
        for backing in inactiveBackings {
            backing.backgroundColor = inactiveBackground
        }

        let fontSize = DiguesTypography.scaled(13.5, compatibleWith: traitCollection)
        for (index, pill) in pills.enumerated() where index < orderedButtons.count {
            let button = orderedButtons[index]
            let weightFactor = max(0, 1 - abs(progress - CGFloat(index)))
            let color = Self.lerpColor(from: inactiveText, to: activeText, fraction: weightFactor)
            let font = DiguesSystemFont.uiFont(size: fontSize, weight: weightFactor > 0.5 ? .semibold : .medium)
            let label = pill.unreadCount > 0 ? "\(pill.title)  \(pill.unreadCount)" : pill.title
            var config = button.configuration ?? UIButton.Configuration.plain()
            config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
            config.baseForegroundColor = color
            config.attributedTitle = AttributedString(label, attributes: AttributeContainer([.font: font]))
            if let dotColor = pill.dotColor {
                let dot = UIImage(
                    systemName: "circle.fill",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 7, weight: .regular))?
                    .withTintColor(dotColor, renderingMode: .alwaysOriginal)
                config.image = dot
                config.imagePadding = 6
            } else {
                config.image = nil
                config.imagePadding = 0
            }
            button.configuration = config
            button.accessibilityLabel = pill.title
            button.accessibilityValue = pill.unreadCount > 0 ? String(localized: "\(pill.unreadCount) unread") : nil
            if pill.id == selectedId {
                button.accessibilityTraits.insert(.selected)
            } else {
                button.accessibilityTraits.remove(.selected)
            }
        }

        layoutBackingsAndLens()
        if scrollIntoView {
            scrollLensIntoView(animated: animated)
        }
    }

    private func layoutBackingsAndLens() {
        guard !orderedButtons.isEmpty else {
            activeLensView.isHidden = true
            return
        }
        contentContainer.layoutIfNeeded()
        for (index, button) in orderedButtons.enumerated() where index < inactiveBackings.count {
            inactiveBackings[index].frame = button.frame
            inactiveBackings[index].layer.cornerRadius = button.frame.height / 2
        }
        let maxIndex = orderedButtons.count - 1
        let clamped = min(max(progress, 0), CGFloat(maxIndex))
        let lower = Int(floor(clamped))
        let upper = min(lower + 1, maxIndex)
        let fraction = clamped - CGFloat(lower)
        let fromFrame = orderedButtons[lower].frame
        let toFrame = orderedButtons[upper].frame
        guard fromFrame.width > 0 else { return }

        let x = fromFrame.minX + (toFrame.minX - fromFrame.minX) * fraction
        let width = fromFrame.width + (toFrame.width - fromFrame.width) * fraction
        activeLensView.isHidden = false
        activeLensView.frame = CGRect(x: x, y: fromFrame.minY, width: width, height: fromFrame.height)
        activeLensView.layer.cornerRadius = fromFrame.height / 2
    }

    private func scrollLensIntoView(animated: Bool = false) {
        let visibleWidth = scrollView.bounds.width
        let contentWidth = scrollView.contentSize.width
        let insets = scrollView.adjustedContentInset
        let maxOffsetX = max(-insets.left, contentWidth - visibleWidth + insets.right)
        guard maxOffsetX > -insets.left else { return }

        let lens = activeLensView.frame
        let targetX = min(max(lens.midX - visibleWidth / 2, -insets.left), maxOffsetX)
        if abs(targetX - scrollView.contentOffset.x) > 0.5 {
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: animated)
        }
    }

    private static func lerpColor(from: UIColor, to: UIColor, fraction: CGFloat) -> UIColor {
        let t = min(max(fraction, 0), 1)
        var r1: CGFloat = 0
        var g1: CGFloat = 0
        var b1: CGFloat = 0
        var a1: CGFloat = 0
        var r2: CGFloat = 0
        var g2: CGFloat = 0
        var b2: CGFloat = 0
        var a2: CGFloat = 0
        from.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        to.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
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
