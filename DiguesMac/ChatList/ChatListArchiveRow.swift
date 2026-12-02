import AppKit
import Chatmail

/// How the Archived Chats entry shows in the main list; remembered per profile.
enum ArchiveMode: String {
    /// A full chat row with the newest archived names.
    case normal
    /// The one-line capsule.
    case collapsed
    /// A full row scrolled out of sight above the first chat until the list is pulled down.
    case hidden

    var collapseTitle: String { self == .collapsed ? String(localized: "Expand") : String(localized: "Collapse") }
    var collapseSymbol: String {
        self == .collapsed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left"
    }
    var visibilityTitle: String { self == .hidden ? String(localized: "Pin") : String(localized: "Hide") }
    var visibilitySymbol: String { self == .hidden ? "pin" : "eye.slash" }

    static func key(_ accountId: Int) -> String { "macArchiveMode.\(accountId)" }

    var rowHeight: CGFloat { self == .collapsed ? ArchiveLinkCellView.height : MacMetrics.chatListRowHeight }
}

/// The Archived Chats entry as a chat row: archive disc, the names of the newest archived chats (unread ones
/// emphasised), the newest date and the unread count in the muted badge.
@MainActor
final class ArchiveRowCellView: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("ArchiveRowCell")
    private let disc = NSView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: String(localized: "Archived Chats"))
    private let date = NSTextField(labelWithString: "")
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let badge = UnreadBadge()
    private var top: [ChatListItem] = []
    var colors = SidebarColors.initial {
        didSet {
            badge.colors = colors
            applyColors()
        }
    }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        disc.wantsLayer = true
        disc.layer?.cornerRadius = MacMetrics.chatListAvatar / 2
        icon.image = NSImage(systemSymbolName: "archivebox.fill", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 26, weight: .medium)
        icon.contentTintColor = .white
        title.font = MacTypography.chatListTitle
        title.lineBreakMode = .byTruncatingTail
        date.font = MacTypography.chatListDate
        date.alignment = .right
        preview.font = MacTypography.chatListPreview
        preview.maximumNumberOfLines = 2
        preview.lineBreakMode = .byTruncatingTail
        preview.cell?.truncatesLastVisibleLine = true
        badge.isMuted = true
        for view in [icon, title, date, preview] as [NSView] { view.setAccessibilityElement(false) }
        for view in [disc, icon, title, date, preview, badge] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    func configure(unread: Int, top: [ChatListItem]) {
        self.top = top
        badge.count = unread
        date.stringValue = top.compactMap(\.lastUpdatedDate).max().map { ChatListDate.format($0) } ?? ""
        applyColors()
        needsLayout = true
    }

    override func accessibilityLabel() -> String? {
        let names = top.map(\.name).joined(separator: ", ")
        return [title.stringValue, badge.count > 0 ? "\(badge.count)" : "", names].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    private func applyColors() {
        title.textColor = colors.title
        date.textColor = colors.rowText
        let names = NSMutableAttributedString()
        for (index, chat) in top.enumerated() {
            if index > 0 { names.append(NSAttributedString(string: ", ", attributes: [.foregroundColor: colors.secondary])) }
            names.append(
                NSAttributedString(
                    string: chat.name,
                    attributes: [.foregroundColor: chat.freshMessageCounter > 0 ? colors.title : colors.secondary]))
        }
        names.addAttribute(.font, value: MacTypography.chatListPreview, range: NSRange(location: 0, length: names.length))
        preview.attributedStringValue = names
    }

    override func layout() {
        super.layout()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            disc.layer?.backgroundColor = RevealAction.Tone.accent.color.cgColor
        }
        let inset = MacMetrics.chatListInset
        let size = MacMetrics.chatListAvatar
        disc.frame = CGRect(x: inset, y: inset, width: size, height: size)
        icon.frame = disc.frame
        let textX = inset * 2 + size
        let right = bounds.width - 9
        let dateWidth = date.stringValue.isEmpty ? 0 : ceil(date.fittingSize.width)
        date.frame = CGRect(x: right - dateWidth + 2, y: 10, width: dateWidth, height: 17)
        title.frame = CGRect(
            x: textX, y: 8, width: max(0, (dateWidth > 0 ? right - dateWidth - 6 : right) - textX), height: 19)
        let badgeSize = badge.isHidden ? .zero : badge.fittingSize
        badge.frame = CGRect(x: right - badgeSize.width, y: 40, width: badgeSize.width, height: badgeSize.height)
        let trailing = badge.isHidden ? 0 : badgeSize.width + 6
        preview.frame = CGRect(x: textX, y: 29, width: max(0, right - trailing - textX), height: 34)
    }
}
