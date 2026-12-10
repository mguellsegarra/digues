import AppKit

struct MessageMenuAction {
    let title: String
    let symbol: String
    let key: String
    let perform: @MainActor () -> Void
}

/// The shadow sits outside the rounded fill so the menu and the reaction bar float independently.
@MainActor
final class MessageMenuSurface: NSView {
    override var isFlipped: Bool { true }

    static let menuRadius: CGFloat = 14

    init(radius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.23
        layer?.shadowRadius = 9
        layer?.shadowOffset = CGSize(width: 0, height: -3)
    }

    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let fill = NSColor.controlBackgroundColor
        layer?.backgroundColor = (fill.blended(withFraction: 0.08, of: .white) ?? fill).cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
    }
}

@MainActor
final class MessageMenuButton: NSButton {
    override var title: String { didSet { caption.stringValue = title } }
    var isCurrent = false { didSet { needsDisplay = true } }
    var isMarked = false { didSet { needsDisplay = true } }
    var onHover: ((MessageMenuButton?) -> Void)?
    var invoke: (() -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    private var hoverArea: NSTrackingArea?
    private let caption = NSTextField(labelWithString: "")
    private let glyph = NSImageView()
    private let shortcut = NSTextField(labelWithString: "")
    private let row: Bool

    init(_ title: String, symbol: String? = nil, row: Bool = false, key: String = "") {
        self.row = row
        super.init(frame: .zero)
        isBordered = false
        self.title = title
        setAccessibilityLabel(title)
        caption.stringValue = title
        caption.font = row ? MacTypography.body : .systemFont(ofSize: 22)
        caption.lineBreakMode = .byTruncatingTail
        caption.alignment = row ? .left : .center
        caption.isHidden = !row && symbol != nil
        let color: NSColor = symbol == "trash" ? .systemRed : .labelColor
        caption.textColor = color
        if let symbol {
            glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            glyph.symbolConfiguration = .init(pointSize: row ? 14 : 12, weight: row ? .regular : .semibold)
            glyph.contentTintColor = color
        }
        keyEquivalent = key
        keyEquivalentModifierMask = .command
        shortcut.stringValue = key.isEmpty ? "" : "⌘" + key.uppercased()
        shortcut.textColor = .secondaryLabelColor
        shortcut.font = MacTypography.chatListDate
        shortcut.alignment = .right
        for child in [glyph, caption, shortcut] {
            child.setAccessibilityElement(false)
            addSubview(child)
        }
        target = self
        action = #selector(activate)
    }

    required init?(coder: NSCoder) { nil }

    var rowWidth: CGFloat { caption.fittingSize.width + shortcut.fittingSize.width + 66 }

    override func layout() {
        super.layout()
        if row {
            glyph.frame = CGRect(x: 8, y: 0, width: 20, height: bounds.height)
            let keyWidth = ceil(shortcut.fittingSize.width)
            place(shortcut, x: bounds.width - 8 - keyWidth, width: keyWidth)
            place(caption, x: 36, width: bounds.width - 52 - keyWidth)
        } else {
            glyph.frame = bounds
            place(caption, x: 0, width: bounds.width)
        }
    }

    private func place(_ label: NSTextField, x: CGFloat, width: CGFloat) {
        let height = ceil(label.fittingSize.height)
        label.frame = CGRect(x: x, y: floor((bounds.height - height) / 2), width: max(0, width), height: height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func draw(_ dirtyRect: NSRect) {
        let focused = isCurrent || (onHover == nil && hovering)
        guard isHighlighted || focused || isMarked else { return }
        let menu = sequence(first: self as NSView, next: { $0.superview }).compactMap { $0 as? ChatMessageMenuView }.first
        let color = menu?.accent ?? SidebarColors.initial.accent
        color.withAlphaComponent(isHighlighted ? 0.32 : 0.18).setFill()
        let radius = row ? 7 : bounds.height / 2
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
            owner: self, userInfo: nil)
        hoverArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; onHover?(self) }
    override func mouseExited(with event: NSEvent) { hovering = false; onHover?(nil) }
    @objc private func activate() { invoke?() }
}
