import AppKit
import Chatmail
import Quartz

final class ChatPreviewItem: NSObject, QLPreviewItem {
    let messageId: Int
    let previewItemURL: URL?
    let previewItemTitle: String?
    let isStill: Bool

    init?(_ message: ChatMessage) {
        guard let file = message.file else { return nil }
        messageId = message.id
        isStill = ["Image", "Gif"].contains(message.viewType)
        previewItemURL = URL(fileURLWithPath: file)
        let caption = message.text.isEmpty ? nil : MessageMarkup.preview(message.text)
        // A photo's file name is generated, so the viewer shows its caption instead.
        previewItemTitle = isStill ? caption : message.fileName ?? caption
    }
}

/// Media shown over the whole window on a dark backdrop: a click outside the media, Esc or the close button returns.
@MainActor
final class ChatQuickLookView: NSView {
    private let files: [ChatPreviewItem]
    private var index: Int
    private let still = NSImageView()
    private let content = QLPreviewView(frame: .zero, style: .normal)
    private let title = NSTextField(labelWithString: "")
    private lazy var older = viewerButton("chevron.left", String(localized: "Previous item"), #selector(previous))
    private lazy var newer = viewerButton("chevron.right", String(localized: "Next item"), #selector(next))
    private lazy var close = viewerButton("xmark", String(localized: "Close preview"), #selector(dismiss))
    var onClose: (() -> Void)?

    init(files: [ChatPreviewItem], index: Int) {
        self.files = files
        self.index = index
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        still.imageScaling = .scaleAxesIndependently
        still.animates = true
        title.font = MacTypography.header
        title.textColor = .white
        title.lineBreakMode = .byTruncatingMiddle
        title.alignment = .center
        addSubview(still)
        if let content { content.autostarts = false; addSubview(content) }
        for item in [title, older, newer, close] { addSubview(item) }
        showItem()
    }

    private func viewerButton(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let button = chatButton(symbol, label, target: self, action: action)
        button.symbolConfiguration = .init(pointSize: 22, weight: .medium)
        button.contentTintColor = .white
        return button
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.black.withAlphaComponent(0.92).cgColor }

    /// Room left for the media between the title bar, the side arrows and the caption.
    private var mediaArea: CGRect { CGRect(x: 72, y: 56, width: max(0, bounds.width - 144), height: max(0, bounds.height - 112)) }

    override func layout() {
        super.layout()
        close.frame = CGRect(x: bounds.width - 52, y: 12, width: 40, height: 40)
        older.frame = CGRect(x: 16, y: bounds.midY - 20, width: 40, height: 40)
        newer.frame = CGRect(x: bounds.width - 56, y: bounds.midY - 20, width: 40, height: 40)
        title.frame = CGRect(x: 72, y: bounds.height - 40, width: max(0, bounds.width - 144), height: 22)
        let area = mediaArea
        content?.frame = area
        guard let size = still.image?.size, size.width > 0, size.height > 0 else { return }
        let scale = min(1, area.width / size.width, area.height / size.height)
        let fit = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        still.frame = CGRect(
            x: floor(area.midX - fit.width / 2), y: floor(area.midY - fit.height / 2), width: fit.width, height: fit.height)
    }

    private var mediaFrame: CGRect { still.isHidden ? (content?.frame ?? .zero) : still.frame }

    static func edgeOffset(at point: CGPoint, in area: CGRect) -> Int? {
        guard MediaPreferences.pagesByClick, area.insetBy(dx: 0, dy: min(45, area.height / 4)).contains(point) else { return nil }
        let edge = min(68, area.width / 5)
        if point.x < area.minX + edge { return -1 }
        if point.x > area.maxX - edge { return 1 }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if Self.edgeOffset(at: local, in: mediaArea) != nil { return self }
        return super.hitTest(point)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    // Claimed here so the views below never see the click, and the keyboard stays with the viewer for Esc.
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let offset = Self.edgeOffset(at: point, in: mediaArea) {
            if offset < 0 { previous() } else { next() }
        } else if !mediaFrame.contains(point) {
            dismiss()
        }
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
        title.stringValue = item.previewItemTitle ?? ""
        still.image = item.isStill ? item.previewItemURL.flatMap(NSImage.init(contentsOf:)) : nil
        still.isHidden = still.image == nil
        content?.isHidden = !still.isHidden
        content?.previewItem = still.isHidden ? item : nil
        older.isHidden = index == 0
        newer.isHidden = index >= files.count - 1
        needsLayout = true
    }

    @objc private func previous() { if index > 0 { index -= 1; showItem() } }
    @objc private func next() { if index + 1 < files.count { index += 1; showItem() } }
    @objc private func dismiss() { onClose?() }
    func closePreview() { content?.close(); removeFromSuperview() }
}
