import AppKit

@MainActor
final class ChatDropOverlay: NSVisualEffectView {
    typealias Mode = ChatAttachmentSource.Mode

    enum Content: Equatable { case media, mixed, files }

    private let zone = Zone()
    var content: Content = .media
    private(set) var selectedMode: Mode = .media
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .sheet
        blendingMode = .withinWindow
        state = .active
        addSubview(zone)
    }

    required init?(coder: NSCoder) { nil }

    func mode(optionPressed: Bool) -> Mode {
        content == .files || optionPressed ? .file : .media
    }

    var title: String { zone.title }

    func show(optionPressed: Bool, accent: NSColor) {
        let mode = mode(optionPressed: optionPressed)
        selectedMode = mode
        if mode == .file {
            zone.show(title: String(localized: "Send as File"), symbol: "doc", accent: accent)
        } else if content == .media {
            zone.show(title: String(localized: "Send as Photo or Video"), symbol: "photo.on.rectangle", accent: accent)
        } else {
            zone.show(title: String(localized: "Send"), symbol: "paperclip", accent: accent)
        }
    }

    override func layout() {
        super.layout()
        zone.frame = bounds.insetBy(dx: 16, dy: 16)
    }

    private final class Zone: NSView {
        private let label = NSTextField(labelWithString: "")
        private let glyph = NSImageView()
        private var currentSymbol = ""
        private var currentAccent: NSColor?
        var title: String { label.stringValue }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 14
            layer?.cornerCurve = .continuous
            layer?.borderWidth = 1
            label.font = MacTypography.header
            label.alignment = .center
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 2
            glyph.symbolConfiguration = .init(pointSize: 28, weight: .regular)
            addSubview(glyph)
            addSubview(label)
        }

        required init?(coder: NSCoder) { nil }

        func show(title: String, symbol: String, accent: NSColor) {
            guard label.stringValue != title || currentSymbol != symbol || currentAccent != accent else { return }
            currentSymbol = symbol
            currentAccent = accent
            label.stringValue = title
            glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            glyph.contentTintColor = accent
            label.textColor = .labelColor
            layer?.backgroundColor = accent.withAlphaComponent(0.12).cgColor
            layer?.borderColor = accent.withAlphaComponent(0.7).cgColor
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let width = max(1, bounds.width - 24)
            let height = label.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 100)).height ?? 20
            let y = floor((bounds.height - 32 - 8 - height) / 2)
            glyph.frame = CGRect(x: 0, y: y + height + 8, width: bounds.width, height: 32)
            label.frame = CGRect(x: 12, y: y, width: width, height: height)
        }
    }
}
