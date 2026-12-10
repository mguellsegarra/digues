import AppKit

struct ChatMessageSelection {
    private(set) var ids: Set<Int> = []
    private var anchor: Int?

    mutating func click(_ id: Int, in order: [Int], extending: Bool, adding: Bool) {
        guard id > 0, let end = order.firstIndex(of: id) else { return }
        if extending, let anchor, let start = order.firstIndex(of: anchor) {
            let range = order[min(start, end)...max(start, end)]
            ids = adding ? ids.union(range) : Set(range)
        } else {
            if !ids.insert(id).inserted { ids.remove(id) }
            anchor = ids.isEmpty ? nil : id
        }
    }

    mutating func retain(_ available: Set<Int>) {
        ids.formIntersection(available)
        if let anchor, !available.contains(anchor) || ids.isEmpty { self.anchor = nil }
    }
}

/// The Swift package omits the per-message encryption flag that core checks for remote deletion.
struct ChatDeletePermission: Decodable {
    let chatId: Int?
    let fromId: Int?
    let showPadlock: Bool?

    static func allowsEveryone(_ ids: [Int], chatId: Int, records: [Int: Self]) -> Bool {
        !ids.isEmpty
            && ids.allSatisfy { id in
                guard let record = records[id] else { return false }
                return record.chatId == chatId && record.fromId == 1 && record.showPadlock == true
            }
    }
}

@MainActor
final class ChatSelectionBar: NSView {
    private let glass = NSGlassEffectView.chatChrome()
    private let count = NSTextField(labelWithString: "")
    private var buttons: [NSButton] = []
    var forward: (() -> Void)?
    var copyMessages: (() -> Void)?
    var delete: (() -> Void)?
    var cancel: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        glass.cornerRadius = 20
        let content = NSView()
        glass.contentView = content
        addSubview(glass)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        count.font = MacTypography.header
        content.addSubview(count)
        for (title, symbol, action) in [
            (String(localized: "Forward"), "arrowshape.turn.up.right", #selector(forwardTapped)),
            (String(localized: "Copy"), "doc.on.doc", #selector(copyTapped)),
            (String(localized: "Delete"), "trash", #selector(deleteTapped)),
            (String(localized: "Cancel"), "xmark", #selector(cancelTapped)),
        ] {
            let button = NSButton(title: title, target: self, action: action)
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.bezelStyle = .accessoryBarAction
            content.addSubview(button)
            buttons.append(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    func show(count value: Int) {
        isHidden = value == 0
        count.stringValue = String(localized: "\(value) selected")
        setAccessibilityLabel(count.stringValue)
        needsLayout = true
        superview?.needsLayout = true
    }

    override func layout() {
        super.layout()
        guard !isHidden, bounds.width > 48, bounds.height > 12 else { return }
        glass.frame = bounds.insetBy(dx: 12, dy: 6)
        let box = glass.bounds.insetBy(dx: 12, dy: 0)
        let label = count.fittingSize
        count.frame = CGRect(x: box.minX, y: floor(box.midY - label.height / 2), width: label.width, height: label.height)
        let gap: CGFloat = 6
        for button in buttons { button.imagePosition = .imageLeading }
        let buttonsWidth = buttons.reduce(gap * CGFloat(buttons.count - 1)) { $0 + $1.fittingSize.width }
        if buttonsWidth > box.width - label.width - 12 {
            for button in buttons { button.imagePosition = .imageOnly }
        }
        var right = box.maxX
        for button in buttons.reversed() {
            let size = button.fittingSize
            right -= size.width
            button.frame = CGRect(x: right, y: floor(box.midY - size.height / 2), width: size.width, height: size.height)
            right -= gap
        }
    }

    @objc private func forwardTapped() { forward?() }
    @objc private func copyTapped() { copyMessages?() }
    @objc private func deleteTapped() { delete?() }
    @objc private func cancelTapped() { cancel?() }
}
