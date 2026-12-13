import AppKit
import Chatmail

@MainActor
final class ChatComposerAccessoryView: NSView {
    private static let headerFont = MacTypography.chatHeaderTitle
    private static let bodyFont = MacTypography.body
    private static let thumbnail: CGFloat = 30
    static let height: CGFloat = {
        let lines = NSLayoutManager()
        return max(38, ceil(lines.defaultLineHeight(for: headerFont)) + ceil(lines.defaultLineHeight(for: bodyFont)) + 4)
    }()
    private let bar = NSView()
    private let header = NSTextField(labelWithString: "")
    private let body = NSTextField(labelWithString: "")
    private let thumb = NSView()
    private let imageLayer = CALayer()
    private let placeholder = NSImageView()
    private lazy var jump = NSButton(title: "", target: self, action: #selector(openMessage))
    private lazy var dismiss = chatButton("xmark", String(localized: "Cancel reply"), target: self, action: #selector(close))
    private var loading: Task<Void, Never>?
    private var path: String?
    private var message: ChatMessage?
    private var editing = false
    private var fragment: String?
    var onDismiss: (() -> Void)?
    var onOpen: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 1
        header.font = Self.headerFont
        body.font = Self.bodyFont
        body.textColor = .labelColor
        for label in [header, body] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.setAccessibilityElement(false)
        }
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 2
        thumb.layer?.masksToBounds = true
        imageLayer.frame = CGRect(x: 0, y: 0, width: Self.thumbnail, height: Self.thumbnail)
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.actions = ["contents": NSNull()]
        thumb.layer?.addSublayer(imageLayer)
        thumb.isHidden = true
        placeholder.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        placeholder.contentTintColor = .secondaryLabelColor
        placeholder.setAccessibilityElement(false)
        thumb.addSubview(placeholder)
        jump.isBordered = false
        jump.isTransparent = true
        let showMessage = String(localized: "Show message in chat")
        jump.toolTip = showMessage
        jump.setAccessibilityLabel(showMessage)
        dismiss.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        dismiss.contentTintColor = .secondaryLabelColor
        for child in [bar, thumb, header, body, jump, dismiss] { addSubview(child) }
    }

    required init?(coder: NSCoder) { nil }

    func show(_ message: ChatMessage, editing: Bool, accent: NSColor, fragment: String? = nil) {
        bar.layer?.backgroundColor = accent.cgColor
        header.textColor = accent
        guard self.message != message || self.editing != editing || self.fragment != fragment else { return }
        self.fragment = fragment
        self.message = message
        self.editing = editing
        let sender = message.overrideSenderName ?? message.sender.displayName
        let name = sender.isEmpty ? (message.isOutgoing ? String(localized: "You") : message.sender.address) : sender
        header.stringValue = editing ? String(localized: "Edit Message") : name
        body.stringValue =
            (fragment ?? (message.text.isEmpty ? Self.kind(of: message) : MessageMarkup.preview(message.text)))
            .replacingOccurrences(of: "\n", with: " ")
        let label = editing ? String(localized: "Cancel editing") : String(localized: "Cancel reply")
        dismiss.toolTip = editing ? shortcutTip(label, "⎋") : label
        dismiss.setAccessibilityLabel(label)
        let context = editing ? header.stringValue : String(localized: "Reply to \(name)")
        jump.setAccessibilityValue([context, body.stringValue].joined(separator: "\n"))
        thumb.isHidden = fragment != nil || !["Image", "Gif", "Video", "Sticker"].contains(message.viewType)
        needsLayout = true
        let media = thumb.isHidden ? nil : message.file
        showThumbnail(media, video: message.viewType == "Video")
    }

    func show(url: URL, preview: LinkPreview?, imagePath: String?, accent: NSColor) {
        bar.layer?.backgroundColor = accent.cgColor
        header.textColor = accent
        header.stringValue = preview?.site ?? url.host() ?? url.absoluteString
        body.stringValue = preview?.title ?? preview?.description ?? url.absoluteString
        jump.isHidden = true
        for label in [header, body] { label.setAccessibilityElement(true) }
        let label = String(localized: "Remove link preview")
        dismiss.toolTip = label
        dismiss.setAccessibilityLabel(label)
        placeholder.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
        thumb.isHidden = false
        showThumbnail(imagePath, video: false)
    }

    private func showThumbnail(_ media: String?, video: Bool) {
        guard media != path else { return }
        path = media
        loading?.cancel()
        imageLayer.contents = media.flatMap(ChatThumbnails.cached)
        placeholder.isHidden = imageLayer.contents != nil
        guard let media, imageLayer.contents == nil else { return }
        loading = Task { [weak self] in
            let image = await ChatThumbnails.load(media, video: video)
            guard let self, !Task.isCancelled, self.path == media else { return }
            self.imageLayer.contents = image
            self.placeholder.isHidden = image != nil
        }
    }

    private static func kind(of message: ChatMessage) -> String {
        if let sticker = message.stickerSummary() { return sticker }
        switch message.viewType {
        case "Image": return String(localized: "Photo")
        case "Gif": return String(localized: "GIF")
        case "Video": return String(localized: "Video")
        case "Sticker": return String(localized: "Sticker")
        case "Voice": return String(localized: "Voice message")
        default: return message.fileName ?? String(localized: "Message")
        }
    }

    override func layout() {
        super.layout()
        let size = bounds.size
        bar.frame = CGRect(x: 0, y: 0, width: 2, height: size.height)
        thumb.frame = CGRect(x: 8, y: floor((size.height - Self.thumbnail) / 2), width: Self.thumbnail, height: Self.thumbnail)
        placeholder.frame = thumb.bounds
        let left: CGFloat = thumb.isHidden ? 8 : 8 + Self.thumbnail + 6
        dismiss.frame = CGRect(x: size.width - 6 - 28, y: floor((size.height - 28) / 2), width: 28, height: 28)
        jump.frame = bounds
        let width = max(1, dismiss.frame.minX - 4 - left)
        let line = floor((size.height - 4) / 2)
        header.frame = CGRect(x: left, y: 2, width: width, height: line)
        body.frame = CGRect(x: left, y: 2 + line, width: width, height: line)
    }

    @objc private func openMessage() { onOpen?() }

    @objc private func close() { onDismiss?() }

    isolated deinit { loading?.cancel() }
}
