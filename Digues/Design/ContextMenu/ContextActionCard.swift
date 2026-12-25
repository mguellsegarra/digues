// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import UIKit

/// Structured item rendered inside `ContextActionCard`, mapped directly from `UIMenuElement`.
enum ContextCardItem {
    struct Action {
        let title: String
        let image: UIImage?
        let isDestructive: Bool
        let isSelected: Bool
        let isDisabled: Bool
        let handler: () -> Void
    }

    struct Submenu {
        let title: String
        let image: UIImage?
        let children: [ContextCardItem]
    }

    case action(Action)
    case submenu(Submenu)
    case separator

    @MainActor
    static func items(from menu: UIMenu) -> [ContextCardItem] {
        var result: [ContextCardItem] = []
        for element in menu.children {
            if let action = element as? UIAction {
                result.append(
                    .action(
                        Action(
                            title: action.title,
                            image: action.image,
                            isDestructive: action.attributes.contains(.destructive),
                            isSelected: action.state == .on,
                            isDisabled: action.attributes.contains(.disabled),
                            handler: { action.performWithSender(nil, target: nil) }
                        )))
            } else if let submenu = element as? UIMenu {
                if submenu.options.contains(.displayInline) {
                    if !result.isEmpty, case .separator = result.last {
                    } else if !result.isEmpty {
                        result.append(.separator)
                    }
                    result.append(contentsOf: items(from: submenu))
                    if !result.isEmpty, case .separator = result.last {
                    } else if !result.isEmpty {
                        result.append(.separator)
                    }
                } else {
                    result.append(
                        .submenu(
                            Submenu(
                                title: submenu.title,
                                image: submenu.image,
                                children: items(from: submenu)
                            )))
                }
            }
        }
        if case .separator = result.last { result.removeLast() }
        return result
    }
}

/// Liquid-glass action card (`cornerRadius = 30`) with exact Light/Dark row highlight, in-card submenu navigation,
/// and drag-scrubbing support.
final class ContextActionCard: UIView {
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var rootItems: [ContextCardItem] = []
    private var submenuStack: [[ContextCardItem]] = []
    private var actionButtons: [UIButton] = []
    private var rowHighlights: [ObjectIdentifier: UIView] = [:]
    private weak var hoveredButton: UIButton?

    var onAction: ((@escaping () -> Void) -> Void)?
    var onLayoutChange: (() -> Void)?

    static let width: CGFloat = 240
    static let cornerRadius: CGFloat = 30

    override init(frame: CGRect) {
        super.init(frame: frame)
        glass.cornerConfiguration = .corners(radius: .fixed(Self.cornerRadius))
        glass.contentView.layer.cornerRadius = Self.cornerRadius
        glass.contentView.layer.cornerCurve = .continuous
        glass.contentView.clipsToBounds = true
        addSubview(glass)

        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delaysContentTouches = false
        glass.contentView.addSubview(scrollView)

        stack.axis = .vertical
        scrollView.addSubview(stack)

        let scrub = UIPanGestureRecognizer(target: self, action: #selector(handleScrub(_:)))
        scrub.require(toFail: scrollView.panGestureRecognizer)
        addGestureRecognizer(scrub)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(with menu: UIMenu) {
        rootItems = ContextCardItem.items(from: menu)
        submenuStack = []
        rebuildRows(items: rootItems, showBack: false)
    }

    func preferredSize(maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        let cardWidth = min(Self.width, maxWidth)
        let measured =
            stack.systemLayoutSizeFitting(
                CGSize(width: cardWidth, height: 0),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height + 16
        return CGSize(width: cardWidth, height: min(measured, max(44, maxHeight)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        scrollView.frame = glass.bounds
        let contentHeight =
            stack.systemLayoutSizeFitting(
                CGSize(width: bounds.width, height: 0),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height + 16
        scrollView.isScrollEnabled = bounds.height < contentHeight
        scrollView.contentSize = CGSize(width: bounds.width, height: contentHeight)
        stack.frame = CGRect(x: 0, y: 8, width: bounds.width, height: max(0, contentHeight - 16))
    }

    private func rebuildRows(items: [ContextCardItem], showBack: Bool) {
        for subview in stack.arrangedSubviews {
            stack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }
        actionButtons.removeAll()
        rowHighlights.removeAll()
        hoveredButton = nil

        if showBack {
            let backButton = makeRow(
                title: String(localized: "Back"),
                image: UIImage(systemName: "chevron.left"),
                isDestructive: false,
                isSelected: false,
                isDisabled: false,
                hasChevron: false
            ) { [weak self] in
                self?.popSubmenu()
            }
            actionButtons.append(backButton)
            stack.addArrangedSubview(backButton)
            addSeparator()
        }

        for (index, item) in items.enumerated() {
            switch item {
            case .action(let action):
                let button = makeRow(
                    title: action.title,
                    image: action.image,
                    isDestructive: action.isDestructive,
                    isSelected: action.isSelected,
                    isDisabled: action.isDisabled,
                    hasChevron: false
                ) { [weak self] in
                    self?.onAction?(action.handler)
                }
                actionButtons.append(button)
                stack.addArrangedSubview(button)
            case .submenu(let submenu):
                let button = makeRow(
                    title: submenu.title,
                    image: submenu.image,
                    isDestructive: false,
                    isSelected: false,
                    isDisabled: submenu.children.isEmpty,
                    hasChevron: true
                ) { [weak self] in
                    self?.pushSubmenu(submenu.children)
                }
                actionButtons.append(button)
                stack.addArrangedSubview(button)
                if index + 1 < items.count {
                    if case .separator = items[index + 1] {} else { addSeparator() }
                }
            case .separator:
                addSeparator()
            }
        }
        setNeedsLayout()
    }

    private func pushSubmenu(_ children: [ContextCardItem]) {
        submenuStack.append(children)
        UIView.transition(with: glass.contentView, duration: 0.18, options: .transitionCrossDissolve) {
            self.rebuildRows(items: children, showBack: true)
            self.onLayoutChange?()
        }
    }

    private func popSubmenu() {
        _ = submenuStack.popLast()
        let items = submenuStack.last ?? rootItems
        UIView.transition(with: glass.contentView, duration: 0.18, options: .transitionCrossDissolve) {
            self.rebuildRows(items: items, showBack: !self.submenuStack.isEmpty)
            self.onLayoutChange?()
        }
    }

    private func addSeparator() {
        let container = UIView()
        container.isUserInteractionEnabled = false
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 13),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            line.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
        ])
        stack.addArrangedSubview(container)
    }

    private func makeRow(
        title: String,
        image: UIImage?,
        isDestructive: Bool,
        isSelected: Bool,
        isDisabled: Bool,
        hasChevron: Bool,
        handler: @escaping () -> Void
    ) -> UIButton {
        let button = UIButton(type: .system)
        button.isEnabled = !isDisabled
        button.alpha = isDisabled ? 0.45 : 1
        button.accessibilityLabel = title
        if isSelected { button.accessibilityTraits.insert(.selected) }

        let color: UIColor = isDestructive ? .systemRed : .label
        let label = UILabel()
        label.font = DiguesSystemFont.uiFont(size: 17)
        label.text = title
        label.textColor = color
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        label.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(label)

        let symbol = UIImageView(image: isSelected ? UIImage(systemName: "checkmark") : image)
        symbol.tintColor = color
        symbol.contentMode = .scaleAspectFit
        symbol.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(symbol)

        var constraints = [
            label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 54),
            label.trailingAnchor.constraint(lessThanOrEqualTo: button.trailingAnchor, constant: hasChevron ? -32 : -16),
            label.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            symbol.centerXAnchor.constraint(equalTo: button.leadingAnchor, constant: 32),
            symbol.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: 44),
        ]

        if hasChevron {
            let chevron = UIImageView(
                image: UIImage(
                    systemName: "chevron.right",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
            chevron.tintColor = .tertiaryLabel
            chevron.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(chevron)
            constraints.append(contentsOf: [
                chevron.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                chevron.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -16),
            ])
        }
        NSLayoutConstraint.activate(constraints)

        let highlight = UIView()
        highlight.backgroundColor = ContextBackdropView.rowHighlightColor
        highlight.layer.cornerRadius = 18
        highlight.layer.cornerCurve = .continuous
        highlight.alpha = 0
        highlight.isUserInteractionEnabled = false
        highlight.translatesAutoresizingMaskIntoConstraints = false
        button.insertSubview(highlight, at: 0)
        NSLayoutConstraint.activate([
            highlight.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 8),
            highlight.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -8),
            highlight.topAnchor.constraint(equalTo: button.topAnchor, constant: 2),
            highlight.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -2),
        ])
        rowHighlights[ObjectIdentifier(button)] = highlight

        button.addAction(
            UIAction { [weak highlight] _ in highlight?.alpha = 1 },
            for: [.touchDown, .touchDragEnter])
        button.addAction(
            UIAction { [weak highlight] _ in UIView.animate(withDuration: 0.3) { highlight?.alpha = 0 } },
            for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        button.addAction(UIAction { _ in handler() }, for: .touchUpInside)
        return button
    }

    @objc private func handleScrub(_ gesture: UIPanGestureRecognizer) {
        track(gesture.location(in: self), state: gesture.state)
    }

    func track(_ pointInCard: CGPoint, state: UIGestureRecognizer.State) {
        if state == .ended {
            let chosen = hoveredButton
            if let old = hoveredButton, let hl = rowHighlights[ObjectIdentifier(old)] {
                UIView.animate(withDuration: 0.2) { hl.alpha = 0 }
            }
            hoveredButton = nil
            chosen?.sendActions(for: .touchUpInside)
            return
        }
        if state == .cancelled || state == .failed {
            if let old = hoveredButton, let hl = rowHighlights[ObjectIdentifier(old)] {
                UIView.animate(withDuration: 0.2) { hl.alpha = 0 }
            }
            hoveredButton = nil
            return
        }

        let hitButton: UIButton? =
            bounds.contains(pointInCard)
            ? actionButtons.first { button in
                guard button.isEnabled else { return false }
                let local = button.convert(pointInCard, from: self)
                return button.bounds.contains(local)
            } : nil

        if hitButton !== hoveredButton {
            if let old = hoveredButton, let hl = rowHighlights[ObjectIdentifier(old)] {
                UIView.animate(withDuration: 0.2) { hl.alpha = 0 }
            }
            if let next = hitButton, let hl = rowHighlights[ObjectIdentifier(next)] {
                hl.alpha = 1
                DiguesHaptics.tap()
            }
            hoveredButton = hitButton
        }
    }
}
