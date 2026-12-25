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
    /// How far the long press had squeezed the bubble; the lift starts from there.
    private let pressScale: CGFloat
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
    private(set) weak var host: UIViewController?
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
        snapshot: UIImage, pressScale: CGFloat = 1, originalFrame: @escaping () -> CGRect,
        setExtracted: @escaping (Bool) -> Void
    ) {
        self.message = message
        self.actions = actions
        self.receipts = receipts
        self.readCount = readCount
        self.originalFrame = originalFrame
        self.setExtracted = setExtracted
        self.pressScale = pressScale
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
        if MarkdownDocument.isRichMessage(message.text) {
            addRow(String(localized: "Read"), icon: "doc.richtext") { [actions, message] in
                actions.openMarkdown(message)
            }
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
        // A pack or sticker catalog bubble opens natively; its webxdc app stays reachable here.
        if message.viewType == "Webxdc", (message.downloadState ?? "Done") == "Done",
            StickerPackInstall.isPack(message.fileName)
                || StickerCatalogStore.isCandidate(
                    fileName: message.fileName,
                    infoName: WebxdcStore.shared.info(accountId: actions.accountId, messageId: message.id)?.name)
        {
            addRow(String(localized: "Open as App"), icon: "app") { [actions, message] in actions.openWebxdc(message) }
        }
        addRow(String(localized: "Forward"), icon: "arrowshape.turn.up.right") { [actions, message] in actions.forward(message) }
        if BubbleContentKind(message) == .sticker {
            addRow(String(localized: "Add to Stickers"), icon: "face.smiling") { [actions, message] in actions.addSticker(message)
            }
        }
        // Ids up to 9 are core's own senders (device chat, info), never a person to report.
        if !message.isOutgoing, !message.isInfo, message.fromId > 9, let report = Self.reportPayload(for: message) {
            addRow(String(localized: "Report"), icon: "exclamationmark.bubble") {
                Self.openReport(report)
            }
        }
        addRow(String(localized: "Delete"), icon: "trash", destructive: true) { [weak self] in self?.confirmDelete() }
        addSectionSeparator()
        addRow(String(localized: "Select"), icon: "checkmark.circle", immediate: true) {
            [actions, message] in actions.select(message)
        }
        view.addSubview(imageView)
        view.accessibilityViewIsModal = true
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

    /// The report goes by email with what only this device can read: the sender's address and message details.
    /// Falls back to an alert with a copy action if no mail app is configured.
    private static func reportPayload(for message: ChatMessage) -> (url: URL, body: String)? {
        let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let excerpt = trimmed.count > 2000 ? String(trimmed.prefix(2000)) + "…" : trimmed
        var lines = [
            "Sender: \(message.sender.address)",
            "Type: \(message.viewType) (#\(message.id))",
        ]
        if excerpt.isEmpty {
            lines.append("(Media or attachment without text)")
        } else {
            lines.append("")
            lines.append(excerpt)
        }
        let body = lines.joined(separator: "\n")
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "abuse@digues.me"
        components.queryItems = [
            URLQueryItem(name: "subject", value: "Digues report"),
            URLQueryItem(name: "body", value: body),
        ]
        guard let url = components.url else { return nil }
        return (url, body)
    }

    private static func openReport(_ report: (url: URL, body: String)) {
        UIApplication.shared.open(report.url, options: [:]) { opened in
            guard !opened else { return }
            let alert = UIAlertController(
                title: String(localized: "Report Message"),
                message: String(localized: "Send this report to abuse@digues.me."),
                preferredStyle: .alert
            )
            alert.addAction(
                UIAlertAction(title: String(localized: "Copy Report"), style: .default) { _ in
                    UIPasteboard.general.string = "To: abuse@digues.me\n\n\(report.body)"
                })
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
            UIApplication.shared.topViewController?.present(alert, animated: true)
        }
    }

    @discardableResult
    private func addRow(
        _ title: String, icon: String, secondary: Bool = false, red: Bool = false, destructive: Bool = false,
        immediate: Bool = false, action: @escaping () -> Void
    ) -> UIButton {
        let button = UIButton(type: .system)
        button.accessibilityLabel = title
        let color: UIColor = destructive || red ? .systemRed : secondary ? .secondaryLabel : .label
        let label = UILabel()
        label.font = DiguesSystemFont.uiFont(size: secondary ? 14 : 17)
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
        let area = view.bounds.inset(by: view.safeAreaInsets)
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
        let screen = view.bounds.inset(by: view.safeAreaInsets)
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
        stripIsIncoming = incoming
        stripAnchorFraction = min(max(anchor / max(stripWidth, 1), 0), 1)
    }

    /// Whether the reaction strip is anchored to the bubble's trailing edge (`incoming == true`) or leading edge.
    private var stripIsIncoming = false
    /// Normalized horizontal position (0...1) of the thought-bubble drops along the reaction strip.
    private var stripAnchorFraction: CGFloat = 0.5

    private func place(_ view: UIView, _ rect: CGRect) {
        view.bounds = CGRect(origin: .zero, size: rect.size)
        view.center = CGPoint(x: rect.midX, y: rect.midY)
    }

    private static var reducesMotion: Bool {
        UIAccessibility.isReduceMotionEnabled || !PowerSaving.shared.allows(.interfaceEffects)
    }

    /// Dismisses any open keyboard smoothly as the menu lifts, so the preview and action card get the full screen.
    func show(over conversation: UIViewController) {
        var host = conversation
        while let parent = host.parent { host = parent }
        self.host = host
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contain(in: host)
        view.layoutIfNeeded()
        let reduceMotion = Self.reducesMotion
        UIView.performWithoutAnimation {
            if reduceMotion {
                imageView.alpha = 0
            } else {
                positionAtSource(scale: pressScale)
                setExtracted(true)
            }
            imageView.isHidden = false
        }
        UIApplication.shared.dismissKeyboard()
        if !reduceMotion {
            UIView.animate(
                springDuration: 0.38, bounce: 0.08, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]
            ) {
                for movingView in [self.imageView, self.card, self.stripContainer, self.smallDropContainer] {
                    movingView.transform = .identity
                }
            }
            let anchorX = stripAnchorFraction * strip.bounds.width
            let stripWidth = max(strip.bounds.width, 1)
            for subview in emojiStack.arrangedSubviews {
                let distance = abs(subview.center.x - anchorX)
                let delay = Double(distance / stripWidth) * 0.12
                subview.layer.animateContextSpring(
                    from: 0.25 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.32, delay: delay,
                    damping: 96)
            }
        }
        backdrop.setVisible(true, animated: true, duration: 0.22)
        UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
            for panel in [self.card, self.stripContainer, self.smallDropContainer] { panel.alpha = 1 }
            self.imageView.alpha = 1
        }
        UIAccessibility.post(notification: .screenChanged, argument: buttons.first)
    }

    private func contain(in host: UIViewController) {
        host.addChild(self)
        view.frame = host.view.bounds
        host.view.addSubview(view)
        didMove(toParent: host)
    }

    /// Keep the panels attached to the message's actual top and bottom edges throughout both the lift and its return,
    /// even when a tall image is scaled down to fit between the reaction strip and action card.
    private func positionAtSource(scale: CGFloat = 1) {
        let source = view.convert(originalFrame(), from: view.window)
        let bubbleSize = imageView.bounds.size
        let bubbleFrame = CGRect(
            x: imageView.center.x - bubbleSize.width / 2,
            y: imageView.center.y - bubbleSize.height / 2,
            width: bubbleSize.width,
            height: bubbleSize.height)
        let sourceScaledWidth = source.width * scale
        let sourceScaledHeight = source.height * scale
        let sourceTop = source.midY - sourceScaledHeight / 2
        let sourceBottom = source.midY + sourceScaledHeight / 2
        let sourceLeading = source.midX - sourceScaledWidth / 2
        let sourceTrailing = source.midX + sourceScaledWidth / 2

        let centerShift = CGAffineTransform(
            translationX: source.midX - imageView.center.x, y: source.midY - imageView.center.y)
        imageView.transform = centerShift.scaledBy(
            x: scale * source.width / max(1, bubbleSize.width),
            y: scale * source.height / max(1, bubbleSize.height))

        let cardShift = CGAffineTransform(
            translationX: message.isOutgoing ? sourceTrailing - bubbleFrame.maxX : sourceLeading - bubbleFrame.minX,
            y: sourceBottom - bubbleFrame.maxY)
        card.transform = Self.grow(card.bounds.size, scale: 0.55, anchorX: message.isOutgoing ? 1 : 0, anchorY: 0)
            .concatenating(cardShift)

        let stripShift = CGAffineTransform(
            translationX: stripIsIncoming ? sourceTrailing - bubbleFrame.maxX : sourceLeading - bubbleFrame.minX,
            y: sourceTop - bubbleFrame.minY)
        stripContainer.transform = Self.grow(
            stripContainer.bounds.size, scale: 0.55, anchorX: stripAnchorFraction, anchorY: 1
        ).concatenating(stripShift)
        smallDropContainer.transform = CGAffineTransform(scaleX: 0.2, y: 0.2).concatenating(stripShift)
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
        let duration: TimeInterval = reaction ? 0.26 : 0.22
        backdrop.setVisible(false, animated: true, duration: duration)
        UIView.animate(withDuration: min(0.14, duration), delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            for panel in [self.card, self.stripContainer, self.smallDropContainer] { panel.alpha = 0 }
        }
        UIView.animate(
            withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            if Self.reducesMotion { self.imageView.alpha = 0 } else { self.positionAtSource() }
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
        let contained = parent != nil
        if contained { willMove(toParent: nil) }
        UIView.performWithoutAnimation {
            setExtracted(false)
            view.removeFromSuperview()
        }
        if contained { removeFromParent() }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func choose(_ emoji: String, haptic: Bool = true) {
        let removing = reactions.isOwn(emoji)
        if haptic {
            if removing { DiguesHaptics.impact(.soft) } else { DiguesHaptics.tap() }
        }
        let reaction = removing ? nil : emoji
        close(reaction: true) { [actions, message] in actions.react(message, reaction) }
    }

    private func expand() {
        guard !expanded, !closing else { return }
        DiguesHaptics.tap()
        expanded = true
        let panel = UIHostingController(
            rootView: ReactionPanel(
                top: ReactionUsage.top(), isOwn: reactions.isOwn,
                onSelect: { [weak self] in self?.choose($0) }))
        panel.safeAreaRegions = []
        panel.view.backgroundColor = .clear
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
        let scope = MessageSelection.deleteScope(
            selectedCount: 1,
            eligibleCount: actions.canDeleteForAll(message) ? 1 : 0,
            isPrivateChat: actions.isPrivateChat())
        let offersDeleteForMe = UserDefaults.standard.bool(forKey: PrivacyPreferences.offersDeleteForMeKey)
        let alert = UIAlertController(title: String(localized: "Delete Message?"), message: nil, preferredStyle: .actionSheet)
        func addDeleteForMe() {
            alert.addAction(
                UIAlertAction(title: String(localized: "Delete for Me"), style: .destructive) { [weak self] _ in
                    guard let self else { return }
                    DiguesHaptics.warning()
                    close { [actions, message] in actions.deleteForMe(message) }
                })
        }
        switch scope {
        case .everyone, .mixed:
            alert.addAction(
                UIAlertAction(title: String(localized: "Delete for Everyone"), style: .destructive) { [weak self] _ in
                    guard let self else { return }
                    DiguesHaptics.warning()
                    close { [actions, message] in actions.deleteForAll(message) }
                })
            if offersDeleteForMe { addDeleteForMe() }
        case .me:
            addDeleteForMe()
        case .plain:
            alert.addAction(
                UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
                    guard let self else { return }
                    DiguesHaptics.warning()
                    close { [actions, message] in actions.deleteForMe(message) }
                })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = rows.arrangedSubviews.last
        host?.present(alert, animated: true)
    }

    @objc private func scrub(_ gesture: UIPanGestureRecognizer) {
        track(gesture.location(in: view), state: gesture.state)
    }

    func track(_ point: CGPoint, state: UIGestureRecognizer.State) {
        guard isViewLoaded, !closing, !expanded else { return }
        if state == .ended || state == .cancelled || state == .failed {
            let chosen = hovered
            hovered = nil
            guard let chosen else { return }
            if state == .ended, actionRows.contains(chosen) {
                chosen.sendActions(for: .touchUpInside)
            } else if state == .ended, let emoji = chosen.currentTitle {
                choose(emoji, haptic: reactions.isOwn(emoji))
            } else {
                UIView.animate(withDuration: 0.3) {
                    self.rowHighlights[ObjectIdentifier(chosen)]?.alpha = 0
                    chosen.transform = .identity
                }
            }
            return
        }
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
    }
}
