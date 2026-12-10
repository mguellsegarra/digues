import AppKit

@MainActor
final class ChatMessageMenuView: NSView {
    var accent = SidebarColors.initial.accent
    private let actions = MessageMenuSurface(radius: 14)
    private let pill = MessageMenuSurface(radius: 22)
    private let stamp: NSTextField
    private let rows: [[MessageMenuButton]]
    private let dividers: [NSBox]
    private var quick: [MessageMenuButton] = []
    private let reactions: MessageMenuReactions?
    private let react: (String?) -> Void
    private var picker: MacReactionPicker?
    private var anchor = CGPoint.zero
    private weak var previousResponder: NSResponder?
    private weak var current: MessageMenuButton? {
        didSet {
            oldValue?.isCurrent = false
            current?.isCurrent = true
        }
    }
    private var closing = false
    private var monitor: Any?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(stamp: String, groups: [[MessageMenuAction]], reactions: MessageMenuReactions?, react: @escaping (String?) -> Void) {
        self.stamp = NSTextField(labelWithString: stamp)
        self.reactions = reactions
        self.react = react
        rows = groups.map { group in group.map { MessageMenuButton($0.title, symbol: $0.symbol, row: true, key: $0.key) } }
        dividers = groups.map { _ in NSBox() }
        super.init(frame: .zero)
        self.stamp.font = MacTypography.chatListDate
        self.stamp.textColor = .secondaryLabelColor
        actions.addSubview(self.stamp)
        addSubview(actions)
        for divider in dividers {
            divider.boxType = .separator
            actions.addSubview(divider)
        }
        for (group, commands) in zip(rows, groups) {
            for (button, command) in zip(group, commands) {
                actions.addSubview(button)
                button.invoke = { [weak self] in self?.choose(command.perform) }
                track(button)
            }
        }
        if let reactions {
            addSubview(pill)
            for emoji in reactions.quick {
                let button = MessageMenuButton(emoji)
                button.isMarked = reactions.isOwn(emoji)
                button.setAccessibilityValue(button.isMarked ? 1 : 0)
                button.invoke = { [weak self] in self?.chooseReaction(emoji) }
                quick.append(button)
            }
            let more = MessageMenuButton(String(localized: "More reactions"), symbol: "chevron.down")
            more.invoke = { [weak self] in self?.expand() }
            quick.append(more)
            for button in quick {
                pill.addSubview(button)
                track(button)
            }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { nil }

    private func track(_ button: MessageMenuButton) {
        button.onHover = { [weak self] in self?.current = $0 }
    }

    func present(in host: NSView, at pointInWindow: CGPoint) {
        guard let window = host.window else { return }
        previousResponder = window.firstResponder
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        anchor = convert(pointInWindow, from: nil)
        needsLayout = true
        layoutSubtreeIfNeeded()
        let row = previousResponder as? ChatRowView
        row?.preservesMenuSelection = true
        window.makeFirstResponder(self)
        row?.preservesMenuSelection = false
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowResigned), name: NSWindow.didResignKeyNotification,
            object: window)
        // The field editor and the app's Edit menu both get key equivalents before the responder chain.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            guard let self, !closing, let window = self.window else { return event }
            if event.type != .keyDown {
                if event.window !== window || !bounds.contains(convert(event.locationInWindow, from: nil)) { dismiss() }
                return event
            }
            return event.window === window && handleKey(event) ? nil : event
        }
        animate(opening: true)
    }

    override func layout() {
        super.layout()
        let visible = window.map { convert($0.contentLayoutRect, from: nil).intersection(bounds) } ?? bounds
        let available = visible.insetBy(dx: 8, dy: 8)
        let buttonWidth: CGFloat = 36
        let barWidth = CGFloat(quick.count) * buttonWidth + 8
        let width = min(
            available.width, max(198, ceil(max(rows.joined().map(\.rowWidth).max() ?? 0, stamp.fittingSize.width + 28))))
        var y: CGFloat = 8
        stamp.frame = CGRect(x: 14, y: y, width: width - 28, height: 18)
        y += 22
        for (divider, group) in zip(dividers, rows) {
            divider.frame = CGRect(x: 12, y: y + 3, width: width - 24, height: 1)
            y += 8
            for button in group {
                button.frame = CGRect(x: 6, y: y, width: width - 12, height: 28)
                y += 28
            }
        }
        let cardHeight = y + 6
        let barHeight: CGFloat = quick.isEmpty ? 0 : 52
        let surfaceWidth = picker == nil ? max(width, quick.isEmpty ? 0 : barWidth) : MacReactionPicker.width
        let height = picker == nil ? cardHeight + barHeight : min(available.height, 330)
        let x = max(available.minX, min(anchor.x, available.maxX - surfaceWidth))
        let top = max(available.minY, min(anchor.y - barHeight, available.maxY - height))
        if let picker {
            pill.frame = CGRect(x: x, y: top, width: surfaceWidth, height: height)
            picker.frame = pill.bounds.insetBy(dx: 8, dy: 8)
        } else {
            pill.frame = CGRect(x: x, y: top, width: barWidth, height: 44)
            for (index, button) in quick.enumerated() {
                button.frame = CGRect(x: 4 + CGFloat(index) * buttonWidth, y: 4, width: buttonWidth, height: 36)
            }
            actions.frame = CGRect(x: x, y: top + barHeight, width: width, height: cardHeight)
        }
    }

    private func expand() {
        guard picker == nil, !closing, let reactions else { return }
        current = nil
        let picker = MacReactionPicker(reactions: reactions) { [weak self] in self?.chooseReaction($0) }
        self.picker = picker
        for button in quick { button.isHidden = true }
        actions.isHidden = true
        pill.addSubview(picker)
        needsLayout = true
        layoutSubtreeIfNeeded()
        picker.focusSearch()
        animate(opening: true)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard !closing else { return true }
        if event.keyCode == 53 { dismiss(); return true }
        if let picker { return picker.handleKey(event) }
        let buttons = rows.flatMap { $0 }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command {
            guard let key = event.charactersIgnoringModifiers?.lowercased(),
                let button = buttons.first(where: { $0.keyEquivalent == key })
            else { return false }
            button.invoke?()
            return true
        }
        guard modifiers.isEmpty else { return false }
        let actionIndex = current.flatMap { buttons.firstIndex(of: $0) }
        let reactionIndex = current.flatMap { quick.firstIndex(of: $0) }
        switch event.keyCode {
        case 36, 76:
            (current ?? buttons.first)?.invoke?()
        case 125:
            current = actionIndex.flatMap { $0 + 1 < buttons.count ? buttons[$0 + 1] : quick.first } ?? buttons.first
        case 126:
            if let actionIndex {
                current = actionIndex > 0 ? buttons[actionIndex - 1] : quick.first ?? buttons.last
            } else {
                current = reactionIndex == nil ? quick.first ?? buttons.last : buttons.last
            }
        case 123, 124:
            guard !quick.isEmpty else { return true }
            let step = event.keyCode == 123 ? -1 : 1
            let start = reactionIndex ?? (step == 1 ? -1 : 0)
            current = quick[(start + step + quick.count) % quick.count]
        default: return false
        }
        return true
    }

    private func chooseReaction(_ emoji: String) {
        choose { react(reactions?.isOwn(emoji) == true ? nil : emoji) }
    }

    private func choose(_ action: () -> Void) {
        guard !closing else { return }
        dismiss()
        action()
    }

    override func mouseDown(with event: NSEvent) { dismiss() }
    override func rightMouseDown(with event: NSEvent) { dismiss() }
    override func otherMouseDown(with event: NSEvent) { dismiss() }
    @objc private func windowResigned() { dismiss(animated: false) }

    func dismiss(animated: Bool = true) {
        guard !closing else {
            if !animated { removeFromSuperview() }
            return
        }
        closing = true
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        NotificationCenter.default.removeObserver(self)
        window?.makeFirstResponder(previousResponder)
        if animated { animate(opening: false) } else { removeFromSuperview() }
    }

    private func animate(opening: Bool) {
        let duration = opening ? 0.42 : 0.2
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for surface in [actions, pill] where !surface.isHidden && surface.superview != nil {
            if !reduceMotion {
                let scale: CABasicAnimation
                if opening {
                    scale = CASpringAnimation(perceptualDuration: duration, bounce: 0.12)
                    scale.keyPath = "transform.scale"
                } else {
                    scale = CABasicAnimation(keyPath: "transform.scale")
                }
                scale.fromValue = opening ? 0.94 : surface.layer?.presentation()?.value(forKeyPath: "transform.scale") ?? 1
                scale.toValue = opening ? 1 : 0.94
                scale.duration = duration
                scale.fillMode = .forwards
                scale.isRemovedOnCompletion = opening
                surface.layer?.add(scale, forKey: "menuScale")
            }
            if opening { surface.alphaValue = 0 }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            for surface in [actions, pill] { surface.animator().alphaValue = opening ? 1 : 0 }
        } completionHandler: { [weak self] in
            if !opening { Task { @MainActor in self?.removeFromSuperview() } }
        }
    }

    isolated deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
}
