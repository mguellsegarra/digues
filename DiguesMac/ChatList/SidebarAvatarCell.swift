import AppKit
import Chatmail

@MainActor
final class SidebarAvatarCell: NSTableCellView, SidebarThemedCell {
    static let identifier = NSUserInterfaceItemIdentifier("SidebarAvatar")
    private let avatar = AvatarView()
    private let archive = NSImageView()
    private let badge = UnreadBadge()
    var colors = SidebarColors.initial { didSet { badge.colors = colors } }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        archive.image = NSImage(systemSymbolName: "archivebox.fill", accessibilityDescription: nil)
        archive.symbolConfiguration = .init(pointSize: 24, weight: .medium)
        archive.contentTintColor = .secondaryLabelColor
        for child in [avatar, archive, badge] { addSubview(child) }
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ row: ChatListStore.Row) {
        avatar.isHidden = row.chat == nil
        archive.isHidden = !avatar.isHidden
        switch row {
        case .chat(let item):
            avatar.show(item)
            toolTip = item.name
            badge.isMuted = item.isMuted
            badge.count = item.freshMessageCounter
        case .archive(let count, _):
            toolTip = String(localized: "Archived Chats")
            badge.isMuted = true
            badge.count = count
        }
        setAccessibilityLabel(toolTip)
        setAccessibilityValue(badge.count > 0 ? String(localized: "\(badge.count) unread messages") : nil)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        avatar.frame = CGRect(x: floor(bounds.midX - 22), y: floor(bounds.midY - 22), width: 44, height: 44)
        archive.frame = avatar.frame
        let size = badge.fittingSize
        badge.frame = CGRect(
            x: min(bounds.width - 3, avatar.frame.maxX + 4) - size.width, y: avatar.frame.minY - 1,
            width: size.width, height: size.height)
    }
}
