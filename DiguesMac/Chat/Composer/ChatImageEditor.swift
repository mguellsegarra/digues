import AppKit

/// Turns and crops one staged picture before it is sent, or a group photo inside a circle (`round`). `result` holds
/// the edit once Done closes the sheet.
@MainActor
final class ChatImageEditor: NSWindow {
    private let canvas: CropCanvas
    private(set) var result: (quarterTurns: Int, crop: CGRect)?

    init(image: CGImage, theme: DiguesTheme, accent: NSColor, round: Bool = false) {
        canvas = CropCanvas(image: image, accent: accent, round: round)
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 560, height: 520), styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        title = String(localized: "Edit Photo")
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        backgroundColor = NSColor(theme.list.blocksBackground)
        let content = NSView()
        contentView = content
        let rotate = chatButton("rotate.left", String(localized: "Rotate"), target: self, action: #selector(rotateLeft))
        rotate.contentTintColor = .labelColor
        let reset = NSButton(title: String(localized: "Reset"), target: self, action: #selector(resetEdits))
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancelEditor))
        let done = NSButton(title: String(localized: "Done"), target: self, action: #selector(finish))
        done.bezelColor = accent
        done.tintProminence = .primary
        for button in [reset, cancel, done] {
            button.bezelStyle = .push
            button.borderShape = .capsule
            button.controlSize = .large
        }
        cancel.keyEquivalent = "\u{1b}"
        done.keyEquivalent = "\r"
        let tools = NSStackView(views: [rotate, reset])
        tools.spacing = 8
        let buttons = NSStackView(views: [cancel, done])
        buttons.spacing = 8
        for child in [canvas, tools, buttons] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: content.topAnchor, constant: 36),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            rotate.widthAnchor.constraint(equalToConstant: 32),
            rotate.heightAnchor.constraint(equalToConstant: 32),
            tools.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            tools.centerYAnchor.constraint(equalTo: buttons.centerYAnchor),
            buttons.topAnchor.constraint(equalTo: canvas.bottomAnchor, constant: 16),
            buttons.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        defaultButtonCell = done.cell as? NSButtonCell
    }

    @objc private func rotateLeft() { canvas.rotateLeft() }
    @objc private func resetEdits() { canvas.reset() }
    @objc private func cancelEditor() { sheetParent?.endSheet(self, returnCode: .cancel) }
    @objc private func finish() {
        result = (canvas.turns, canvas.crop)
        sheetParent?.endSheet(self, returnCode: .OK)
    }
}

/// Unit crop rects that stay square in pixels on a picture `aspect` (width / height) wide.
enum SquareCrop {
    /// The largest centred square.
    nonisolated static func centered(aspect: CGFloat) -> CGRect {
        aspect >= 1
            ? CGRect(x: (1 - 1 / aspect) / 2, y: 0, width: 1 / aspect, height: 1)
            : CGRect(x: 0, y: (1 - aspect) / 2, width: 1, height: aspect)
    }

    /// The square from `anchor` toward `point`, as large as the farther axis and clamped to the picture.
    nonisolated static func resized(anchor: CGPoint, to point: CGPoint, aspect: CGFloat) -> CGRect {
        // x scaled by `aspect` makes both axes the same pixel unit.
        let dx = (point.x - anchor.x) * aspect, dy = point.y - anchor.y
        let roomX = dx >= 0 ? (1 - anchor.x) * aspect : anchor.x * aspect
        let roomY = dy >= 0 ? 1 - anchor.y : anchor.y
        let side = min(max(abs(dx), abs(dy)), roomX, roomY)
        return CGRect(
            x: dx >= 0 ? anchor.x : anchor.x - side / aspect, y: dy >= 0 ? anchor.y : anchor.y - side, width: side / aspect,
            height: side)
    }
}

/// The picture fitted in the view, the area outside the crop dimmed. Dragging a corner resizes the crop, dragging inside
/// moves it, dragging outside draws a new one. A round crop stays square and dims outside its circle.
@MainActor
private final class CropCanvas: NSView {
    private let original: CGImage
    private var shown: NSImage
    private let accent: NSColor
    private let round: Bool
    private(set) var turns = 0
    /// Unit rect from the top left of the turned picture.
    private(set) var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    private enum Drag { case resize(anchor: CGPoint), move(start: CGPoint, from: CGRect) }
    private var drag: Drag?
    private static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let minimum: CGFloat = 0.05
    override var isFlipped: Bool { true }

    init(image: CGImage, accent: NSColor, round: Bool) {
        original = image
        shown = NSImage(cgImage: image, size: .zero)
        self.accent = accent
        self.round = round
        super.init(frame: .zero)
        if round { crop = SquareCrop.centered(aspect: aspect) }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Photo"))
    }

    required init?(coder: NSCoder) { nil }

    func rotateLeft() {
        turns = (turns + 1) % 4
        // The crop turns with the picture: its left edge becomes the bottom.
        crop = CGRect(x: crop.minY, y: 1 - crop.maxX, width: crop.height, height: crop.width)
        showTurned()
    }

    func reset() {
        turns = 0
        showTurned()
        crop = round ? SquareCrop.centered(aspect: aspect) : Self.full
    }

    /// The turned picture's width / height.
    private var aspect: CGFloat {
        let size = shown.size
        return size.height > 0 ? size.width / size.height : 1
    }

    private func showTurned() {
        let turned = turns == 0 ? original : ChatAttachmentSource.edited(original, quarterTurns: turns, crop: Self.full)
        shown = NSImage(cgImage: turned ?? original, size: .zero)
        needsDisplay = true
    }

    private var imageFrame: CGRect {
        let area = bounds.insetBy(dx: 8, dy: 8)
        let size = shown.size
        guard size.width > 0, size.height > 0, area.width > 0, area.height > 0 else { return .zero }
        let scale = min(area.width / size.width, area.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(
            x: area.midX - fitted.width / 2, y: area.midY - fitted.height / 2, width: fitted.width, height: fitted.height
        ).integral
    }

    private var cropFrame: CGRect {
        let image = imageFrame
        return CGRect(
            x: image.minX + crop.minX * image.width, y: image.minY + crop.minY * image.height, width: crop.width * image.width,
            height: crop.height * image.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let image = imageFrame, cut = cropFrame
        shown.draw(in: image, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let dim = NSBezierPath(rect: image)
        dim.append(round ? NSBezierPath(ovalIn: cut) : NSBezierPath(rect: cut))
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.5).setFill()
        dim.fill()
        let border = round ? NSBezierPath(ovalIn: cut.insetBy(dx: 1, dy: 1)) : NSBezierPath(rect: cut.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        NSColor.white.setStroke()
        border.stroke()
        accent.setFill()
        for corner in corners(of: cut) {
            NSBezierPath(rect: CGRect(x: corner.x - 5, y: corner.y - 5, width: 10, height: 10)).fill()
        }
    }

    private func corners(of rect: CGRect) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY),
        ]
    }

    private func unit(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil), image = imageFrame
        guard image.width > 0, image.height > 0 else { return .zero }
        return CGPoint(
            x: min(1, max(0, (point.x - image.minX) / image.width)), y: min(1, max(0, (point.y - image.minY) / image.height)))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), cut = cropFrame
        let hit = corners(of: cut).enumerated().first { hypot($0.element.x - point.x, $0.element.y - point.y) <= 14 }
        if let hit {
            // The opposite corner stays put.
            let opposite = 3 - hit.offset
            let unitCorners = corners(of: crop)
            drag = .resize(anchor: unitCorners[opposite])
        } else if cut.contains(point) {
            drag = .move(start: unit(event), from: crop)
        } else {
            drag = .resize(anchor: unit(event))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = unit(event)
        switch drag {
        case .resize(let anchor):
            let next =
                round
                ? SquareCrop.resized(anchor: anchor, to: point, aspect: aspect)
                : CGRect(
                    x: min(anchor.x, point.x), y: min(anchor.y, point.y), width: abs(point.x - anchor.x),
                    height: abs(point.y - anchor.y))
            guard next.width >= Self.minimum, next.height >= Self.minimum else { return }
            crop = next
        case .move(let start, let from):
            crop.origin = CGPoint(
                x: min(1 - from.width, max(0, from.minX + point.x - start.x)),
                y: min(1 - from.height, max(0, from.minY + point.y - start.y)))
        case nil: return
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { drag = nil }
}
