import AppKit
import SwiftUI

struct RevealAction {
    enum Tone {
        case constructive, destructive, inactive, accent

        var color: NSColor {
            switch self {
            case .constructive: .chatListColor(dark: 0x08A723, light: 0x00C900)
            case .destructive: .chatListColor(dark: 0xC70C0C, light: 0xFF3824)
            case .inactive: .chatListColor(dark: 0x26384C, light: 0xBCBCC3)
            case .accent: .chatListColor(dark: 0x007CD6, light: 0x2481CC)
            }
        }
    }

    let title: String
    let symbol: String
    let tone: Tone
    let run: @MainActor () -> Void
}

/// Within each side, the outermost action is first and runs on a full swipe.
struct RevealSet {
    var leading: [RevealAction] = []
    var trailing: [RevealAction] = []
}

extension NSColor {
    static func chatListColor(dark: UInt32, light: UInt32) -> NSColor {
        NSColor(name: nil) {
            NSColor(Color(hex: $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light))
        }
    }
}

@MainActor
final class RevealPlatesView: NSView {
    static let slot: CGFloat = 64
    var actions = RevealSet() { didSet { needsDisplay = true } }
    private(set) var leading = false
    private var fullSwipe = false
    private var side: [RevealAction] { leading ? actions.leading : actions.trailing }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layerContentsRedrawPolicy = .duringViewResize
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(leading: Bool, fullSwipe: Bool) {
        guard self.leading != leading || self.fullSwipe != fullSwipe else { return }
        self.leading = leading
        self.fullSwipe = fullSwipe
        needsDisplay = true
    }

    private func slot(at index: Int) -> CGRect {
        if fullSwipe { return bounds }
        // A button stays the same distance from the edge while a partial swipe settles under the pointer.
        let distance = CGFloat(index) * Self.slot
        let width = index == side.count - 1 ? max(Self.slot, bounds.width - distance) : Self.slot
        let x = leading ? distance : bounds.width - distance - width
        return CGRect(x: x, y: 0, width: width, height: bounds.height)
    }

    func action(at point: NSPoint) -> RevealAction? {
        guard bounds.contains(point) else { return nil }
        return side.indices.first { slot(at: $0).contains(point) }.map { side[$0] }
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let symbol = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular).applying(.init(paletteColors: [.white]))
        for (index, action) in side.enumerated() {
            if fullSwipe && index > 0 { break }
            let rect = slot(at: index)
            action.tone.color.setFill()
            rect.fill()
            guard rect.width >= 24 else { continue }
            let icon = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(symbol)
            let label = NSAttributedString(
                string: action.title,
                attributes: [
                    .font: font, .foregroundColor: NSColor.white, .paragraphStyle: style,
                ])
            let compact = rect.height < 40
            let size = icon?.size ?? .zero
            let labelHeight = compact ? 0 : ceil(label.size().height)
            let top = floor((rect.height - size.height - (compact ? 0 : 4 + labelHeight)) / 2)
            icon?.draw(in: CGRect(x: floor(rect.midX - size.width / 2), y: top, width: size.width, height: size.height))
            if !compact {
                label.draw(in: CGRect(x: rect.minX + 2, y: top + size.height + 4, width: rect.width - 4, height: labelHeight))
            }
        }
    }
}

@MainActor
final class RowRevealController {
    static let fullSwipe: CGFloat = 0.75
    private weak var table: NSTableView?
    private weak var row: ChatListRowView?
    var actions: (Int) -> RevealSet? = { _ in nil }
    private var options = RevealSet()
    private enum Axis { case pending, horizontal, vertical }
    private var axis = Axis.pending
    private var swallowMomentum = false
    private var outsideMonitor: Any?

    init(table: NSTableView) { self.table = table }

    isolated deinit { if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) } }

    func scrollWheel(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas else {
            close()
            return false
        }
        if event.momentumPhase != [] {
            let handled = swallowMomentum
            if !handled { close() }
            if !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty { swallowMomentum = false }
            return handled
        }
        let dx = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        return scroll(phase: event.phase, dx: dx, dy: event.scrollingDeltaY, at: event.locationInWindow)
    }

    func scroll(phase: NSEvent.Phase, dx: CGFloat, dy: CGFloat, at point: NSPoint) -> Bool {
        if phase.contains(.began) {
            axis = .pending
            swallowMomentum = false
        }
        if axis == .pending, !phase.intersection([.began, .changed]).isEmpty, dx != 0 || dy != 0 {
            if abs(dx) > abs(dy), begin(at: point, dx: dx) {
                axis = .horizontal
            } else {
                close()
                axis = .vertical
            }
        }
        guard axis == .horizontal, let row else { return false }
        let limit = row.bounds.width
        let offset = min(options.leading.isEmpty ? 0 : limit, max(options.trailing.isEmpty ? 0 : -limit, row.revealOffset + dx))
        row.setReveal(offset, animated: false)
        if !phase.intersection([.ended, .cancelled]).isEmpty {
            axis = .pending
            swallowMomentum = true
            let side = offset < 0 ? options.trailing : options.leading
            let width = min(CGFloat(side.count) * RevealPlatesView.slot, limit)
            if phase.contains(.cancelled) {
                close()
            } else if abs(offset) >= limit * Self.fullSwipe, let first = side.first {
                close()
                first.run()
            } else if width > 0, abs(offset) >= width / 2 {
                row.setReveal(offset < 0 ? -width : width, animated: true)
            } else {
                close()
            }
        }
        return true
    }

    func mouseDown(_ event: NSEvent) -> Bool {
        guard let row else { return false }
        let action = row.revealedAction(atWindowPoint: event.locationInWindow)
        close()
        action?.run()
        return action != nil
    }

    @discardableResult
    func close(animated: Bool = true) -> Bool {
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor); self.outsideMonitor = nil }
        guard let row else { return false }
        self.row = nil
        options = RevealSet()
        row.setReveal(0, animated: animated, closing: true)
        return true
    }

    private func begin(at point: NSPoint, dx: CGFloat) -> Bool {
        guard let table else { return false }
        let index = table.row(at: table.convert(point, from: nil))
        guard index >= 0, let view = table.rowView(atRow: index, makeIfNecessary: false) as? ChatListRowView,
            let options = actions(index)
        else { return false }
        if view !== row { close() }
        guard view.revealOffset != 0 || !(dx > 0 ? options.leading : options.trailing).isEmpty else { return false }
        row = view
        self.options = options
        view.beginReveal(options)
        if outsideMonitor == nil {
            outsideMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) {
                [weak self, weak table] event in
                guard let self, let table else { return event }
                let root = table.window?.contentView
                let hit = root.flatMap {
                    $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
                }
                let inside = hit === table || hit?.isDescendant(of: table) == true
                if event.type == .rightMouseDown || event.window !== table.window || !inside {
                    close()
                } else if event.type == .leftMouseDown, mouseDown(event) {
                    return nil
                }
                return event
            }
        }
        return true
    }
}
