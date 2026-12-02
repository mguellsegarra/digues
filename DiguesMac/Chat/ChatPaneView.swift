import AppKit

@MainActor
final class ChatPaneView: NSView {
    var arrange: ((CGRect) -> Void)?
    var drop: (([ChatAttachmentSource]) -> Void)?
    var acceptsFiles: (() -> Bool)?
    var find: (() -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var dragging = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { nil }

    override func layout() { super.layout(); arrange?(bounds) }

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
        dragging = acceptsFiles?() == true
        return dragging ? .copy : []
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dragging = false }
    override func draggingEnded(_ sender: any NSDraggingInfo) { dragging = false }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { dragging = false }
        guard acceptsFiles?() == true else { return false }
        let sources = ChatAttachmentSource.read(sender.draggingPasteboard)
        guard !sources.isEmpty else { return false }
        drop?(sources)
        return true
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = dragging ? 2 : 0
    }

    override var wantsUpdateLayer: Bool { true }
}
