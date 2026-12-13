import AppKit
import Chatmail

/// Section header row for sidebar search results (e.g. "RECENT", "CHATS AND CONTACTS", "MESSAGES").
@MainActor
final class SearchSectionHeaderView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("SearchSectionHeader")

    private let titleLabel = NSTextField(labelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private var action: (() -> Void)?
    var colors = SidebarColors.initial {
        didSet {
            titleLabel.textColor = colors.secondary
            button.contentTintColor = colors.secondary
        }
    }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        titleLabel.font = MacTypography.chatListDate
        titleLabel.textColor = colors.secondary
        titleLabel.lineBreakMode = .byTruncatingTail
        button.isBordered = false
        button.font = MacTypography.chatListDate
        button.contentTintColor = colors.secondary
        button.target = self
        button.action = #selector(pressed)
        addSubview(titleLabel)
        addSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    func configure(title: String, actionTitle: String?, action: (() -> Void)?) {
        titleLabel.stringValue = title.localizedUppercase
        self.action = action
        button.isHidden = action == nil
        button.title = actionTitle ?? ""
        needsLayout = true
    }

    @objc private func pressed() { action?() }

    override func layout() {
        super.layout()
        let width = button.isHidden ? 0 : ceil(button.fittingSize.width)
        button.frame = CGRect(x: bounds.width - 10 - width, y: 0, width: width, height: bounds.height)
        let height = ceil(titleLabel.fittingSize.height)
        titleLabel.frame = CGRect(
            x: 10, y: floor((bounds.height - height) / 2), width: max(0, bounds.width - 20 - width), height: height)
    }
}

/// Compact peer row for sidebar search results (matching chats, recent chats, and contacts).
@MainActor
final class SearchPeerCellView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("SearchPeerCell")

    var colors = SidebarColors.initial { didSet { badge.colors = colors; applyColors() } }
    private let avatar = AvatarView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badge = UnreadBadge()

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = MacTypography.chatListPreview
        subtitleLabel.lineBreakMode = .byTruncatingTail
        for view in [avatar, nameLabel, subtitleLabel, badge] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    func configure(chat: ChatListItem, subtitle: String?) {
        avatar.show(chat)
        nameLabel.stringValue = chat.name
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = (subtitle ?? "").isEmpty
        badge.count = chat.freshMessageCounter
        badge.isMuted = chat.isMuted
        applyColors()
        needsLayout = true
    }

    func configure(contact: PeerContact) {
        avatar.show(contact)
        nameLabel.stringValue = contact.displayName
        subtitleLabel.stringValue = contact.isBot ? String(localized: "bot") : contact.address
        subtitleLabel.isHidden = false
        badge.count = 0
        badge.isMuted = false
        applyColors()
        needsLayout = true
    }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { applyColors() } }

    private var isSelected: Bool { backgroundStyle == .emphasized }

    private func applyColors() {
        nameLabel.textColor = isSelected ? colors.selectedText : colors.title
        subtitleLabel.textColor = isSelected ? colors.selectedText.withAlphaComponent(0.8) : colors.secondary
        badge.isSelected = isSelected
    }

    override func layout() {
        super.layout()
        let avatarSize: CGFloat = 36
        avatar.frame = CGRect(x: 10, y: (bounds.height - avatarSize) / 2, width: avatarSize, height: avatarSize)
        let textX: CGFloat = 10 + avatarSize + 10
        let right = bounds.width - 10
        let badgeSize = badge.isHidden ? .zero : badge.fittingSize
        badge.frame = CGRect(
            x: right - badgeSize.width, y: (bounds.height - badgeSize.height) / 2, width: badgeSize.width,
            height: badgeSize.height)
        let textWidth = max(0, right - (badge.isHidden ? 0 : badgeSize.width + 6) - textX)
        if subtitleLabel.isHidden {
            nameLabel.frame = CGRect(x: textX, y: (bounds.height - 19) / 2, width: textWidth, height: 19)
        } else {
            nameLabel.frame = CGRect(x: textX, y: bounds.midY - 17, width: textWidth, height: 17)
            subtitleLabel.frame = CGRect(x: textX, y: bounds.midY, width: textWidth, height: 17)
        }
    }
}

@MainActor
final class SearchShimmerCellView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("SearchShimmerCell")
    private let gradient = CAGradientLayer()
    private let shapes = CAShapeLayer()
    var colors = SidebarColors.initial { didSet { updateColors() } }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.locations = [0, 0.5, 1]
        gradient.mask = shapes
        layer?.addSublayer(gradient)
        setAccessibilityElement(false)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let base = colors.secondary.withAlphaComponent(0.13).cgColor
            gradient.colors = [base, colors.secondary.withAlphaComponent(0.26).cgColor, base]
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        gradient.removeAnimation(forKey: "shimmer")
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.5, -0.25, 0]
        sweep.toValue = [1, 1.25, 1.5]
        sweep.duration = 1.2
        sweep.timingFunction = CAMediaTimingFunction(name: .linear)
        sweep.repeatCount = .infinity
        gradient.add(sweep, forKey: "shimmer")
    }

    override func layout() {
        super.layout()
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: 10, y: bounds.midY - 18, width: 36, height: 36))
        for (dy, width) in [(-10.0, 82.0), (5.0, 145.0)] {
            let rect = CGRect(x: 56, y: bounds.midY + dy, width: max(0, min(width, bounds.width - 66)), height: 7)
            path.addRoundedRect(in: rect, cornerWidth: 3.5, cornerHeight: 3.5)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        shapes.frame = bounds
        shapes.path = path
        CATransaction.commit()
    }
}

/// Message hit row in sidebar search results, showing the chat avatar, date, delivery status and highlighted snippet.
@MainActor
final class SearchMessageCellView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("SearchMessageCell")

    var colors = SidebarColors.initial { didSet { deliveryStatus.colors = colors; applyColors() } }
    private let avatar = AvatarView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let deliveryStatus = DeliveryStatusView()
    private let dateLabel = NSTextField(labelWithString: "")
    private let snippetLabel = NSTextField(wrappingLabelWithString: "")
    private var hit: ChatListSearch.Hit?
    private var query = ""

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        titleLabel.font = MacTypography.chatListTitle
        titleLabel.lineBreakMode = .byTruncatingTail
        dateLabel.font = MacTypography.chatListDate
        dateLabel.alignment = .right
        snippetLabel.font = MacTypography.chatListPreview
        snippetLabel.maximumNumberOfLines = 2
        snippetLabel.lineBreakMode = .byTruncatingTail
        snippetLabel.cell?.truncatesLastVisibleLine = true
        for view in [avatar, titleLabel, deliveryStatus, dateLabel, snippetLabel] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    func configure(hit: ChatListSearch.Hit, query: String) {
        self.hit = hit
        self.query = query
        avatar.show(hit.chat)
        titleLabel.stringValue = hit.chat.name
        deliveryStatus.status = hit.message.isOutgoing ? MessageDeliveryStatus(coreState: hit.message.state) : nil
        dateLabel.stringValue = ChatListDate.format(hit.message.date)
        applyColors()
        needsLayout = true
    }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { applyColors() } }

    private var isSelected: Bool { backgroundStyle == .emphasized }

    private func applyColors() {
        titleLabel.textColor = isSelected ? colors.selectedText : colors.title
        dateLabel.textColor = isSelected ? colors.selectedText.withAlphaComponent(0.82) : colors.secondary
        deliveryStatus.isSelected = isSelected
        snippetLabel.attributedStringValue = buildSnippet()
    }

    private func buildSnippet() -> NSAttributedString {
        guard let hit else { return NSAttributedString() }
        let message = hit.message
        let raw =
            message.text.isEmpty
            ? (message.stickerSummary() ?? message.fileName ?? Self.fallbackLabel(for: message)) : message.text
        let bodyColor: NSColor = isSelected ? colors.selectedText.withAlphaComponent(0.85) : colors.secondary
        let highlightColor: NSColor = isSelected ? colors.selectedText : colors.title
        let result = NSMutableAttributedString()
        if hit.chat.isGroup {
            let sender =
                message.isOutgoing
                ? String(localized: "You")
                : (message.overrideSenderName ?? message.sender.displayName)
            result.append(
                NSAttributedString(
                    string: sender + ": ",
                    attributes: [
                        .font: MacTypography.chatListPreview,
                        .foregroundColor: isSelected ? colors.selectedText : colors.title,
                    ]))
        }
        result.append(
            Self.highlightedSnippet(
                raw, query: query, font: MacTypography.chatListPreview, bodyColor: bodyColor, highlightColor: highlightColor))
        return result
    }

    private static func fallbackLabel(for message: ChatMessage) -> String {
        switch message.viewType {
        case "Image": String(localized: "Photo")
        case "Gif": String(localized: "GIF")
        case "Video": String(localized: "Video")
        case "Voice": String(localized: "Voice message")
        case "Audio": String(localized: "Audio")
        case "Sticker": String(localized: "Sticker")
        case "File": String(localized: "File")
        default: String(localized: "Message")
        }
    }

    private static func highlightedSnippet(
        _ text: String, query: String, font: NSFont, bodyColor: NSColor, highlightColor: NSColor
    ) -> NSAttributedString {
        let plain = MessageMarkup.preview(text)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let first = trimmed.isEmpty ? nil : plain.range(of: trimmed, options: options)
        var start = plain.startIndex
        if let position = first?.lowerBound, plain.index(position, offsetBy: -40, limitedBy: start) != nil {
            let context = plain.index(position, offsetBy: -18)
            if let space = plain[context..<position].firstIndex(where: \.isWhitespace) {
                start = plain.index(after: space)
            } else {
                start = context
            }
        }
        let end = plain.index(start, offsetBy: 144, limitedBy: plain.endIndex) ?? plain.endIndex
        let excerpt = plain[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let boldFont = NSFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        let baseAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: bodyColor]
        let hitAttrs: [NSAttributedString.Key: Any] = [.font: boldFont, .foregroundColor: highlightColor]
        let result = NSMutableAttributedString(string: start == plain.startIndex ? "" : "…", attributes: baseAttrs)
        var rest = excerpt[...]
        while !trimmed.isEmpty, let match = rest.range(of: trimmed, options: options), !match.isEmpty {
            result.append(NSAttributedString(string: String(rest[..<match.lowerBound]), attributes: baseAttrs))
            result.append(NSAttributedString(string: String(rest[match]), attributes: hitAttrs))
            rest = rest[match.upperBound...]
        }
        result.append(NSAttributedString(string: String(rest), attributes: baseAttrs))
        if end != plain.endIndex { result.append(NSAttributedString(string: "…", attributes: baseAttrs)) }
        return result
    }

    override func layout() {
        super.layout()
        let inset = MacMetrics.chatListInset
        let size = MacMetrics.chatListAvatar
        avatar.frame = CGRect(x: inset, y: inset, width: size, height: size)
        let textX = inset * 2 + size
        let right = bounds.width - inset - 4
        let dateWidth = ceil(dateLabel.fittingSize.width)
        dateLabel.frame = CGRect(x: right - dateWidth + 2, y: 10, width: dateWidth, height: 17)
        var topRight = right - dateWidth - 6
        if !deliveryStatus.isHidden {
            let w = deliveryStatus.intrinsicWidth
            deliveryStatus.frame = CGRect(x: topRight - w, y: 12, width: w, height: 13)
            topRight -= w + 4
        }
        titleLabel.frame = CGRect(x: textX, y: 9, width: max(0, topRight - textX), height: 19)
        snippetLabel.frame = CGRect(x: textX, y: 29, width: max(0, right - textX), height: 34)
    }
}

/// Action row in sidebar search (load next page or retry error).
@MainActor
final class SearchActionCellView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("SearchActionCell")

    private let button = NSButton(title: "", target: nil, action: nil)
    var colors = SidebarColors.initial { didSet { button.contentTintColor = colors.accent } }
    private var handler: (() -> Void)?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        button.isBordered = false
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.contentTintColor = colors.accent
        button.target = self
        button.action = #selector(pressed)
        addSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    func configure(title: String, action: @escaping () -> Void) {
        button.title = title
        handler = action
        needsLayout = true
    }

    @objc private func pressed() { handler?() }

    override func layout() {
        super.layout()
        let size = button.fittingSize
        button.frame = CGRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height)
    }
}
