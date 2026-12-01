import AppKit
import Chatmail
import Quartz

final class ChatPreviewItem: NSObject, QLPreviewItem {
    let messageId: Int
    let previewItemURL: URL?
    let previewItemTitle: String?

    init?(_ message: ChatMessage) {
        guard let file = message.file else { return nil }
        messageId = message.id
        previewItemURL = URL(fileURLWithPath: file)
        previewItemTitle = message.fileName ?? (message.text.isEmpty ? nil : MessageMarkup.preview(message.text))
    }
}

/// A window outside the main responder chain can still host the system's Quick Look preview.
@MainActor
final class ChatQuickLookView: NSView {
    private let files: [ChatPreviewItem]
    private var index: Int
    private let content = QLPreviewView(frame: .zero, style: .normal)
    private let title = NSTextField(labelWithString: "")
    private lazy var older = chatButton(
        "chevron.left", String(localized: "Previous item"), target: self, action: #selector(previous))
    private lazy var newer = chatButton("chevron.right", String(localized: "Next item"), target: self, action: #selector(next))
    private lazy var close = chatButton("xmark", String(localized: "Close preview"), target: self, action: #selector(dismiss))
    var onClose: (() -> Void)?

    init(files: [ChatPreviewItem], index: Int) {
        self.files = files
        self.index = index
        super.init(frame: .zero)
        wantsLayer = true
        title.font = MacTypography.header
        title.lineBreakMode = .byTruncatingMiddle
        title.alignment = .center
        if let content { content.autostarts = false; addSubview(content) }
        for item in [title, older, newer, close] { addSubview(item) }
        showItem()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }

    override func layout() {
        super.layout()
        let bar: CGFloat = 40
        close.frame = CGRect(x: 4, y: 4, width: 32, height: 32)
        older.frame = CGRect(x: bounds.width - 68, y: 4, width: 30, height: 32)
        newer.frame = CGRect(x: bounds.width - 36, y: 4, width: 30, height: 32)
        title.frame = CGRect(x: 70, y: 11, width: max(0, bounds.width - 140), height: 20)
        content?.frame = CGRect(x: 0, y: bar, width: bounds.width, height: max(0, bounds.height - bar))
    }

    static func edgeOffset(at point: CGPoint, in area: CGRect) -> Int? {
        guard MediaPreferences.pagesByClick, area.insetBy(dx: 0, dy: min(45, area.height / 4)).contains(point) else { return nil }
        let edge = min(68, area.width / 5)
        if point.x < area.minX + edge { return -1 }
        if point.x > area.maxX - edge { return 1 }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if let content, Self.edgeOffset(at: local, in: content.frame) != nil { return self }
        return super.hitTest(point)
    }

    override func mouseUp(with event: NSEvent) {
        guard let content, let offset = Self.edgeOffset(at: convert(event.locationInWindow, from: nil), in: content.frame) else {
            super.mouseUp(with: event)
            return
        }
        if offset < 0 { previous() } else { next() }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: previous()
        case 124: next()
        case 49, 53: dismiss()
        default: super.keyDown(with: event)
        }
    }

    private func showItem() {
        guard files.indices.contains(index) else { return }
        let item = files[index]
        title.stringValue = item.previewItemTitle ?? item.previewItemURL?.lastPathComponent ?? ""
        content?.previewItem = item
        older.isEnabled = index > 0
        newer.isEnabled = index < files.count - 1
    }

    @objc private func previous() { if index > 0 { index -= 1; showItem() } }
    @objc private func next() { if index + 1 < files.count { index += 1; showItem() } }
    @objc private func dismiss() { onClose?() }
    func closePreview() { content?.close(); removeFromSuperview() }
}
