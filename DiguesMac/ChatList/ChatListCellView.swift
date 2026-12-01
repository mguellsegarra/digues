import AppKit
import Chatmail

@MainActor
struct SidebarColors: Equatable {
    let accent: NSColor
    let selectedText: NSColor
    let mutedBadge: NSColor
    let mutedBadgeText: NSColor

    init(_ theme: DiguesTheme) {
        accent = NSColor(theme.accent)
        selectedText = NSColor(DiguesTheme.textColor(over: [theme.accent]))
        mutedBadge = NSColor(theme.chatList.unreadBadgeMutedBackground)
        mutedBadgeText = NSColor(DiguesTheme.textColor(over: [theme.chatList.unreadBadgeMutedBackground]))
    }

    static let initial = SidebarColors(DiguesThemePreset.classic.theme)
}

@MainActor
protocol SidebarThemedCell: NSView {
    var colors: SidebarColors { get set }
}

/// One chat in the sidebar. Fixed geometry: every row is the same height whatever it shows, so nothing shifts.
@MainActor
final class ChatListCellView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("ChatListCell")

    private let avatar = AvatarView()
    private let title = NSTextField(labelWithString: "")
    private let deviceBadge = NSImageView()
    private let muteIcon = NSImageView()
    private let deliveryStatus = DeliveryStatusView()
    private let date = NSTextField(labelWithString: "")
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let badge = UnreadBadge()
    private let pin = NSImageView()
    var menuForCell: ((ChatListCellView) -> NSMenu?)?
    private var item: ChatListItem?
    var colors = SidebarColors.initial {
        didSet {
            deliveryStatus.colors = colors
            badge.colors = colors
            applyColors()
        }
    }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        title.font = MacTypography.chatListTitle
        title.lineBreakMode = .byTruncatingTail
        date.font = MacTypography.chatListDate
        date.alignment = .right
        preview.font = MacTypography.chatListPreview
        preview.maximumNumberOfLines = 2
        preview.lineBreakMode = .byTruncatingTail
        preview.cell?.truncatesLastVisibleLine = true

        deviceBadge.image = NSImage(
            systemSymbolName: "checkmark.seal.fill", accessibilityDescription: String(localized: "Verified"))
        deviceBadge.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
        deviceBadge.isHidden = true

        muteIcon.image = NSImage(
            systemSymbolName: "speaker.slash.fill", accessibilityDescription: String(localized: "Muted"))
        muteIcon.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        muteIcon.isHidden = true

        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: String(localized: "Pinned"))
        pin.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        pin.frameCenterRotation = -45

        for view in [avatar, title, deviceBadge, muteIcon, deliveryStatus, date, preview, badge, pin] as [NSView] {
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ item: ChatListItem) {
        self.item = item
        avatar.show(item)
        title.stringValue = item.name
        deviceBadge.isHidden = !item.isDeviceTalk
        muteIcon.isHidden = !item.isMuted
        deliveryStatus.status = MessageDeliveryStatus(coreState: item.summaryStatus)
        date.stringValue = item.lastUpdatedDate.map { ChatListDate.format($0) } ?? ""
        badge.count = item.freshMessageCounter
        badge.isMuted = item.isMuted
        pin.isHidden = !item.isPinned || item.freshMessageCounter > 0
        applyColors()
        needsLayout = true
    }

    override func accessibilityLabel() -> String? {
        [title.stringValue, preview.stringValue, date.stringValue].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func accessibilityPerformPress() -> Bool {
        guard let table = enclosingScrollView?.documentView as? NSTableView else { return false }
        let index = table.row(for: self)
        guard index >= 0 else { return false }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = menuForCell?(self) else { return false }
        Task { @MainActor [weak self] in
            guard let self, window != nil else { return }
            menu.popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
        }
        return true
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private var isSelected: Bool { backgroundStyle == .emphasized }

    private func applyColors() {
        title.textColor = isSelected ? colors.selectedText : .labelColor
        date.textColor = isSelected ? colors.selectedText.withAlphaComponent(0.82) : .secondaryLabelColor
        deviceBadge.contentTintColor = isSelected ? colors.selectedText : colors.accent
        muteIcon.contentTintColor = isSelected ? colors.selectedText.withAlphaComponent(0.75) : .tertiaryLabelColor
        pin.contentTintColor = isSelected ? colors.selectedText.withAlphaComponent(0.8) : .tertiaryLabelColor
        deliveryStatus.isSelected = isSelected
        badge.isSelected = isSelected
        preview.attributedStringValue = previewText
    }

    private var previewText: NSAttributedString {
        let body = isSelected ? colors.selectedText.withAlphaComponent(0.82) : NSColor.secondaryLabelColor
        guard let item else { return NSAttributedString() }
        // Core puts its translated "Draft" (or the group sender) in summaryText1; the state tells a draft apart.
        let isDraft = item.summaryStatus == 19  // DC_STATE_OUT_DRAFT
        let text = NSMutableAttributedString()
        if !item.summaryText1.isEmpty {
            let prefix = isSelected ? colors.selectedText : isDraft ? NSColor.systemRed : NSColor.labelColor
            text.append(NSAttributedString(string: item.summaryText1 + ": ", attributes: [.foregroundColor: prefix]))
        } else if item.isContactRequest {
            let prefix = isSelected ? colors.selectedText : colors.accent
            text.append(
                NSAttributedString(
                    string: String(localized: "Contact request") + ": ", attributes: [.foregroundColor: prefix]))
        }
        // Core joins a summary's lines with spaces, so later `>` quote markers land mid-line; drop them too.
        let summary = MessageMarkup.preview(item.summaryText2).replacingOccurrences(of: " > ", with: " ")
        text.append(NSAttributedString(string: summary, attributes: [.foregroundColor: body]))
        text.addAttribute(.font, value: MacTypography.chatListPreview, range: NSRange(location: 0, length: text.length))
        return text
    }

    override func layout() {
        super.layout()
        let inset = MacMetrics.chatListInset
        let size = MacMetrics.chatListAvatar
        avatar.frame = CGRect(x: inset, y: inset, width: size, height: size)
        let textX = inset * 2 + size
        let right = bounds.width - 9

        let dateWidth = date.stringValue.isEmpty ? 0 : ceil(date.fittingSize.width)
        // Labels pad their text by 2 pt; shift so the time's last digit lines up with the badge edge.
        date.frame = CGRect(x: right - dateWidth + 2, y: 10, width: dateWidth, height: 17)

        var topRightLimit = dateWidth > 0 ? (right - dateWidth - 6) : right
        if !deliveryStatus.isHidden {
            let statusWidth = deliveryStatus.intrinsicWidth
            let statusX = topRightLimit - statusWidth
            deliveryStatus.frame = CGRect(x: statusX, y: 12, width: statusWidth, height: 13)
            topRightLimit = statusX - 4
        }

        // Reserve space after the title text for inline badges (verified device, muted speaker).
        var titleIconsWidth: CGFloat = 0
        if !deviceBadge.isHidden { titleIconsWidth += 17 }
        if !muteIcon.isHidden { titleIconsWidth += 16 }
        let maxTitleWidth = max(0, topRightLimit - textX - titleIconsWidth)
        let naturalTitleWidth = ceil(title.fittingSize.width)
        let usedTitleWidth = min(maxTitleWidth, naturalTitleWidth)
        title.frame = CGRect(x: textX, y: 8, width: usedTitleWidth, height: 19)

        var iconX = textX + usedTitleWidth + 2
        if !deviceBadge.isHidden {
            deviceBadge.frame = CGRect(x: iconX, y: 12, width: 14, height: 14)
            iconX += 17
        }
        if !muteIcon.isHidden {
            muteIcon.frame = CGRect(x: iconX, y: 12, width: 14, height: 14)
        }

        let badgeSize = badge.isHidden ? .zero : badge.fittingSize
        badge.frame = CGRect(x: right - badgeSize.width, y: 38, width: badgeSize.width, height: badgeSize.height)
        pin.frame = CGRect(x: bounds.width - 10 - 16, y: bounds.height - 10 - 16, width: 16, height: 16)
        let trailing = badge.isHidden ? (pin.isHidden ? 0 : 22) : badgeSize.width + 6
        preview.frame = CGRect(x: textX, y: 29, width: max(0, right - trailing - textX), height: 34)
    }
}

/// Crisp vector delivery indicator (clock, single check, double check, or failed exclamation) for outgoing rows.
@MainActor
final class DeliveryStatusView: NSView {
    var status: MessageDeliveryStatus? {
        didSet {
            isHidden = status == nil
            needsDisplay = true
        }
    }
    var isSelected = false { didSet { needsDisplay = true } }
    var colors = SidebarColors.initial { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    var intrinsicWidth: CGFloat {
        switch status {
        case .read: 16
        case .sent, .delivered, .sending, .failed: 12
        case nil: 0
        }
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let status else { return }
        switch status {
        case .sending:
            let color: NSColor = isSelected ? colors.selectedText.withAlphaComponent(0.85) : .secondaryLabelColor
            color.setStroke()
            let circle = NSBezierPath(ovalIn: CGRect(x: 1.5, y: 2, width: 9, height: 9))
            circle.lineWidth = 1.2
            circle.stroke()
            let hands = NSBezierPath()
            hands.move(to: CGPoint(x: 6, y: 4.3))
            hands.line(to: CGPoint(x: 6, y: 6.7))
            hands.line(to: CGPoint(x: 8, y: 6.7))
            hands.lineWidth = 1.2
            hands.lineCapStyle = .round
            hands.lineJoinStyle = .round
            hands.stroke()
        case .sent, .delivered:
            let color: NSColor = isSelected ? colors.selectedText : colors.accent
            drawCheckmark(offsetX: 0.5, color: color)
        case .read:
            let color: NSColor = isSelected ? colors.selectedText : colors.accent
            drawCheckmark(offsetX: 0.5, color: color)
            drawCheckmark(offsetX: 4.8, color: color)
        case .failed:
            let color: NSColor = isSelected ? colors.selectedText : .systemRed
            if let image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            {
                let tinted = image.tinted(with: color)
                tinted.draw(in: CGRect(x: 0.5, y: 1, width: 11, height: 11))
            }
        }
    }

    private func drawCheckmark(offsetX: CGFloat, color: NSColor) {
        color.setStroke()
        let path = NSBezierPath()
        path.move(to: CGPoint(x: offsetX + 1.0, y: 7.0))
        path.line(to: CGPoint(x: offsetX + 3.8, y: 9.8))
        path.line(to: CGPoint(x: offsetX + 9.8, y: 3.2))
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }
}

private extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let copy = self.copy() as? NSImage ?? self
        copy.lockFocus()
        color.set()
        NSRect(origin: .zero, size: copy.size).fill(using: .sourceAtop)
        copy.unlockFocus()
        copy.isTemplate = false
        return copy
    }
}

/// Unread count pill; grey for muted chats.
@MainActor
final class UnreadBadge: NSView {
    private let label = NSTextField(labelWithString: "")

    var count = 0 {
        didSet {
            label.stringValue = count > 999 ? "999+" : "\(count)"
            isHidden = count == 0
        }
    }
    var isMuted = false { didSet { updateColors() } }
    var isSelected = false { didSet { updateColors() } }
    var colors = SidebarColors.initial { didSet { updateColors() } }

    private func updateColors() {
        label.textColor = isSelected ? colors.accent : isMuted ? colors.mutedBadgeText : colors.selectedText
        needsDisplay = true
    }

    init() {
        super.init(frame: .zero)
        label.font = MacTypography.badge
        label.alignment = .center
        addSubview(label)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override var fittingSize: NSSize {
        NSSize(width: max(20, ceil(label.intrinsicContentSize.width) + 12), height: 20)
    }

    override func layout() {
        super.layout()
        let height = ceil(label.intrinsicContentSize.height)
        label.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor = isSelected ? colors.selectedText : isMuted ? colors.mutedBadge : colors.accent
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}

/// Selected rows get an accent plate inset 3 pt with 14 pt corners. A hairline runs under each chat from the text
/// column (full width under the last pinned chat), and none touches a selected row.
@MainActor
final class ChatListRowView: NSTableRowView {
    var colors = SidebarColors.initial {
        didSet {
            guard colors != oldValue else { return }
            for case let cell as any SidebarThemedCell in subviews { cell.colors = colors }
            needsDisplay = true
        }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? any SidebarThemedCell)?.colors = colors
    }

    var isSearchResult = false
    /// Where the bottom hairline starts; nil draws none.
    var separatorX: CGFloat? { didSet { if separatorX != oldValue { needsDisplay = true } } }

    override var isNextRowSelected: Bool { didSet { needsDisplay = true } }

    override func drawBackground(in dirtyRect: NSRect) {
        guard let separatorX, !isSelected, !isNextRowSelected else { return }
        NSColor.separatorColor.setFill()
        CGRect(x: separatorX, y: bounds.height - 1, width: bounds.width - separatorX, height: 1).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        (isSearchResult ? NSColor.unemphasizedSelectedContentBackgroundColor : colors.accent).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 14, yRadius: 14).fill()
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        isSearchResult ? .normal : super.interiorBackgroundStyle
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}

/// The Archived Chats link: a one-line outlined capsule with the archive icon, the title, a chevron and the
/// unread count of archived chats.
@MainActor
final class ArchiveLinkCellView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("ArchiveLinkCell")
    static let height: CGFloat = 35
    private let capsule = NSView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: String(localized: "Archived Chats"))
    private let chevron = NSImageView()
    private let badge = UnreadBadge()
    var colors = SidebarColors.initial { didSet { badge.colors = colors } }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        capsule.wantsLayer = true
        capsule.layer?.cornerRadius = 10
        capsule.layer?.borderWidth = 1
        icon.image = NSImage(systemSymbolName: "archivebox", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        chevron.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        title.font = MacTypography.archiveLink
        for view in [icon, title, chevron] as [NSView] { view.setAccessibilityElement(false) }
        for view in [capsule, icon, title, chevron, badge] as [NSView] { addSubview(view) }
        badge.isMuted = true
    }

    required init?(coder: NSCoder) { nil }

    func configure(unread: Int) {
        badge.count = unread
        needsLayout = true
    }

    override func accessibilityLabel() -> String? {
        badge.count > 0 ? "\(title.stringValue), \(badge.count)" : title.stringValue
    }

    override func updateLayer() {}

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            capsule.layer?.borderColor = NSColor.separatorColor.cgColor
            capsule.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.4).cgColor
        }
        for view in [icon, chevron] { view.contentTintColor = .secondaryLabelColor }
        title.textColor = .secondaryLabelColor
        capsule.frame = CGRect(x: 5, y: 5, width: bounds.width - 10, height: bounds.height - 5)
        let iconSize = icon.intrinsicContentSize, text = title.intrinsicContentSize
        let arrow = chevron.intrinsicContentSize
        let badgeSize = badge.isHidden ? .zero : badge.fittingSize
        let total = iconSize.width + 4 + text.width + 2 + arrow.width + (badge.isHidden ? 0 : 6 + badgeSize.width)
        var x = floor(capsule.frame.midX - total / 2)
        let mid = capsule.frame.midY
        icon.frame = CGRect(x: x, y: floor(mid - iconSize.height / 2), width: iconSize.width, height: iconSize.height)
        x += iconSize.width + 4
        title.frame = CGRect(x: x, y: floor(mid - text.height / 2), width: ceil(text.width), height: text.height)
        x += ceil(text.width) + 2
        chevron.frame = CGRect(x: x, y: floor(mid - arrow.height / 2), width: arrow.width, height: arrow.height)
        badge.frame = CGRect(
            x: chevron.frame.maxX + 6, y: floor(mid - badgeSize.height / 2), width: badgeSize.width, height: badgeSize.height)
    }
}
