import AppKit

@MainActor
final class ChatPaneView: NSView {
    private let history: ChatHistoryView
    private let composer: ChatComposerView
    private var keyMonitor: Any?
    var arrange: ((ChatPaneView) -> Void)?
    var acceptsFiles: (() -> Bool)?
    let selectionBar = ChatSelectionBar()
    var find: (() -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private let dropOverlay = ChatDropOverlay()

    init(frame: NSRect, history: ChatHistoryView, composer: ChatComposerView) {
        self.history = history
        self.composer = composer
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { nil }

    override func layout() { super.layout(); arrange?(self) }

    func layoutHistory(top: CGFloat, confirmation: ChatConfirmationView) {
        let composerHeight = composer.height(for: bounds.width, paneHeight: bounds.height)
        let height = selectionBar.isHidden ? max(composerHeight, confirmation.height(at: bounds.width)) : 62
        composer.isHidden = composerHeight == 0 || !confirmation.isHidden || !selectionBar.isHidden
        composer.frame = CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
        if composer.isHidden {
            composer.autocomplete.update(nil)
        } else {
            composer.layoutAutocomplete(above: composer.frame, availableTop: top)
        }
        selectionBar.frame = composer.frame
        confirmation.frame = composer.frame
        history.frame = bounds
        history.setInsets(top: top, bottom: height)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        guard window != nil else { return }
        // Both the text system and the table consume bare arrows before they reach the pane's responder chain.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleChatKey(event) == true ? nil : event
        }
    }

    func handleChatKey(_ event: NSEvent) -> Bool {
        if let window, event.window === window, window.firstResponder === composer.editor,
            window.attachedSheet == nil, !composer.isHiddenOrHasHiddenAncestor, composer.editor.handleFormatKey(event)
        {
            return true
        }
        let older = event.specialKey == .upArrow
        let escape = event.keyCode == 53
        guard older || event.specialKey == .downArrow || escape,
            let window, event.window === window, window.attachedSheet == nil, NSApp.modalWindow == nil,
            RunLoop.current.currentMode != .eventTracking, !isHiddenOrHasHiddenAncestor
        else { return false }
        if escape, !selectionBar.isHidden, event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty {
            selectionBar.cancel?()
            return true
        }
        guard !composer.isHiddenOrHasHiddenAncestor, !composer.editor.hasMarkedText() else { return false }
        if escape, composer.hasVoiceSession { return composer.escape() }
        let responder = window.firstResponder
        guard
            responder === composer.editor || responder === self || responder === window
                || (responder as? NSView)?.isDescendant(of: history) == true
        else { return false }
        let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
        if escape { return modifiers.isEmpty && composer.escape() }
        guard composer.editor.string.isEmpty else { return false }
        if modifiers == .command { return composer.stepReply(older: older) }
        guard modifiers.isEmpty else { return false }
        if older, composer.editor.isEditable, composer.buffer?.edit == nil, let message = history.lastVisibleEditableMessage {
            composer.edit(message)
        } else {
            history.scrollLine(older: older)
        }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            event.charactersIgnoringModifiers?.lowercased() == "f", let find
        {
            find()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard acceptsFiles?() == true, composer.canStage else { return [] }
        let urls = ChatAttachmentSource.fileURLs(sender.draggingPasteboard)
        let pixels = sender.draggingPasteboard.availableType(from: [.png, .tiff]) != nil
        guard !urls.isEmpty || pixels else { return [] }
        let mediaCount = urls.count { ChatAttachmentSource.file($0).isMedia }
        if urls.isEmpty || mediaCount == urls.count {
            dropOverlay.content = .media
        } else if mediaCount == 0 {
            dropOverlay.content = .files
        } else {
            dropOverlay.content = .mixed
        }
        dropOverlay.frame = bounds
        dropOverlay.autoresizingMask = [.width, .height]
        addSubview(dropOverlay, positioned: .above, relativeTo: nil)
        return draggingUpdated(sender)
    }

    var canAcceptDrop: Bool { dropOverlay.superview != nil && acceptsFiles?() == true && composer.canStage }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard dropOverlay.superview != nil else { return [] }
        guard composer.canStage else {
            dropOverlay.removeFromSuperview()
            return []
        }
        dropOverlay.show(optionPressed: NSEvent.modifierFlags.contains(.option), accent: composer.accent)
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dropOverlay.removeFromSuperview() }
    override func draggingEnded(_ sender: any NSDraggingInfo) { dropOverlay.removeFromSuperview() }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { dropOverlay.removeFromSuperview() }
        guard canAcceptDrop else { return false }
        let sources = ChatAttachmentSource.read(sender.draggingPasteboard)
        guard !sources.isEmpty else { return false }
        composer.stage(sources, mode: dropOverlay.selectedMode)
        return true
    }

    isolated deinit { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }
}
