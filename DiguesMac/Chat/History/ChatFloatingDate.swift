import AppKit

@MainActor
final class ChatFloatingDate: NSView {
    private let pill = NSView()
    private let label = NSTextField(labelWithString: "")
    private var tracking: NSTrackingArea?
    private var timeout: Task<Void, Never>?
    private var scrolling = false
    private var hovered = false
    private var shown = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = MacTypography.datePill
        label.alignment = .center
        pill.wantsLayer = true
        pill.alphaValue = 0
        pill.setAccessibilityHidden(true)
        pill.addSubview(label)
        addSubview(pill)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }
    isolated deinit { timeout?.cancel() }

    func show(_ title: String?, background: NSColor, text: NSColor) {
        isHidden = title == nil
        if label.stringValue != title ?? "" { label.stringValue = title ?? "" }
        label.textColor = text
        pill.layer?.backgroundColor = background.cgColor
    }

    func place(in bounds: CGRect, topInset: CGFloat) {
        let labelSize = label.intrinsicContentSize
        let width = ceil(labelSize.width) + 16, height = ceil(labelSize.height) + 6
        // The extra 12 × 6 on each side keeps the date visible while the pointer is near the capsule.
        frame = CGRect(
            x: floor((bounds.width - width) / 2) - 12, y: floor(bounds.maxY - topInset - 15 - height / 2) - 6,
            width: width + 24, height: height + 12)
        pill.frame = self.bounds.insetBy(dx: 12, dy: 6)
        pill.layer?.cornerRadius = height / 2
        label.frame = pill.bounds.insetBy(dx: 0, dy: 3)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        tracking = area
        hovered =
            window.map { $0.isKeyWindow && visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) }
            ?? false
        updateVisibility()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateVisibility() }
    override func mouseExited(with event: NSEvent) { hovered = false; updateVisibility() }

    func didScroll() {
        scrolling = true
        updateVisibility()
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            scrolling = false
            updateVisibility()
        }
    }

    private func updateVisibility() {
        let visible = scrolling || hovered
        guard visible != shown else { return }
        shown = visible
        pill.setAccessibilityHidden(!visible)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.25
            pill.animator().alphaValue = visible ? 1 : 0
        }
    }
}
