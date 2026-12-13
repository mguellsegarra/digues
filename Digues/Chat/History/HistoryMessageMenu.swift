// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import Chatmail
import SwiftUI
import UIKit

final class HistoryMessageMenu: UIViewController {
    private let message: ChatMessage
    private lazy var reactions = MessageMenuReactions(owned: message.reactions?.reactions.filter(\.isFromSelf).map(\.emoji) ?? [])
    private let actions: ChatActions
    private let imageView: UIImageView
    private let originalFrame: () -> CGRect
    private let setExtracted: (Bool) -> Void
    private let backdrop = ContextBackdropView()
    private let strip = UIVisualEffectView(effect: UIGlassEffect())
    private let card = UIVisualEffectView(effect: UIGlassEffect())
    private let stripContainer: UIVisualEffectView = {
        let effect = UIGlassContainerEffect()
        effect.spacing = 7
        return UIVisualEffectView(effect: effect)
    }()
    private let largeDrop = UIVisualEffectView(effect: UIGlassEffect())
    private let smallDropContainer = UIVisualEffectView(effect: UIGlassContainerEffect())
    private let smallDrop = UIVisualEffectView(effect: UIGlassEffect())
    private let emojiStack = UIStackView()
    private let rows = UIStackView()
    private let actionScroll = UIScrollView()
    private let viewport = UILayoutGuide()
    /// The app window's safe area while the menu sits in the keyboard's window, whose own insets don't match.
    private var keyboardHostInsets: UIEdgeInsets?
    /// The conversation's top controller while the menu is open. Not always `parent`: UIKit throws when a child's view
    /// goes into another window, so in the keyboard's window the menu stands alone.
    private(set) weak var host: UIViewController?
    private weak var forwarder: TouchForwarder?
    var isShown: Bool { host != nil }
    private var buttons: [UIButton] = []
    private var actionRows: [UIButton] = []
    private var rowHighlights: [ObjectIdentifier: UIView] = [:]
    private let receipts: [MessageReadReceipt]
    private let readCount: Int?
    private var hovered: UIButton?
    private var closing = false
    /// The bar opened in place into the full reaction panel; the actions step aside.
    private var expanded = false
    private var panel: UIHostingController<ReactionPanel>?
    private static let expandedHeight: CGFloat = 360

    init(
        message: ChatMessage, actions: ChatActions, receipts: [MessageReadReceipt] = [], readCount: Int? = nil,
        snapshot: UIImage, originalFrame: @escaping () -> CGRect, setExtracted: @escaping (Bool) -> Void
    ) {
        self.message = message
        self.actions = actions
        self.receipts = receipts
        self.readCount = readCount
        self.originalFrame = originalFrame
        self.setExtracted = setExtracted
        imageView = UIImageView(image: snapshot)
        imageView.contentMode = .scaleAspectFit
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The live conversation stays visible until its snapshot is in position.
        view.backgroundColor = .clear
        for panel in [card, stripContainer, smallDropContainer] { panel.alpha = 0 }
        imageView.isHidden = true
        backdrop.onTap = { [weak self] in self?.close() }
        view.addSubview(backdrop)
        view.addSubview(stripContainer)
        largeDrop.cornerConfiguration = .capsule()
        stripContainer.contentView.addSubview(largeDrop)
        strip.cornerConfiguration = .capsule()
        stripContainer.contentView.addSubview(strip)
        view.addSubview(smallDropContainer)
        smallDrop.cornerConfiguration = .capsule()
        smallDropContainer.contentView.addSubview(smallDrop)
        smallDropContainer.isUserInteractionEnabled = false
        strip.contentView.addSubview(emojiStack)
        emojiStack.distribution = .fillEqually
        for emoji in reactions.quick {
            let button = UIButton(type: .system)
            Self.takesTouches(button)
            button.setTitle(emoji, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 30)
            button.accessibilityLabel = emoji
            button.accessibilityIdentifier = "reaction-" + emoji
            if reactions.isOwn(emoji) {
                button.backgroundColor = .tintColor.withAlphaComponent(0.22)
                button.layer.cornerRadius = 19
                button.accessibilityTraits.insert(.selected)
            }
            button.addAction(UIAction { [weak self] _ in self?.choose(emoji) }, for: .touchUpInside)
            buttons.append(button)
            emojiStack.addArrangedSubview(button)
        }
        let more = UIButton(type: .system)
        Self.takesTouches(more)
        more.setImage(
            UIImage(systemName: "chevron.down.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 25)),
            for: .normal)
        more.tintColor = .secondaryLabel
        more.accessibilityLabel = String(localized: "More reactions")
        more.addAction(UIAction { [weak self] _ in self?.expand() }, for: .touchUpInside)
        emojiStack.addArrangedSubview(more)
        strip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(scrub(_:))))

        view.addSubview(card)
        card.cornerConfiguration = .corners(radius: .fixed(30))
        // The glass shape doesn't clip its content, so the row highlight would show square corners.
        card.contentView.layer.cornerRadius = 30
        card.contentView.layer.cornerCurve = .continuous
        card.contentView.clipsToBounds = true
        rows.axis = .vertical
        actionScroll.contentInsetAdjustmentBehavior = .never
        actionScroll.delaysContentTouches = false
        Self.takesTouches(actionScroll)
        card.contentView.addSubview(actionScroll)
        actionScroll.addSubview(rows)
        // Sliding across the rows after the finger was lifted; a scrollable card keeps scrolling instead.
        let cardScrub = UIPanGestureRecognizer(target: self, action: #selector(scrub(_:)))
        cardScrub.require(toFail: actionScroll.panGestureRecognizer)
        card.addGestureRecognizer(cardScrub)
        if let status = MessageStatusLine.make(
            message, isGroup: actions.isMultiUser(), receipts: receipts, readCount: readCount)
        {
            addStatusRow(status)
        }
        if message.isFailed {
            addRow(String(localized: "Resend"), icon: "arrow.clockwise") { [actions, message] in actions.resend(message) }
        }
        addRow(String(localized: "Reply"), icon: "arrowshape.turn.up.left") { [actions, message] in actions.reply(message) }
        if actions.canReplyPrivately(message) {
            addRow(
                String(
                    localized: "Reply Privately",
                    comment: "Message menu action in a group or channel: reply to the sender in a one-to-one chat"),
                icon: "person"
            ) { [actions, message] in
                actions.replyPrivately(message)
            }
        }
        if actions.isSelfTalk(), actions.saveLink(message)?.originalMsgId != nil {
            addRow(String(localized: "Show in Chat"), icon: "arrow.uturn.left") { [actions, message] in
                actions.openOriginal(message)
            }
        }
        if !message.text.isEmpty {
            addRow(String(localized: "Copy"), icon: "doc.on.doc") { [actions, message] in actions.copy(message) }
        }
        if PastedLinkCleaner.cleanedReceived(message, enabled: UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey))
            != nil
        {
            addRow(String(localized: "Show Original"), icon: "shield.lefthalf.filled") { [actions, message] in
                actions.showOriginal(message)
            }
        }
        if MessageSpeech.shared.isReading(message, accountId: actions.accountId) {
            addRow(String(localized: "Stop Speaking"), icon: "speaker.slash") { MessageSpeech.shared.stop() }
        } else if !MessageSpeech.spokenText(message.text).isEmpty {
            addRow(String(localized: "Speak"), icon: "speaker.wave.2") { [actions, message] in
                MessageSpeech.shared.speak(message, accountId: actions.accountId)
            }
        }
        if message.isOutgoing, message.viewType == "Text" {
            addRow(String(localized: "Edit"), icon: "square.and.pencil") { [actions, message] in actions.edit(message) }
        }
        let pinned = actions.isPinned(message)
        addRow(pinned ? String(localized: "Unpin") : String(localized: "Pin"), icon: pinned ? "pin.slash" : "pin") {
            [actions, message] in actions.pin(message, !pinned)
        }
        if !actions.isSelfTalk(), !message.isInfo, message.id > 0 {
            let saved = actions.saveLink(message)?.savedMessageId != nil
            addRow(
                saved
                    ? String(localized: "Unsave", comment: "Message context menu: remove a message from Saved Messages")
                    : String(
                        localized: "message.save", defaultValue: "Save",
                        comment: "Message context menu: save a message to Saved Messages"),
                icon: saved ? "bookmark.slash" : "bookmark"
            ) { [actions, message] in actions.toggleSave(message) }
        }
        if message.viewType == "Webxdc",
            let info = WebxdcStore.shared.info(accountId: actions.accountId, messageId: message.id),
            PollSchema.isDiguesPoll(info),
            let pollState = PollStore.shared.state(accountId: actions.accountId, messageId: message.id)
        {
            let voterId = PollStore.shared.voterId(
                for: pollState, accountId: actions.accountId, messageId: message.id, selfAddr: info.selfAddr)
            if pollState.canRetract(voterId: voterId) {
                addRow(String(localized: "Retract Vote"), icon: "arrow.uturn.backward") { [actions, message, info] in
                    Task {
                        await PollStore.shared.retract(
                            accountId: actions.accountId, messageId: message.id, selfAddr: info.selfAddr)
                    }
                }
            }
            if pollState.canClose(selfAddr: info.selfAddr, isAppSender: info.isAppSender) {
                addRow(String(localized: "Stop Poll"), icon: "checkmark.square") { [actions, message, info] in
                    Task {
                        await PollStore.shared.close(
                            accountId: actions.accountId, messageId: message.id, selfAddr: info.selfAddr,
                            isAppSender: info.isAppSender)
                    }
                }
            }
            addRow(String(localized: "Open as App"), icon: "app") { [actions, message] in actions.openWebxdc(message) }
        }
        // A pack's bubble adds and previews; its own gallery app stays reachable here.
        if message.viewType == "Webxdc", StickerPackInstall.isPack(message.fileName), (message.downloadState ?? "Done") == "Done"
        {
            addRow(String(localized: "Open as App"), icon: "app") { [actions, message] in actions.openWebxdc(message) }
        }
        addRow(String(localized: "Forward"), icon: "arrowshape.turn.up.right") { [actions, message] in actions.forward(message) }
        if BubbleContentKind(message) == .sticker {
            addRow(String(localized: "Add to Stickers"), icon: "face.smiling") { [actions, message] in actions.addSticker(message)
            }
        }
        addRow(String(localized: "Delete"), icon: "trash", destructive: true) { [weak self] in self?.confirmDelete() }
        addSectionSeparator()
        addRow(String(localized: "Select"), icon: "checkmark.circle", immediate: true) {
            [actions, message] in actions.select(message)
        }
        view.addSubview(imageView)
        view.accessibilityViewIsModal = true
        view.addLayoutGuide(viewport)
        NSLayoutConstraint.activate([
            viewport.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            viewport.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            viewport.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            viewport.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        // A view pinned to the viewport makes keyboard moves lay the menu out again, inside the keyboard's animation.
        let keyboardTracker = UIView()
        keyboardTracker.isHidden = true
        keyboardTracker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardTracker)
        NSLayoutConstraint.activate([
            keyboardTracker.topAnchor.constraint(equalTo: viewport.topAnchor),
            keyboardTracker.bottomAnchor.constraint(equalTo: viewport.bottomAnchor),
            keyboardTracker.leadingAnchor.constraint(equalTo: viewport.leadingAnchor),
            keyboardTracker.widthAnchor.constraint(equalToConstant: 0),
        ])
    }

    /// When the message was read, sent or received, at the top of the card; it opens Message Info.
    private func addStatusRow(_ status: (kind: MessageStatusLine.Kind, text: String)) {
        let icon =
            switch status.kind {
            case .sending: "clock"
            case .sent: "checkmark"
            case .read: "checkmark.message"
            case .received: "arrow.down.message"
            case .failed: "exclamationmark.circle"
            }
        let button = addRow(status.text, icon: icon, secondary: true, red: status.kind == .failed) {
            [actions, message] in actions.info(message)
        }
        button.accessibilityHint = String(localized: "Shows message info.")
        let chevron = UIImageView(
            image: UIImage(
                systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
        chevron.tintColor = .tertiaryLabel
        let separator = UIView()
        separator.backgroundColor = .separator
        for child in [chevron, separator] {
            button.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            chevron.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            chevron.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -16),
            separator.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / max(view.traitCollection.displayScale, 1)),
        ])
    }

    private func addSectionSeparator() {
        let container = UIView()
        container.isUserInteractionEnabled = false
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 17),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            line.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
        ])
        rows.addArrangedSubview(container)
    }

    @discardableResult
    private func addRow(
        _ title: String, icon: String, secondary: Bool = false, red: Bool = false, destructive: Bool = false,
        immediate: Bool = false, action: @escaping () -> Void
    ) -> UIButton {
        let button = UIButton(type: .system)
        Self.takesTouches(button)
        button.accessibilityLabel = title
        let color: UIColor = destructive || red ? .systemRed : secondary ? .secondaryLabel : .label
        let label = UILabel()
        label.font = .systemFont(ofSize: secondary ? 14 : 17)
        label.text = title
        label.textColor = color
        if secondary {
            // A status with a date wraps instead of shrinking or cutting the time off.
            label.numberOfLines = 0
        } else {
            // Long translations shrink a little instead of running past the card.
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
        }
        let symbol = UIImageView(image: UIImage(systemName: icon))
        symbol.tintColor = color
        symbol.contentMode = .scaleAspectFit
        for child in [label, symbol] {
            button.addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            child.centerYAnchor.constraint(equalTo: button.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 60),
            label.trailingAnchor.constraint(lessThanOrEqualTo: button.trailingAnchor, constant: secondary ? -32 : -16),
            symbol.centerXAnchor.constraint(equalTo: button.leadingAnchor, constant: 36),
            secondary
                ? button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
                : button.heightAnchor.constraint(equalToConstant: 44),
        ])
        if secondary {
            label.topAnchor.constraint(greaterThanOrEqualTo: button.topAnchor, constant: 8).isActive = true
        }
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
        // Menu action: capsule highlight while touched, fading out over 0.3 s.
        button.addAction(
            UIAction { [weak highlight] _ in
                highlight?.alpha = 1
            }, for: [.touchDown, .touchDragEnter])
        button.addAction(
            UIAction { [weak highlight] _ in
                UIView.animate(withDuration: 0.3) { highlight?.alpha = 0 }
            }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        button.addAction(
            UIAction { [weak self] _ in
                if destructive {
                    action()
                } else if immediate {
                    // Enter selection while the menu fades out so the normal bars never flash back in between.
                    action()
                    self?.close()
                } else {
                    self?.close(then: action)
                }
            }, for: .touchUpInside)
        actionRows.append(button)
        rows.addArrangedSubview(button)
        return button
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
        // Panels animate by transform, so they are placed by bounds and center, never by frame.
        guard !closing else { return }
        let area = keyboardHostInsets.map { view.bounds.inset(by: $0) } ?? viewport.layoutFrame
        let safe = area.insetBy(dx: 12, dy: 8)
        guard safe.width > 0, safe.height > 0 else { return }
        let source = view.convert(originalFrame(), from: view.window)
        let cardWidth = min(220, safe.width)
        // Menu container: 8pt above the first and below the last row; measured at the card width so the status wraps.
        let fullCardHeight =
            rows.systemLayoutSizeFitting(
                CGSize(width: cardWidth, height: 0), withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height + 16
        let stripHeight: CGFloat = 46
        let minimumPreview = min(source.height, 44, safe.height / 3)
        let cardHeight = min(fullCardHeight, max(1, safe.height - stripHeight - 18 - 8 - minimumPreview))
        let room = max(1, safe.height - cardHeight - stripHeight - 18 - 8)
        let scale = min(1, room / max(source.height, 1), safe.width / max(source.width, 1))
        let size = CGSize(width: source.width * scale, height: source.height * scale)
        func alignedX(_ width: CGFloat) -> CGFloat {
            let target = message.isOutgoing ? source.maxX - width : source.minX
            return min(max(safe.minX, target), safe.maxX - width)
        }
        let y = min(max(safe.minY + stripHeight + 18, source.minY), safe.maxY - cardHeight - 8 - size.height)
        let bubble = CGRect(origin: CGPoint(x: alignedX(size.width), y: y), size: size)
        place(imageView, bubble)
        let screen = view.bounds.inset(by: keyboardHostInsets ?? view.safeAreaInsets)
        let sideInset: CGFloat = 17
        let stripWidth = min(356, screen.width - 2 * sideInset)
        let incoming = bubble.minX - screen.minX < screen.maxX - bubble.maxX
        let preferredX = incoming ? bubble.maxX - stripWidth + 22 : bubble.minX - 26
        let stripX = min(max(preferredX, screen.minX + sideInset), screen.maxX - sideInset - stripWidth)
        // The layout reserves 18pt above the bubble, but the bar ends 7pt above its anchor.
        let stripFrame = CGRect(x: stripX, y: y - 7 - stripHeight, width: stripWidth, height: stripHeight + 8)
        place(stripContainer, stripFrame)
        strip.frame = CGRect(x: 0, y: 0, width: stripWidth, height: stripHeight)
        emojiStack.frame = CGRect(x: 0, y: 0, width: stripWidth, height: stripHeight).insetBy(dx: 5, dy: 4)
        let anchor = incoming ? min(stripWidth - 23, bubble.maxX - 4 - stripX) : max(23, bubble.minX - stripX)
        largeDrop.frame = CGRect(x: anchor - 8, y: stripHeight - 8, width: 16, height: 16)
        let dropX = incoming ? largeDrop.frame.maxX - 3 : largeDrop.frame.minX + 3 - 8
        place(smallDropContainer, CGRect(x: stripX + dropX, y: stripFrame.maxY + 2, width: 8, height: 8))
        smallDrop.frame = smallDropContainer.bounds
        if expanded {
            // The panel keeps the bar's top edge and grows down over the message, moving up only when out of room.
            let height = min(Self.expandedHeight, safe.height)
            let top = max(safe.minY, min(stripFrame.minY, safe.maxY - height))
            place(stripContainer, CGRect(x: stripX, y: top, width: stripWidth, height: height))
            strip.frame = stripContainer.bounds
            panel?.view.frame = strip.bounds
        }

        place(card, CGRect(x: alignedX(cardWidth), y: bubble.maxY + 8, width: cardWidth, height: cardHeight))
        actionScroll.frame = card.bounds
        actionScroll.isScrollEnabled = cardHeight < fullCardHeight
        actionScroll.contentSize = CGSize(width: cardWidth, height: fullCardHeight)
        rows.frame = CGRect(x: 0, y: 8, width: cardWidth, height: fullCardHeight - 16)
        stripGrowsFromLeading = !incoming
    }

    /// Which end of the strip sits over the bubble; the strip unfolds from there.
    private var stripGrowsFromLeading = false

    private func place(_ view: UIView, _ rect: CGRect) {
        view.bounds = CGRect(origin: .zero, size: rect.size)
        view.center = CGPoint(x: rect.midX, y: rect.midY)
    }

    private static var reducesMotion: Bool {
        UIAccessibility.isReduceMotionEnabled || !PowerSaving.shared.allows(.interfaceEffects)
    }

    /// Containment keeps the composer's first responder and keyboard in place while the menu is open. With the keyboard
    /// on screen the view goes into the keyboard's own window (`visibleKeyboardWindow`), the only one drawn above it.
    func show(over conversation: UIViewController, keyboardWindow: UIWindow? = nil) {
        var host = conversation
        while let parent = host.parent { host = parent }
        self.host = host
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Both windows fill the screen, so app window coordinates hold in the keyboard's; converting between the two
        // fails on iOS 27 (they sit on different UIScreen objects).
        if let keyboardWindow {
            keyboardHostInsets = host.view.window?.safeAreaInsets
            view.frame = keyboardWindow.bounds
            view.layer.zPosition = 1000
            keyboardWindow.addSubview(view)
            let forwarderParent: UIView = host.view.window ?? host.view
            let forwarder = TouchForwarder(frame: forwarderParent.bounds)
            forwarder.menu = self
            forwarder.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            forwarderParent.addSubview(forwarder)
            self.forwarder = forwarder
        } else {
            contain(in: host)
        }
        view.layoutIfNeeded()
        let reduceMotion = Self.reducesMotion
        UIView.performWithoutAnimation {
            if reduceMotion {
                imageView.alpha = 0
            } else {
                positionAtSource()
                setExtracted(true)
            }
            imageView.isHidden = false
        }
        if !reduceMotion {
            UIView.animate(
                springDuration: 0.42, bounce: 0.12, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]
            ) {
                for movingView in [self.imageView, self.card, self.stripContainer, self.smallDropContainer] {
                    movingView.transform = .identity
                }
            }
            let anchorX = stripGrowsFromLeading ? 0 : strip.bounds.width
            let stripWidth = max(strip.bounds.width, 1)
            for subview in emojiStack.arrangedSubviews {
                let distance = abs(subview.center.x - anchorX)
                let delay = 0.01 + Double(distance / stripWidth) * 0.3
                subview.layer.animateContextSpring(
                    from: 0.01 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.4, delay: delay,
                    damping: 104)
            }
        }
        backdrop.setVisible(true, animated: true, duration: 0.2)
        UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction]) {
            for panel in [self.card, self.stripContainer, self.smallDropContainer] { panel.alpha = 1 }
            self.imageView.alpha = 1
        }
        UIAccessibility.post(notification: .screenChanged, argument: buttons.first)
    }

    /// The keyboard's window while a keyboard shows; nil without one or when the keyboard runs out of process.
    /// shortcut: private UIKit keys (keyboardSceneDelegate, keyboardWindow); app windows are capped below the keyboard's
    /// level on iOS 26+, so this is the only way over it. Revisit if a public API appears.
    static func visibleKeyboardWindow(in scene: UIWindowScene) -> UIWindow? {
        let delegateKey = NSSelectorFromString("keyboardSceneDelegate")
        let windowKey = NSSelectorFromString("keyboardWindow")
        guard scene.responds(to: delegateKey), let delegate = scene.perform(delegateKey)?.takeUnretainedValue() as? NSObject,
            delegate.responds(to: windowKey), let window = delegate.perform(windowKey)?.takeUnretainedValue() as? UIWindow,
            !window.isHidden
        else { return nil }
        func named(_ view: UIView, _ suffix: String) -> Bool {
            let name = NSStringFromClass(type(of: view))
            return name.hasPrefix("UI") && name.hasSuffix(suffix)
        }
        let keyboard = window.subviews.filter { named($0, "InputSetContainerView") }.flatMap(\.subviews)
            .first { named($0, "InputSetHostView") }
        guard let keyboard, !keyboard.isHidden, keyboard.alpha > 0, keyboard.frame.height > 0,
            window.bounds.intersects(keyboard.convert(keyboard.bounds, to: window))
        else { return nil }
        return window
    }

    /// The keyboard's window only takes touches on the keys; a layer that draws nothing gets no real touches over there
    /// either, so transparent controls get empty contents.
    private static func takesTouches(_ view: UIView) {
        view.layer.contents = clearPixel
    }

    private static let clearPixel = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }.cgImage

    /// Back into the app's window and the keyboard down, so an alert presented from the conversation shows.
    private func leaveKeyboardWindow() {
        guard keyboardHostInsets != nil, let host else { return }
        keyboardHostInsets = nil
        let oldForwarder = forwarder
        forwarder = nil
        UIView.performWithoutAnimation {
            view.layer.zPosition = 0
            view.removeFromSuperview()
            contain(in: host)
            view.layoutIfNeeded()
        }
        oldForwarder?.menu = nil
        oldForwarder?.removeFromSuperview()
        UIApplication.shared.dismissKeyboard()
    }

    private func contain(in host: UIViewController) {
        host.addChild(self)
        view.frame = host.view.bounds
        host.view.addSubview(view)
        didMove(toParent: host)
    }

    /// Keep the panels attached to the message throughout both the lift and its return.
    private func positionAtSource() {
        let source = view.convert(originalFrame(), from: view.window)
        let shift = CGAffineTransform(translationX: source.midX - imageView.center.x, y: source.midY - imageView.center.y)
        imageView.transform = shift.scaledBy(
            x: source.width / max(1, imageView.bounds.width),
            y: source.height / max(1, imageView.bounds.height))
        card.transform = Self.grow(card.bounds.size, scale: 0.5, anchorX: message.isOutgoing ? 1 : 0, anchorY: 0)
            .concatenating(shift)
        stripContainer.transform = Self.grow(
            stripContainer.bounds.size, scale: 0.3,
            anchorX: stripGrowsFromLeading ? 0 : 1, anchorY: 1
        ).concatenating(shift)
        smallDropContainer.transform = CGAffineTransform(scaleX: 0.01, y: 0.01).concatenating(shift)
    }

    /// A scale about a point given in unit coordinates of the view (0,0 top-left).
    private static func grow(_ size: CGSize, scale: CGFloat, anchorX: CGFloat, anchorY: CGFloat) -> CGAffineTransform {
        let dx = (anchorX - 0.5) * size.width * (1 - scale)
        let dy = (anchorY - 0.5) * size.height * (1 - scale)
        return CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
    }

    override func accessibilityPerformEscape() -> Bool { close(); return true }

    func close(reaction: Bool = false, then action: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        for control in [card, stripContainer, backdrop] { control.isUserInteractionEnabled = false }
        let duration: TimeInterval = reaction ? 0.25 : 0.2
        backdrop.setVisible(false, animated: true, duration: duration)
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            if Self.reducesMotion { self.imageView.alpha = 0 } else { self.positionAtSource() }
            for panel in [self.card, self.stripContainer, self.smallDropContainer] { panel.alpha = 0 }
        } completion: { _ in
            guard self.isShown else { return }
            self.removeFromConversation()
            action?()
        }
    }

    func removeFromConversation() {
        guard isShown else { return }
        closing = true
        host = nil
        let oldForwarder = forwarder
        forwarder = nil
        oldForwarder?.menu = nil
        oldForwarder?.removeFromSuperview()
        let contained = parent != nil
        if contained { willMove(toParent: nil) }
        UIView.performWithoutAnimation {
            view.layer.zPosition = 0
            setExtracted(false)
            view.removeFromSuperview()
        }
        if contained { removeFromParent() }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func choose(_ emoji: String) {
        let reaction = reactions.isOwn(emoji) ? nil : emoji
        close(reaction: true) { [actions, message] in actions.react(message, reaction) }
    }

    private func expand() {
        guard !expanded, !closing else { return }
        expanded = true
        let panel = UIHostingController(
            rootView: ReactionPanel(
                top: ReactionUsage.top(), isOwn: reactions.isOwn,
                onSelect: { [weak self] in self?.choose($0) }))
        panel.safeAreaRegions = []
        panel.view.backgroundColor = .clear
        Self.takesTouches(panel.view)
        panel.view.alpha = 0
        addChild(panel)
        panel.view.frame = strip.bounds
        strip.contentView.addSubview(panel.view)
        panel.didMove(toParent: self)
        self.panel = panel
        for gesture in strip.gestureRecognizers ?? [] { gesture.isEnabled = false }
        card.isUserInteractionEnabled = false
        // Same shape as the capsule at the bar's height, so the corners hold while it grows.
        strip.cornerConfiguration = .corners(radius: .fixed(strip.bounds.height / 2))
        view.bringSubviewToFront(stripContainer)
        view.setNeedsLayout()
        let changes = {
            self.view.layoutIfNeeded()
            self.emojiStack.alpha = 0
            panel.view.alpha = 1
            for part in [self.card, self.largeDrop, self.smallDropContainer] { part.alpha = 0 }
        }
        if Self.reducesMotion {
            UIView.animate(withDuration: 0.2, animations: changes)
        } else {
            UIView.animate(springDuration: 0.4, bounce: 0.1, initialSpringVelocity: 0, delay: 0, options: [], animations: changes)
        }
        UIAccessibility.post(notification: .screenChanged, argument: panel.view)
    }

    private func confirmDelete() {
        let alert = UIAlertController(title: String(localized: "Delete message?"), message: nil, preferredStyle: .actionSheet)
        alert.addAction(
            UIAlertAction(title: String(localized: "Delete for me"), style: .destructive) { [weak self] _ in
                guard let self else { return }
                close { [actions, message] in actions.deleteForMe(message) }
            })
        if message.isOutgoing {
            alert.addAction(
                UIAlertAction(title: String(localized: "Delete for everyone"), style: .destructive) { [weak self] _ in
                    guard let self else { return }
                    close { [actions, message] in actions.deleteForAll(message) }
                })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = rows.arrangedSubviews.last
        leaveKeyboardWindow()
        host?.present(alert, animated: true)
    }

    @objc private func scrub(_ gesture: UIPanGestureRecognizer) {
        track(gesture.location(in: view), state: gesture.state)
    }

    func track(_ point: CGPoint, state: UIGestureRecognizer.State) {
        guard isViewLoaded, !closing, !expanded else { return }
        func hit(_ target: UIView) -> Bool { target.bounds.contains(target.convert(point, from: view)) }
        // Rows scrolled out of the card are clipped, so they only count inside it.
        let button = buttons.first(where: hit) ?? (hit(card) ? actionRows.first(where: hit) : nil)
        if button !== hovered {
            if button != nil { DiguesHaptics.tap() }
            let previous = hovered
            hovered = button
            if let button { rowHighlights[ObjectIdentifier(button)]?.alpha = 1 }
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState]) {
                if let previous { self.rowHighlights[ObjectIdentifier(previous)]?.alpha = 0 }
                previous?.transform = .identity
                button?.transform =
                    self.actionRows.contains { $0 === button } ? .identity : CGAffineTransform(scaleX: 1.5, y: 1.5)
            }
        }
        guard state == .ended || state == .cancelled || state == .failed, let button else { return }
        if state == .ended, actionRows.contains(button) {
            button.sendActions(for: .touchUpInside)
        } else if state == .ended, let emoji = button.currentTitle {
            choose(emoji)
        } else if let highlight = rowHighlights[ObjectIdentifier(button)] {
            UIView.animate(withDuration: 0.3) { highlight.alpha = 0 }
        }
    }
}

/// Over the app's window while the menu sits in the keyboard's: retains the uncontained menu and hands touches
/// that fall through the keyboard's window above the keys to the menu.
private final class TouchForwarder: UIView {
    var menu: HistoryMessageMenu?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let target = menu?.view, target.window != nil else { return nil }
        let windowPoint = convert(point, to: window)
        return target.hitTest(windowPoint, with: event)
    }
}
