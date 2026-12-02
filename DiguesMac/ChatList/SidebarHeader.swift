import AppKit

/// Top of a sidebar tab: a 50 pt title row (title centred, 30 pt buttons at the trailing edge, an optional back
/// button at the leading edge), then a 30 pt search field 10 from the sides, and a hairline under both.
@MainActor
final class SidebarHeader: NSView {
    static let titleRow: CGFloat = 50
    static let height: CGFloat = 90
    let title = NSTextField(labelWithString: "")
    let search = NSSearchField()
    private let divider = NSBox()
    // NSSearchField no longer centres its placeholder: an idle field shows this centred glass and text instead.
    private let idleIcon = NSImageView()
    private let idleText = NSTextField(labelWithString: "")
    private var searchIcon: NSButtonCell?
    private let back: NSButton?
    private let trailing: [NSButton]
    override var isFlipped: Bool { true }

    /// Height for the current state: the title row alone when the search field is hidden.
    var preferredHeight: CGFloat { search.isHidden ? Self.titleRow : Self.height }

    init(back: NSButton? = nil, trailing: [NSButton]) {
        self.back = back
        self.trailing = trailing
        super.init(frame: .zero)
        title.font = MacTypography.chatListTitle
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        search.sendsSearchStringImmediately = true
        search.sendsWholeSearchString = false
        search.controlSize = .large
        // An outlined capsule over the card, without the system field's grey fill.
        search.isBezeled = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.wantsLayer = true
        search.layer?.borderWidth = 1
        searchIcon = (search.cell as? NSSearchFieldCell)?.searchButtonCell
        idleIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        idleIcon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        idleIcon.contentTintColor = .placeholderTextColor
        idleText.font = MacTypography.chatListPreview
        idleText.textColor = .placeholderTextColor
        for view in [idleIcon, idleText] { view.setAccessibilityElement(false) }
        for name in [
            NSControl.textDidBeginEditingNotification, NSControl.textDidEndEditingNotification,
            NSControl.textDidChangeNotification,
        ] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateIdle), name: name, object: search)
        }
        divider.boxType = .separator
        for button in trailing + [back].compactMap({ $0 }) {
            button.isBordered = false
            button.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        }
        for child in [title, search, idleIcon, idleText, divider] + trailing + [back].compactMap({ $0 }) { addSubview(child) }
    }

    required init?(coder: NSCoder) { nil }

    /// Placeholder text, shown centred while the field is empty and not being edited.
    var placeholder = "" {
        didSet {
            idleText.stringValue = placeholder
            search.placeholderString = placeholder
            updateIdle()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === idleIcon || hit === idleText ? search : hit
    }

    @objc private func updateIdle() {
        let idle = !search.isHidden && search.stringValue.isEmpty && search.currentEditor() == nil
        idleIcon.isHidden = !idle
        idleText.isHidden = !idle
        (search.cell as? NSSearchFieldCell)?.searchButtonCell = idle ? nil : searchIcon
        search.placeholderString = idle ? "" : placeholder
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var x = bounds.width - 14
        for button in trailing.reversed() where !button.isHidden {
            x -= 30
            button.frame = CGRect(x: x, y: 10, width: 30, height: 30)
        }
        back?.frame = CGRect(x: 10, y: 10, width: 30, height: 30)
        let side = max(bounds.width - x, back?.isHidden == false ? 40 : 0) + 4
        let height = ceil(title.intrinsicContentSize.height)
        title.frame = CGRect(
            x: side, y: floor((Self.titleRow - height) / 2) - 2, width: max(0, bounds.width - 2 * side), height: height)
        search.frame = CGRect(x: 10, y: Self.titleRow, width: bounds.width - 20, height: 30)
        search.layer?.cornerRadius = search.frame.height / 2
        effectiveAppearance.performAsCurrentDrawingAppearance {
            search.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        }
        divider.frame = CGRect(x: 0, y: preferredHeight - 1, width: bounds.width, height: 1)
        let text = idleText.intrinsicContentSize
        let iconWidth: CGFloat = 16
        let start = floor(search.frame.midX - (iconWidth + 4 + text.width) / 2)
        idleIcon.frame = CGRect(x: start, y: search.frame.midY - 8, width: iconWidth, height: 16)
        idleText.frame = CGRect(
            x: start + iconWidth + 4, y: floor(search.frame.midY - text.height / 2), width: ceil(text.width), height: text.height)
    }
}
