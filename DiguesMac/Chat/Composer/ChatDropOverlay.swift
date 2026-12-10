import AppKit

@MainActor
final class ChatDropOverlay: NSVisualEffectView {
    typealias Mode = ChatAttachmentSource.Mode
    private let media = Zone(String(localized: "Send as Photo or Video"), symbol: "photo.on.rectangle")
    private let file = Zone(String(localized: "Send as File"), symbol: "doc")
    var allowsMedia = true { didSet { needsLayout = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .sheet
        blendingMode = .withinWindow
        state = .active
        addSubview(media)
        addSubview(file)
    }

    required init?(coder: NSCoder) { nil }

    func mode(at point: NSPoint) -> Mode { allowsMedia && point.y < bounds.midY ? .media : .file }

    func select(_ mode: Mode, accent: NSColor) {
        media.show(selected: mode == .media, accent: accent)
        file.show(selected: mode == .file, accent: accent)
    }

    override func layout() {
        super.layout()
        let area = bounds.insetBy(dx: 16, dy: 16)
        media.isHidden = !allowsMedia
        let height = max(0, (area.height - 12) / 2)
        media.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: height)
        file.frame = allowsMedia ? media.frame.offsetBy(dx: 0, dy: height + 12) : area
    }

    private final class Zone: NSView {
        private let label: NSTextField
        private let glyph = NSImageView()

        init(_ title: String, symbol: String) {
            label = NSTextField(labelWithString: title)
            super.init(frame: .zero)
            wantsLayer = true
            layer?.cornerRadius = 14
            layer?.cornerCurve = .continuous
            layer?.borderWidth = 1
            label.font = MacTypography.header
            label.alignment = .center
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = 2
            glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            glyph.symbolConfiguration = .init(pointSize: 28, weight: .regular)
            addSubview(glyph)
            addSubview(label)
        }

        required init?(coder: NSCoder) { nil }

        func show(selected: Bool, accent: NSColor) {
            let color: NSColor = selected ? accent : .secondaryLabelColor
            glyph.contentTintColor = color
            label.textColor = .labelColor
            layer?.backgroundColor = color.withAlphaComponent(selected ? 0.12 : 0.035).cgColor
            layer?.borderColor = color.withAlphaComponent(selected ? 0.7 : 0.2).cgColor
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
