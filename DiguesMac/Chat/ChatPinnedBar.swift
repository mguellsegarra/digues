import AppKit
import Chatmail

@MainActor
final class ChatPinnedBar: NSButton {
    static let height: CGFloat = 44
    private let glass = NSGlassEffectView.chatChrome()
    private let rule = NSBox()
    private let heading = NSTextField(labelWithString: "")
    private let preview = NSTextField(labelWithString: "")
    private lazy var icon = chatButton(
        "list.bullet", String(localized: "Show All Pinned Messages"), target: self, action: #selector(showList))
    let list = NSPopover()
    private var pins: [ChatMessage] = []
    private var shownId: Int?
    private var transition = 0
    var onJump: ((Int) -> Void)?
    var onUnpin: ((ChatMessage) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        title = ""
        isBordered = false
        target = self
        action = #selector(jump)
        isHidden = true
        alphaValue = 0
        wantsLayer = true
        glass.cornerRadius = Self.height / 2
        let content = FlippedView()
        glass.contentView = content
        addSubview(glass)
        rule.boxType = .custom
        rule.borderWidth = 0
        rule.cornerRadius = 1.25
        heading.font = MacTypography.header
        preview.font = MacTypography.body
        for label in [heading, preview] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
        }
        list.behavior = .transient
        icon.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        for child in [rule, heading, preview, icon] { content.addSubview(child) }
        setAccent(.controlAccentColor)
    }

    required init?(coder: NSCoder) { nil }

    // A button's accessibility element hides its subviews; expose the list button next to the bar's own action.
    override func accessibilityChildren() -> [Any]? { [icon] }

    func setAccent(_ color: NSColor) {
        heading.textColor = color
        rule.fillColor = color
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        rule.frame = CGRect(x: 18, y: (bounds.height - 30) / 2, width: 2.5, height: 30)
        icon.frame = CGRect(x: bounds.width - 40, y: (bounds.height - 28) / 2, width: 28, height: 28)
        let x = rule.frame.maxX + 10, width = max(0, icon.frame.minX - 10 - x)
        let first = ceil(heading.intrinsicContentSize.height), second = ceil(preview.intrinsicContentSize.height)
        let y = floor((bounds.height - first - second) / 2)
        heading.frame = CGRect(x: x, y: y, width: width, height: first)
        preview.frame = CGRect(x: x, y: y + first, width: width, height: second)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !pins.isEmpty, let hit = super.hitTest(point) else { return nil }
        return hit === icon ? icon : self
    }

    func show(_ messages: [ChatMessage]) {
        let wasEmpty = pins.isEmpty
        if messages.last?.id != pins.last?.id { shownId = nil }
        pins = messages
        updateText()
        if list.isShown { pins.isEmpty ? list.performClose(nil) : fillList() }
        guard pins.isEmpty != wasEmpty else { return }
        let visible = !pins.isEmpty
        transition += 1
        setAccessibilityHidden(!visible)
        isHidden = false
        guard window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = visible ? 1 : 0
            isHidden = !visible
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak self, transition] in
            Task { @MainActor in
                guard !visible, let self, self.transition == transition else { return }
                self.isHidden = true
            }
        }
    }

    private var shownIndex: Int? { PinnedCycle.shown(shownId, in: pins.map(\.id)) }

    private func updateText() {
        guard let index = shownIndex else { return }
        let number = index + 1, count = pins.count
        let summary = pins[index].pinnedSummary
        heading.stringValue = count > 1 ? String(localized: "Pinned Message #\(number)") : String(localized: "Pinned Message")
        preview.stringValue = summary
        setAccessibilityLabel(
            count > 1
                ? String(localized: "Pinned message \(number) of \(count): \(summary)")
                : String(localized: "Pinned message: \(summary)"))
        toolTip =
            count > 1
            ? String(localized: "Shows the message and moves to the previous pin") : String(localized: "Show message in chat")
        needsLayout = true
    }

    @objc private func jump() {
        guard let index = shownIndex else { return }
        let id = pins[index].id
        shownId = PinnedCycle.previous(index).map { pins[$0].id }
        updateText()
        onJump?(id)
    }

    @objc func showList() {
        guard !pins.isEmpty, window != nil else { return }
        fillList()
        if !list.isShown { list.show(relativeTo: icon.bounds, of: icon, preferredEdge: .minY) }
    }

    /// Newest first, like the bar; a row jumps to its message, its pin button unpins it.
    private func fillList() {
        let width: CGFloat = 320, height = CGFloat(pins.count) * PinnedListRow.height
        let document = FlippedView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        for (index, message) in pins.reversed().enumerated() {
            let row = PinnedListRow(message) { [weak self] in
                self?.list.performClose(nil)
                self?.onJump?(message.id)
            } unpin: { [weak self] in
                self?.onUnpin?(message)
            }
            row.frame = CGRect(x: 0, y: CGFloat(index) * PinnedListRow.height, width: width, height: PinnedListRow.height)
            document.addSubview(row)
        }
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        let controller = NSViewController()
        controller.view = scroll
        controller.preferredContentSize = CGSize(width: width, height: min(height, 6 * PinnedListRow.height) + 8)
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        list.contentViewController = controller
    }
}

@MainActor
private final class PinnedListRow: NSButton {
    static let height: CGFloat = 48
    private let sender = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private let open: () -> Void
    private let unpin: () -> Void
    private lazy var unpinButton = chatButton(
        "pin.slash", String(localized: "Unpin"), target: self, action: #selector(unpinTapped))

    init(_ message: ChatMessage, open: @escaping () -> Void, unpin: @escaping () -> Void) {
        self.open = open
        self.unpin = unpin
        super.init(frame: .zero)
        title = ""
        isBordered = false
        target = self
        action = #selector(openTapped)
        sender.stringValue = message.overrideSenderName ?? message.sender.displayName
        sender.font = MacTypography.chatListDate
        sender.textColor = .secondaryLabelColor
        summary.stringValue = message.pinnedSummary
        summary.font = MacTypography.body
        for label in [sender, summary] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            addSubview(label)
        }
        unpinButton.contentTintColor = .secondaryLabelColor
        addSubview(unpinButton)
        setAccessibilityLabel("\(sender.stringValue): \(summary.stringValue)")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        unpinButton.frame = CGRect(x: bounds.width - 40, y: (bounds.height - 28) / 2, width: 28, height: 28)
        let width = max(0, unpinButton.frame.minX - 8 - 14)
        let first = ceil(sender.intrinsicContentSize.height), second = ceil(summary.intrinsicContentSize.height)
        let y = floor((bounds.height - first - second) / 2)
        sender.frame = CGRect(x: 14, y: y, width: width, height: first)
        summary.frame = CGRect(x: 14, y: y + first, width: width, height: second)
    }

    @objc private func openTapped() { open() }
    @objc private func unpinTapped() { unpin() }
}
