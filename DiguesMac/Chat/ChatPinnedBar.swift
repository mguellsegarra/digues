import AppKit
import Chatmail

@MainActor
final class ChatPinnedBar: NSButton {
    static let height: CGFloat = 44
    private let glass = NSGlassEffectView.chatChrome()
    private let rule = NSBox()
    private let heading = NSTextField(labelWithString: "")
    private let preview = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var pins: [ChatMessage] = []
    private var shownId: Int?
    private var transition = 0
    var onJump: ((Int) -> Void)?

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
        icon.image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        for child in [rule, heading, preview, icon] { content.addSubview(child) }
        setAccent(.controlAccentColor)
    }

    required init?(coder: NSCoder) { nil }

    func setAccent(_ color: NSColor) {
        heading.textColor = color
        rule.fillColor = color
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        rule.frame = CGRect(x: 18, y: (bounds.height - 30) / 2, width: 2.5, height: 30)
        icon.frame = CGRect(x: bounds.width - 36, y: (bounds.height - 20) / 2, width: 20, height: 20)
        let x = rule.frame.maxX + 10, width = max(0, icon.frame.minX - 10 - x)
        let first = ceil(heading.intrinsicContentSize.height), second = ceil(preview.intrinsicContentSize.height)
        let y = floor((bounds.height - first - second) / 2)
        heading.frame = CGRect(x: x, y: y, width: width, height: first)
        preview.frame = CGRect(x: x, y: y + first, width: width, height: second)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        !pins.isEmpty && super.hitTest(point) != nil ? self : nil
    }

    func show(_ messages: [ChatMessage]) {
        let wasEmpty = pins.isEmpty
        if messages.last?.id != pins.last?.id { shownId = nil }
        pins = messages
        updateText()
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
}
