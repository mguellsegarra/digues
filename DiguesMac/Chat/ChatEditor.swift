import AppKit

@MainActor
final class ChatEditor: NSTextView {
    var send: (() -> Void)?
    var escape: (() -> Bool)?
    var editLast: (() -> Bool)?
    var importFiles: (([ChatAttachmentSource]) -> Void)?
    private var interpretingMarkedText = false
    private let hint = String(localized: "Write a message…")

    override func keyDown(with event: NSEvent) {
        interpretingMarkedText = hasMarkedText()
        defer { interpretingMarkedText = false }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        guard !hasMarkedText(), !interpretingMarkedText else { super.doCommand(by: selector); return }
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            if modifiers.contains(.shift) || modifiers.contains(.option) {
                insertText("\n", replacementRange: selectedRange())
            } else {
                send?()
            }
        case #selector(cancelOperation(_:)) where escape?() == true: break
        case #selector(moveUp(_:)) where string.isEmpty && editLast?() == true: break
        default: super.doCommand(by: selector)
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.availableType(from: [.fileURL, .png, .tiff]) != nil { return isEditable ? .copy : [] }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if acceptAttachments(from: sender.draggingPasteboard) { return true }
        return super.performDragOperation(sender)
    }

    override func paste(_ sender: Any?) {
        if !acceptAttachments(from: .general) { pasteAsPlainText(sender) }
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
