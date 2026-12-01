import AppKit
import Chatmail

/// Section header row for sidebar search results (e.g. "RECENT", "CHATS AND CONTACTS", "MESSAGES").
@MainActor
final class SearchSectionHeaderView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("SearchSectionHeader")

    private let titleLabel = NSTextField(labelWithString: "")
    private let clearButton = NSButton(title: String(localized: "Clear"), target: nil, action: nil)
    var colors = SidebarColors.initial { didSet { clearButton.contentTintColor = colors.accent } }
    private var onClear: (() -> Void)?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        clearButton.isBordered = false
        clearButton.font = .systemFont(ofSize: 11, weight: .medium)
        clearButton.contentTintColor = colors.accent
        clearButton.target = self
        clearButton.action = #selector(clearTapped)
        clearButton.isHidden = true
        addSubview(titleLabel)
        addSubview(clearButton)
    }

    required init?(coder: NSCoder) { nil }

    func configure(title: String, onClear: (() -> Void)? = nil) {
        titleLabel.stringValue = title.localizedUppercase
        self.onClear = onClear
        clearButton.isHidden = onClear == nil
        needsLayout = true
    }

    @objc private func clearTapped() { onClear?() }

    override func layout() {
        super.layout()
        let clearWidth = clearButton.isHidden ? 0 : ceil(clearButton.fittingSize.width) + 4
        clearButton.frame = CGRect(x: bounds.width - 12 - clearWidth, y: 5, width: clearWidth, height: 18)
        titleLabel.frame = CGRect(x: 12, y: 7, width: max(0, bounds.width - 24 - clearWidth), height: 15)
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
        nameLabel.font = MacTypography.chatListTitle
        nameLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = MacTypography.chatListDate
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
        nameLabel.textColor = isSelected ? colors.selectedText : .labelColor
        subtitleLabel.textColor = isSelected ? colors.selectedText.withAlphaComponent(0.8) : .secondaryLabelColor
        badge.isSelected = isSelected
    }

    override func layout() {
        super.layout()
        let avatarSize: CGFloat = 38
        avatar.frame = CGRect(x: 12, y: (bounds.height - avatarSize) / 2, width: avatarSize, height: avatarSize)
        let textX: CGFloat = 12 + avatarSize + 10
        let right = bounds.width - 14
        let badgeSize = badge.isHidden ? .zero : badge.fittingSize
        badge.frame = CGRect(
            x: right - badgeSize.width, y: (bounds.height - badgeSize.height) / 2, width: badgeSize.width,
            height: badgeSize.height)
        let textWidth = max(0, right - (badge.isHidden ? 0 : badgeSize.width + 6) - textX)
        if subtitleLabel.isHidden {
            nameLabel.frame = CGRect(x: textX, y: (bounds.height - 19) / 2, width: textWidth, height: 19)
        } else {
            nameLabel.frame = CGRect(x: textX, y: 9, width: textWidth, height: 18)
            subtitleLabel.frame = CGRect(x: textX, y: 28, width: textWidth, height: 16)
        }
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
        titleLabel.textColor = isSelected ? colors.selectedText : .labelColor
        dateLabel.textColor = isSelected ? colors.selectedText.withAlphaComponent(0.82) : .secondaryLabelColor
        deliveryStatus.isSelected = isSelected
        snippetLabel.attributedStringValue = buildSnippet()
    }

    private func buildSnippet() -> NSAttributedString {
        guard let hit else { return NSAttributedString() }
        let message = hit.message
        let raw = message.text.isEmpty ? (message.fileName ?? Self.fallbackLabel(for: message)) : message.text
        let bodyColor: NSColor = isSelected ? colors.selectedText.withAlphaComponent(0.85) : .secondaryLabelColor
        let highlightColor: NSColor = isSelected ? colors.selectedText : .labelColor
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
                        .foregroundColor: isSelected ? colors.selectedText : NSColor.labelColor,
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
