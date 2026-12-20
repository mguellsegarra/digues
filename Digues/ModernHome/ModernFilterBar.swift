import UIKit

/// Horizontal pill strip for Modern Home filters (`All` and custom chat folders) with unread counts,
/// optional long-press context menus, and a 120fps sliding active capsule driven by `ChatFolderPagerState.onProgress`.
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
    /// When true, `setProgress` drives the sliding lens at 120fps instead of snapping on `update`.
    var tracksPagerProgress = false
    var style: ModernLayout.FolderBarStyle = .pills {
        didSet {
            guard style != oldValue else { return }
            applyTheme()
        }
    }

    private let scrollView = UIScrollView()
    private let contentContainer = UIView()
    private let capsuleBackdrop = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let stackView = UIStackView()
    private let activeLensView = UIView()

    private var pills: [Pill] = []
    private var selectedId = ""
    private var orderedButtons: [UIButton] = []
    private var inactiveBackings: [UIView] = []
    private var progress: CGFloat = 0

    private var effectiveStyle: ModernLayout.FolderBarStyle {
        style == .capsule && pills.count <= 4 ? .capsule : .pills
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        capsuleBackdrop.layer.cornerRadius = 19
        capsuleBackdrop.clipsToBounds = true
        capsuleBackdrop.isUserInteractionEnabled = false
        capsuleBackdrop.isHidden = true

        activeLensView.layer.cornerRadius = 17
        activeLensView.clipsToBounds = true
        activeLensView.isUserInteractionEnabled = false

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8

        addSubview(scrollView)
        scrollView.addSubview(contentContainer)
        contentContainer.addSubview(capsuleBackdrop)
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

            stackView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in
            self.applyTheme()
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

            for pill in pills {
                let backing = UIView()
                backing.layer.cornerRadius = 17
                backing.clipsToBounds = true
                backing.isUserInteractionEnabled = false
                contentContainer.insertSubview(backing, belowSubview: activeLensView)
                inactiveBackings.append(backing)

                var config = UIButton.Configuration.plain()
                config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
                let button = UIButton(configuration: config)
                button.heightAnchor.constraint(equalToConstant: 34).isActive = true
                button.addAction(
                    UIAction { [weak self] _ in
                        self?.onSelect?(pill.id)
                    }, for: .touchUpInside)
                if pill.hasMenu {
                    button.addInteraction(UIContextMenuInteraction(delegate: ContextMenuBridge(pillId: pill.id, bar: self)))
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
            if !tracksPagerProgress, selectionChanged, let index = pills.firstIndex(where: { $0.id == selectedId }) {
                progress = CGFloat(index)
            }
            applyProgressAppearance(scrollIntoView: false)
            setNeedsLayout()
        }
    }

    /// Drives the sliding active capsule continuously at 120fps during interactive pager swipes and spring settles.
    func setProgress(_ newProgress: CGFloat, isInteractive: Bool) {
        guard !orderedButtons.isEmpty else { return }
        let clamped = min(max(newProgress, 0), CGFloat(orderedButtons.count - 1))
        progress = clamped
        applyProgressAppearance(scrollIntoView: true, animated: !isInteractive && false)
    }

    /// Reapplies palette colors, font family, and capsule/pills styling immediately on theme or layout change.
    func applyTheme() {
        applyProgressAppearance(scrollIntoView: false)
        setNeedsLayout()
    }

    private func applyProgressAppearance(scrollIntoView: Bool, animated: Bool = false) {
        let isCapsule = effectiveStyle == .capsule
        let bordered = ModernPalette.isMonospacedBordered
        let hairline = ModernPalette.hairline.resolvedColor(with: traitCollection).cgColor

        stackView.spacing = isCapsule ? 2 : 8
        capsuleBackdrop.isHidden = !isCapsule || orderedButtons.isEmpty
        if isCapsule {
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = ModernPalette.glassTint
            capsuleBackdrop.effect = effect
            capsuleBackdrop.layer.borderWidth = bordered ? 1 : 0.5
            capsuleBackdrop.layer.borderColor = hairline
        }

        activeLensView.backgroundColor = ModernPalette.pillActiveBackground
        activeLensView.layer.cornerRadius = isCapsule ? 16 : 17
        let inactiveColor = ModernPalette.pillInactiveBackground
        for backing in inactiveBackings {
            backing.isHidden = isCapsule
            backing.backgroundColor = inactiveColor
            backing.layer.borderWidth = bordered ? 1 : 0
            backing.layer.borderColor = bordered ? hairline : nil
        }

        let inactiveText = ModernPalette.pillInactiveText.resolvedColor(with: traitCollection)
        let activeText = ModernPalette.pillActiveText.resolvedColor(with: traitCollection)

        for (index, pill) in pills.enumerated() where index < orderedButtons.count {
            let button = orderedButtons[index]
            let weightFactor = max(0, 1 - abs(progress - CGFloat(index)))
            let color = Self.lerpColor(from: inactiveText, to: activeText, fraction: weightFactor)
            let font = ModernFont.font(
                size: 13.5, weight: weightFactor > 0.5 ? .semibold : .medium, traits: traitCollection)
            let label = pill.unreadCount > 0 ? "\(pill.title)  \(pill.unreadCount)" : pill.title
            var config = button.configuration ?? UIButton.Configuration.plain()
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
        }

        layoutBackingsAndLens()
        if scrollIntoView {
            scrollLensIntoView(animated: animated)
        }
    }

    private func layoutBackingsAndLens() {
        guard !orderedButtons.isEmpty else {
            activeLensView.isHidden = true
            capsuleBackdrop.isHidden = true
            return
        }
        contentContainer.layoutIfNeeded()
        let isCapsule = effectiveStyle == .capsule
        if isCapsule, let first = orderedButtons.first, let last = orderedButtons.last, first.frame.width > 0 {
            let minX = first.frame.minX - 3
            let maxX = last.frame.maxX + 3
            let height = first.frame.height + 4
            let y = first.frame.midY - height / 2
            capsuleBackdrop.isHidden = false
            capsuleBackdrop.frame = CGRect(x: minX, y: y, width: maxX - minX, height: height)
            capsuleBackdrop.layer.cornerRadius = height / 2
        } else {
            capsuleBackdrop.isHidden = true
        }
        for (index, button) in orderedButtons.enumerated() where index < inactiveBackings.count {
            inactiveBackings[index].frame = button.frame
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
        let insetY: CGFloat = isCapsule ? 1 : 0
        activeLensView.isHidden = false
        activeLensView.frame = CGRect(
            x: x, y: fromFrame.minY + insetY, width: width, height: fromFrame.height - insetY * 2)
    }

    private func scrollLensIntoView(animated: Bool) {
        let visibleWidth = scrollView.bounds.width
        let contentWidth = scrollView.contentSize.width
        let insets = scrollView.adjustedContentInset
        let maxOffsetX = max(-insets.left, contentWidth - visibleWidth + insets.right)
        guard maxOffsetX > -insets.left else { return }

        let lens = activeLensView.frame
        let padding: CGFloat = 24
        var targetX = scrollView.contentOffset.x
        let visibleMinX = targetX + insets.left
        let visibleMaxX = targetX + visibleWidth - insets.right
        if lens.minX - padding < visibleMinX {
            targetX = lens.minX - padding - insets.left
        } else if lens.maxX + padding > visibleMaxX {
            targetX = lens.maxX + padding - visibleWidth + insets.right
        }
        targetX = min(max(targetX, -insets.left), maxOffsetX)
        if abs(targetX - scrollView.contentOffset.x) > 0.5 {
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: animated)
        }
    }

    private static func lerpColor(from: UIColor, to: UIColor, fraction: CGFloat) -> UIColor {
        let t = min(max(fraction, 0), 1)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        from.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        to.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
    }

    private final class ContextMenuBridge: NSObject, UIContextMenuInteractionDelegate {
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
