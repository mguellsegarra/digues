import AppKit

@MainActor
final class ChatEditor: NSTextView {
    var complete: ((Selector) -> Bool)?
    var send: (() -> Void)?
    var escape: (() -> Bool)?
    var importFiles: (([ChatAttachmentSource]) -> Void)?
    var pasteboard = NSPasteboard.general
    private var interpretingMarkedText = false
    private let hint = String(localized: "Write a message…")

    override func menu(for event: NSEvent) -> NSMenu? {
        let standard = super.menu(for: event)
        guard isEditable else { return standard }
        let menu = standard?.copy() as? NSMenu ?? NSMenu()
        if let command = dictationCommand, !menu.items.contains(where: { $0.action == command.action }) {
            menu.addItem(.separator())
            let item = menu.addItem(withTitle: command.title, action: #selector(dictate), keyEquivalent: "")
            item.target = self
        }
        guard canFormat else { return menu }
        let format = formatMenu()
        let item = NSMenuItem(title: format.title, action: nil, keyEquivalent: "")
        item.submenu = format
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    // AppKit inserts its localized dictation command in Edit when the system supports it.
    private var dictationCommand: NSMenuItem? {
        NSApp.mainMenu?.item(withTitle: String(localized: "Edit"))?.submenu?.items.first {
            $0.action.map(NSStringFromSelector)?.localizedCaseInsensitiveContains("dictation") == true
        }
    }

    @objc private func dictate() {
        guard isEditable, window?.makeFirstResponder(self) == true, let item = dictationCommand, let menu = item.menu else {
            return
        }
        menu.update()
        let index = menu.index(of: item)
        if item.isEnabled, index >= 0 { menu.performActionForItem(at: index) }
    }

    override func keyDown(with event: NSEvent) {
        interpretingMarkedText = hasMarkedText()
        defer { interpretingMarkedText = false }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        guard !hasMarkedText(), !interpretingMarkedText else { super.doCommand(by: selector); return }
        let modifiers = NSApp.currentEvent?.modifierFlags.intersection([.shift, .option, .control, .command]) ?? []
        if modifiers.isEmpty, complete?(selector) == true { return }
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
            if modifiers.contains(.shift) || modifiers.contains(.option) {
                insertText("\n", replacementRange: selectedRange())
            } else {
                send?()
            }
        case #selector(cancelOperation(_:)) where escape?() == true: break
        default: super.doCommand(by: selector)
        }
    }

    private var enclosingPane: ChatPaneView? {
        sequence(first: self as NSView, next: { $0.superview }).first { $0 is ChatPaneView } as? ChatPaneView
    }

    private func attachmentDestination(_ sender: any NSDraggingInfo) -> ChatPaneView? {
        guard sender.draggingPasteboard.availableType(from: [.fileURL, .png, .tiff]) != nil else { return nil }
        return enclosingPane
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        attachmentDestination(sender)?.draggingEntered(sender) ?? super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        attachmentDestination(sender)?.draggingUpdated(sender) ?? super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if let sender {
            if let pane = attachmentDestination(sender) {
                pane.draggingExited(sender)
            } else {
                super.draggingExited(sender)
            }
        } else {
            enclosingPane?.draggingExited(nil)
            super.draggingExited(nil)
        }
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        if let pane = attachmentDestination(sender) {
            pane.draggingEnded(sender)
        } else {
            super.draggingEnded(sender)
        }
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if let pane = attachmentDestination(sender) { return pane.canAcceptDrop }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        attachmentDestination(sender)?.performDragOperation(sender) ?? super.performDragOperation(sender)
    }

    override func paste(_ sender: Any?) {
        if !acceptAttachments(from: pasteboard) { pasteAsPlainText(sender) }
    }

    // A plain-text view disables Paste when the pasteboard holds only an image or a file.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(formatSelection(_:)) { return canFormat }
        if item.action == #selector(paste(_:)), isEditable, importFiles != nil,
            pasteboard.availableType(from: [.fileURL, .png, .tiff]) != nil
        {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        guard isEditable, UserDefaults.standard.bool(forKey: PastedLinkCleaner.preferenceKey),
            let text = pasteboard.string(forType: .string) ?? pasteboard.string(forType: .URL)
        else { return super.pasteAsPlainText(sender) }
        let cleaned = PastedLinkCleaner.clean(text, filter: TrackingFilterStore.shared.filter)
        if cleaned == text { return super.pasteAsPlainText(sender) }
        insertText(cleaned, replacementRange: selectedRange())
    }

    func acceptAttachments(from pasteboard: NSPasteboard) -> Bool {
        guard isEditable, let importFiles else { return false }
        let sources = ChatAttachmentSource.read(pasteboard)
        guard !sources.isEmpty else { return false }
        importFiles(sources)
        return true
    }

    // Typing redraws only the changed glyphs; the hint needs the whole line once the field empties.
    override func didChangeText() {
        super.didChangeText()
        if string.isEmpty { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText() else { return }
        (hint as NSString).draw(
            at: CGPoint(
                x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
                y: textContainerInset.height),
            withAttributes: [.font: font ?? MacTypography.body, .foregroundColor: NSColor.placeholderTextColor])
    }
}
