import AppKit
import Chatmail

/// One chat in the sidebar. Fixed geometry: every row is the same height whatever it shows, so nothing shifts.
@MainActor
final class ChatListCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("ChatListCell")

    private let avatar = AvatarView()
    private let title = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let badge = UnreadBadge()
    private let pin = NSImageView()
    private var row: ChatListStore.Row?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        title.font = MacTypography.chatListTitle
        title.lineBreakMode = .byTruncatingTail
        date.font = MacTypography.chatListDate
        date.alignment = .right
        preview.font = MacTypography.chatListPreview
        preview.maximumNumberOfLines = 2
        preview.lineBreakMode = .byTruncatingTail
        preview.cell?.truncatesLastVisibleLine = true
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: String(localized: "Pinned"))
        pin.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        pin.frameCenterRotation = -45
        for view in [avatar, title, date, preview, badge, pin] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ row: ChatListStore.Row) {
        self.row = row
        switch row {
        case .chat(let item):
            avatar.show(item)
            title.stringValue = item.name
            date.stringValue = item.lastUpdatedDate.map { ChatListDate.format($0) } ?? ""
            badge.count = item.freshMessageCounter
            badge.isMuted = item.isMuted
            pin.isHidden = !item.isPinned || item.freshMessageCounter > 0
        case .archive(let unread, _):
            avatar.showArchive(isActive: unread > 0)
            title.stringValue = String(localized: "Archived Chats")
            date.stringValue = ""
            badge.count = unread
            badge.isMuted = true
            pin.isHidden = true
        }
        applyColors()
        needsLayout = true
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private var isSelected: Bool { backgroundStyle == .emphasized }

    private func applyColors() {
        title.textColor = isSelected ? .white : .labelColor
        date.textColor = isSelected ? .white.withAlphaComponent(0.8) : .secondaryLabelColor
        pin.contentTintColor = isSelected ? .white.withAlphaComponent(0.8) : .tertiaryLabelColor
        badge.isSelected = isSelected
        preview.attributedStringValue = previewText
    }

    private var previewText: NSAttributedString {
        let body = isSelected ? NSColor.white.withAlphaComponent(0.8) : NSColor.secondaryLabelColor
        switch row {
        case .chat(let item):
            // Core puts its translated "Draft" (or the group sender) in summaryText1; the state tells a draft apart.
            let isDraft = item.summaryStatus == 19  // DC_STATE_OUT_DRAFT
            let text = NSMutableAttributedString()
            if !item.summaryText1.isEmpty {
                let prefix = isSelected ? NSColor.white : isDraft ? NSColor.systemRed : NSColor.labelColor
                text.append(NSAttributedString(string: item.summaryText1 + ": ", attributes: [.foregroundColor: prefix]))
            }
            // Core joins a summary's lines with spaces, so later `>` quote markers land mid-line; drop them too.
            let summary = MessageMarkup.preview(item.summaryText2).replacingOccurrences(of: " > ", with: " ")
            text.append(NSAttributedString(string: summary, attributes: [.foregroundColor: body]))
            text.addAttribute(.font, value: MacTypography.chatListPreview, range: NSRange(location: 0, length: text.length))
            return text
        case .archive(_, let names):
            return NSAttributedString(
                string: names.joined(separator: ", "),
                attributes: [.foregroundColor: body, .font: MacTypography.chatListPreview])
        case nil:
            return NSAttributedString()
        }
    }

    override func layout() {
        super.layout()
        let inset = MacMetrics.chatListInset
        let size = MacMetrics.chatListAvatar
        avatar.frame = CGRect(x: inset, y: inset, width: size, height: size)
        let textX = inset * 2 + size
        let right = bounds.width - inset - 4
        let dateWidth = ceil(date.fittingSize.width)
        // Labels pad their text by 2 pt; shift so the time's last digit lines up with the badge edge.
        date.frame = CGRect(x: right - dateWidth + 2, y: 10, width: dateWidth, height: 17)
        title.frame = CGRect(x: textX, y: 9, width: max(0, right - dateWidth - 6 - textX), height: 19)
        let badgeSize = badge.isHidden ? .zero : badge.fittingSize
        badge.frame = CGRect(x: right - badgeSize.width, y: 38, width: badgeSize.width, height: badgeSize.height)
        pin.frame = CGRect(x: right - 16, y: 39, width: 16, height: 16)
        let trailing = badge.isHidden ? (pin.isHidden ? 0 : 22) : badgeSize.width + 6
        preview.frame = CGRect(x: textX, y: 29, width: max(0, right - trailing - textX), height: 34)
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
    var isMuted = false { didSet { needsDisplay = true } }
    var isSelected = false { didSet { needsDisplay = true } }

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
        let fill: NSColor = isSelected ? .white : isMuted ? .systemGray : .controlAccentColor
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        label.textColor = isSelected ? .controlAccentColor : .white
    }
}

/// Selected rows get the accent fill with rounded corners.
@MainActor
final class ChatListRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 10, yRadius: 10).fill()
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}
