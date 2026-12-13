import AppKit

@MainActor
final class ChatSuggestionRow: NSTableCellView {
    var onPick: (() -> Void)?
    private let avatar = AvatarView()
    private let symbol = NSImageView()
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        addSubview(avatar)
        addSubview(symbol)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func accessibilityPerformPress() -> Bool {
        guard let onPick else { return false }
        onPick()
        return true
    }

    func show(_ item: ComposerSuggestion) {
        let title: String, detail: String
        switch item {
        case .member(let member):
            title = member.token
            detail = member.name.isEmpty ? "" : member.address
            avatar.showProfile(id: member.id, name: title, coreColor: member.color, picture: member.avatarPath)
            avatar.isHidden = false
            symbol.isHidden = true
        case .search(let kind):
            title = String(localized: kind.title)
            detail = "@\(kind.rawValue)"
            symbol.image = NSImage(systemSymbolName: kind == .gif ? "film" : "photo", accessibilityDescription: nil)
            symbol.contentTintColor = .controlAccentColor
            symbol.symbolConfiguration = .init(pointSize: 16, weight: .medium)
            avatar.isHidden = true
            symbol.isHidden = false
        case .command(let command):
            title = "/\(command.name)"
            detail = command.description
            avatar.isHidden = true
            symbol.isHidden = true
        }
        let text = NSMutableAttributedString(string: title, attributes: [.font: MacTypography.chatListTitle])
        if !detail.isEmpty {
            text.append(
                NSAttributedString(
                    string: "  " + detail,
                    attributes: [
                        .font: MacTypography.body, .foregroundColor: NSColor.secondaryLabelColor,
                    ]))
        }
        label.attributedStringValue = text
        setAccessibilityLabel(text.string)
    }

    override func layout() {
        super.layout()
        avatar.frame = CGRect(x: 6, y: floor(bounds.midY - 14), width: 28, height: 28)
        symbol.frame = avatar.frame
        label.frame = CGRect(x: 44, y: floor(bounds.midY - 9), width: max(0, bounds.width - 50), height: 18)
    }
}
