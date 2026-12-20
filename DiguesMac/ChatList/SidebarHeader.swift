import AppKit

/// Top of a sidebar tab: a 50 pt title row (title centred, 30 pt buttons at the trailing edge, an optional back
/// button at the leading edge), then a 30 pt search field 10 from the sides, and a hairline under both.
@MainActor
final class SidebarHeader: NSView {
    static let titleRow: CGFloat = 50
    static let height: CGFloat = 90
    let title = NSTextField(labelWithString: "")
    let search = SidebarSearchField()
    var onFocus: (() -> Void)?
    var isSearching = false {
        didSet { if oldValue != isSearching { updateSearch(animated: false) } }
    }
    private let outline = NSView()
    private let divider = NSBox()
    // NSSearchField no longer centres its placeholder: an idle field shows this centred glass and text instead.
    private let idleIcon = NSImageView()
    private let idleText = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var focused = false
    private let back: NSButton?
    private let trailing: [NSButton]
    override var isFlipped: Bool { true }

    /// Height for the current state: the title row alone when the search field is hidden.
    var preferredHeight: CGFloat { search.isHidden ? Self.titleRow : Self.height }

    init(back: NSButton? = nil, trailing: [NSButton], showsSearch: Bool = true) {
        self.back = back
        self.trailing = trailing
        super.init(frame: .zero)
        title.font = MacTypography.chatListTitle
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        search.sendsSearchStringImmediately = true
        search.sendsWholeSearchString = false
        search.font = MacTypography.chatListPreview
        // An outlined capsule over the card, without the system field's grey fill.
        search.isBezeled = false
        search.drawsBackground = false
        search.focusRingType = .none
        outline.wantsLayer = true
        outline.layer?.cornerRadius = 15
        outline.layer?.borderWidth = 1
        outline.setAccessibilityElement(false)
        (search.cell as? NSSearchFieldCell)?.searchButtonCell = nil
        search.placeholderString = ""
        search.onFocus = { [weak self] in self?.setFocused(true) }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        idleIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        idleIcon.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        idleIcon.contentTintColor = .placeholderTextColor
        idleText.font = MacTypography.chatListPreview
        idleText.textColor = .placeholderTextColor
        spinner.setAccessibilityLabel(String(localized: "Searching"))
        spinner.wantsLayer = true
        for view in [idleIcon, idleText] as [NSView] {
            view.wantsLayer = true
            view.setAccessibilityElement(false)
        }
        for name in [
            NSControl.textDidBeginEditingNotification, NSControl.textDidEndEditingNotification,
            NSControl.textDidChangeNotification,
        ] {
            NotificationCenter.default.addObserver(self, selector: #selector(searchTextChanged(_:)), name: name, object: search)
        }
        divider.boxType = .separator
        divider.wantsLayer = true
        for button in trailing + [back].compactMap({ $0 }) {
            button.isBordered = false
            button.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        }
        for child in [title, outline, search, idleIcon, idleText, spinner, divider] + trailing + [back].compactMap({ $0 }) {
            addSubview(child)
        }
        if !showsSearch {
            search.isHidden = true
            updateSearch(animated: false)
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Placeholder text, shown centred while the field is empty and not being edited.
    var placeholder = "" {
        didSet {
            idleText.stringValue = placeholder
            updateSearch(animated: false)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === outline || hit === idleIcon || hit === idleText || hit === spinner ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        if !search.isHidden, outline.frame.contains(convert(event.locationInWindow, from: nil)) {
            window?.makeFirstResponder(search)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didUpdateNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(checkFocus), name: NSWindow.didUpdateNotification, object: window)
        }
        checkFocus()
    }

    @objc private func checkFocus() {
        setFocused(search.currentEditor() != nil && !search.isHidden)
    }

    private func setFocused(_ value: Bool) {
        guard focused != value else { return }
        focused = value
        updateSearch(animated: true)
        if value { onFocus?() }
    }

    @objc private func searchTextChanged(_ notification: Notification) {
        updateSearch(animated: false)
    }

    private func updateSearch(animated: Bool) {
        outline.isHidden = search.isHidden
        let loading = isSearching && !search.isHidden
        if spinner.isHidden == loading {
            spinner.isHidden = !loading
            if loading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        }
        idleIcon.isHidden = search.isHidden || loading
        idleText.isHidden = search.isHidden || !search.stringValue.isEmpty
        let animate = animated && window != nil && !PowerSaving.reducesMotion
        let alpha: CGFloat = focused && !search.isHidden ? 0 : 1
        if divider.alphaValue != alpha {
            let from = divider.layer?.presentation()?.opacity ?? Float(divider.alphaValue)
            divider.alphaValue = alpha
            if animate {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = from
                fade.toValue = alpha
                fade.duration = 0.2
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                divider.layer?.add(fade, forKey: "focus")
            }
        }
        layoutSearchHint(animated: animate)
    }

    override func layout() {
        super.layout()
        let rtl = isRTL
        var x = bounds.width - 14
        for button in trailing.reversed() where !button.isHidden {
            x -= 30
            button.frame = flipFrameForRTL(CGRect(x: x, y: 10, width: 30, height: 30))
        }
        let trailingInset = bounds.width - x + 4
        var titleLeading = trailingInset
        if let back, !back.isHidden {
            var leading: CGFloat = 10
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window?.standardWindowButton(type), !button.isHiddenOrHasHiddenAncestor else { continue }
                let frame = convert(button.bounds, from: button)
                if frame.intersects(bounds) {
                    let edge = rtl ? bounds.width - frame.minX + 8 : frame.maxX + 8
                    leading = max(leading, edge)
                }
            }
            back.frame = flipFrameForRTL(CGRect(x: leading, y: 10, width: 30, height: 30))
            titleLeading = leading + 30 + 4
        }
        let height = ceil(title.intrinsicContentSize.height)
        title.frame = flipFrameForRTL(
            CGRect(
                x: titleLeading, y: floor((Self.titleRow - height) / 2) - 2,
                width: max(0, bounds.width - titleLeading - trailingInset), height: height))
        outline.frame = CGRect(x: 10, y: Self.titleRow, width: max(0, bounds.width - 20), height: 30)
        // The borderless field editor starts at its frame origin; reserve the glass and centre the editing line itself.
        let line = ceil(MacTypography.chatListPreview.ascender - MacTypography.chatListPreview.descender) + 2
        search.alignment = rtl ? .right : .left
        idleText.alignment = rtl ? .right : .left
        search.frame = flipFrameForRTL(
            CGRect(
                x: outline.frame.minX + 26, y: floor(outline.frame.midY - line / 2),
                width: max(0, outline.frame.width - 32), height: line))
        effectiveAppearance.performAsCurrentDrawingAppearance {
            outline.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        }
        divider.frame = CGRect(x: 0, y: preferredHeight - 1, width: bounds.width, height: 1)
        layoutSearchHint(animated: false)
    }

    private func layoutSearchHint(animated: Bool) {
        guard search.frame.width > 0 else { return }
        let text = idleText.intrinsicContentSize
        let centered = !focused && search.stringValue.isEmpty
        let logicalSearchMinX = outline.frame.minX + 26
        let logicalSearchMaxX = logicalSearchMinX + max(0, outline.frame.width - 32)
        let iconX =
            centered
            ? floor(outline.frame.midX - (20 + text.width) / 2)
            : outline.frame.minX + 7
        let textX = centered ? iconX + 20 : logicalSearchMinX + 2
        let middle = outline.frame.midY
        idleIcon.slideHorizontally(
            to: flipFrameForRTL(CGRect(x: iconX, y: middle - 8, width: 16, height: 16)), duration: animated ? 0.2 : 0)
        spinner.slideHorizontally(
            to: flipFrameForRTL(CGRect(x: iconX + 1, y: middle - 7, width: 14, height: 14)), duration: animated ? 0.2 : 0)
        idleText.slideHorizontally(
            to: flipFrameForRTL(
                CGRect(
                    x: textX, y: floor(middle - text.height / 2),
                    width: min(ceil(text.width), max(0, logicalSearchMaxX - textX - 10)), height: text.height)),
            duration: animated ? 0.2 : 0)
    }
}

extension NSView {
    var isRTL: Bool { userInterfaceLayoutDirection == .rightToLeft }

    func flipFrameForRTL(_ rect: CGRect, in width: CGFloat? = nil) -> CGRect {
        guard isRTL else { return rect }
        let containerWidth = width ?? bounds.width
        return CGRect(x: containerWidth - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    func slideHorizontally(to frame: CGRect, duration: TimeInterval) {
        guard self.frame != frame else { return }
        let from = self.frame.minX + (layer?.presentation()?.affineTransform().tx ?? 0)
        self.frame = frame
        guard duration > 0 else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = from - frame.minX
        slide.toValue = 0
        slide.duration = duration
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(slide, forKey: "horizontalSlide")
    }
}

/// A click can focus an empty search before AppKit sends the first text-editing notification.
final class SidebarSearchField: NSSearchField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
}
