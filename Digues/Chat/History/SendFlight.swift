import SwiftUI
import UIKit

/// A sent text leaves the composer: the bubble grows out of the field's shape on the send curves while the field's copy
/// fades, the text comes from where it was typed, the date fades in, and the reply panel's line, title and text fly
/// into the quote. It flies twice, over the composer and under it, and passes from one to the other halfway.
/// The row shows again when it lands.
@MainActor enum SendFlight {
    private static var flight: (copies: [UIView], id: String, row: UIView, generation: Int)?
    private static var flightGeneration = 0
    private static var source: Source?

    /// Pure flight geometry, computed from window rects so unit tests can verify every case.
    struct Geometry: Equatable, Sendable {
        let start: CGPoint
        let fieldStart: CGRect
        let bubbleOneLine: Bool
        let crossfadeInput: Bool
        let textOffset: CGPoint
    }

    nonisolated static func geometry(
        bubble: CGRect, text: CGRect, lineHeight: CGFloat, field: CGRect, typed: CGPoint, typedBottom: CGFloat,
        inputOneLine: Bool
    ) -> Geometry {
        let start = CGPoint(x: field.minX - bubble.minX, y: field.maxY - bubble.maxY)
        let fieldStart = CGRect(x: 0, y: bubble.height - field.height, width: field.width, height: field.height)
        let bubbleOneLine = text.height < lineHeight * 1.5
        let crossfadeInput = inputOneLine && bubbleOneLine
        let typedAt = CGPoint(
            x: typed.x - start.x,
            y: (bubbleOneLine ? typed.y : typedBottom - text.height) - start.y)
        let textOffset = CGPoint(x: typedAt.x - text.minX, y: typedAt.y - text.minY)
        return Geometry(
            start: start, fieldStart: fieldStart, bubbleOneLine: bubbleOneLine, crossfadeInput: crossfadeInput,
            textOffset: textOffset)
    }

    /// Safe 9-slice render size and cap insets so the stretchable centre is always at least 2pt in both axes.
    nonisolated static func backgroundSlice(
        size: CGSize, radius: CGFloat, modern: Bool = false
    ) -> (renderSize: CGSize, capInsets: UIEdgeInsets) {
        let cap = radius + 1
        let tail: CGFloat = modern ? 0 : DiguesMetrics.Bubble.tailProtrusion
        let renderSize = CGSize(
            width: max(size.width, 2 * cap + tail + 2),
            height: max(size.height, 2 * cap + 2))
        let insets = UIEdgeInsets(top: cap, left: cap, bottom: cap, right: cap + tail)
        return (renderSize, insets)
    }

    /// A piece of the composer, as drawn, with its frame in window coordinates.
    private struct Piece {
        let view: UIView
        let frame: CGRect
    }

    /// The composer as it looked when send was tapped: it may clear before the row arrives.
    private struct Source {
        let fieldRadius: CGFloat
        let field: CGRect
        let input: CGRect
        let inputCopy: UIImageView
        let inputOneLine: Bool
        /// Top-leading corner of the first line's glyphs, and the bottom of the last line, in window coordinates.
        let typed: CGPoint
        let typedBottom: CGFloat
        let reply: (panel: CGRect, line: Piece, title: Piece?, text: Piece?)?
        let taken: CFTimeInterval
    }

    /// Takes the composer's picture for the next sent text's flight; call it before the field changes.
    static func prepare() {
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects) else { return }
        land()
        source = UIApplication.shared.activeWindow.flatMap(picture)
    }

    private static func picture(in window: UIWindow) -> Source? {
        guard let field = marker(.field, in: window), let input = inputView(in: window) else { return nil }
        let fieldRect = field.convert(field.bounds, to: window)
        guard !fieldRect.isEmpty, let inputCopy = renderInput(input, scale: window.screen.scale) else { return nil }
        let replyRects = [SendSourceMarker.Kind.reply, .replyLine, .replyTitle, .replyText].map { kind in
            marker(kind, in: window).map { $0.convert($0.bounds, to: window) }
        }
        let replyPieces = replyRects.dropFirst().map { rect in
            rect.flatMap { rect in
                window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero).map {
                    Piece(view: $0, frame: rect)
                }
            }
        }
        let inputFrame = input.convert(input.bounds, to: window)
        let insets = input.textContainerInset
        let lineHeight = ComposerTextView.lineHeight(input.baseFont)
        let contentHeight = input.contentSize.height - insets.top - insets.bottom
        let inputOneLine = contentHeight < lineHeight * 1.5
        return Source(
            fieldRadius: floor(ComposerTextView.singleLineHeight(input.baseFont) / 2),
            field: fieldRect, input: inputFrame, inputCopy: inputCopy, inputOneLine: inputOneLine,
            typed: CGPoint(
                x: inputFrame.minX + insets.left + input.textContainer.lineFragmentPadding,
                y: inputFrame.minY + insets.top - input.contentOffset.y),
            typedBottom: inputFrame.maxY - insets.bottom,
            reply: replyRects[0].flatMap { panel in replyPieces[0].map { (panel, $0, replyPieces[1], replyPieces[2]) } },
            taken: CACurrentMediaTime())
    }

    /// Draws the typed text off-screen without the blinking insertion caret or touching the live text view.
    private static func renderInput(_ input: ComposerTextView.InputView, scale: CGFloat) -> UIImageView? {
        let size = input.bounds.size
        guard size.width > 0, size.height > 0, let attributed = input.attributedText, attributed.length > 0 else { return nil }
        let insets = input.textContainerInset
        let pad = input.textContainer.lineFragmentPadding
        let textWidth = max(1, size.width - insets.left - insets.right - 2 * pad)
        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            input.traitCollection.performAsCurrent {
                let visible = CGRect(x: 0, y: max(0, input.contentOffset.y), width: textWidth, height: size.height)
                let range = layout.glyphRange(forBoundingRect: visible, in: container)
                let origin = CGPoint(x: insets.left + pad, y: insets.top - input.contentOffset.y)
                layout.drawBackground(forGlyphRange: range, at: origin)
                layout.drawGlyphs(forGlyphRange: range, at: origin)
            }
        }
        return UIImageView(image: image)
    }

    /// False without a picture from this composer's send (a text sent elsewhere) or without the bubble; the row then
    /// flies on its own. `host` is the history's view, under the composer.
    static func fly(
        cell: HistoryMessageCell, position: BubbleMergePosition, theme: DiguesTheme, cornerRadius: CGFloat,
        modern: Bool = false, under host: UIView
    ) -> Bool {
        let prepared = source.flatMap { CACurrentMediaTime() - $0.taken < 2 ? $0 : nil }
        source = nil
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects),
            let window = cell.window, let source = prepared
        else { return false }
        land()
        // Hidden before its pictures are taken: each one commits the row in its slot, which could show for a frame.
        hide(cell)
        guard let parts = cell.flightParts(in: window, copies: 2) else {
            cell.layer.removeAnimation(forKey: hiddenKey)
            return false
        }
        let fill = background(
            size: parts.bubble.size, position: position, theme: theme, radius: cornerRadius,
            scale: window.screen.scale, modern: modern)
        // Over the composer but under the navigation bar, which a tall bubble would otherwise cross.
        let top = host.convert(CGPoint(x: 0, y: host.safeAreaInsets.top), to: window).y
        let clip = Clip(frame: CGRect(x: 0, y: top, width: window.bounds.width, height: window.bounds.height - top))
        clip.clipsToBounds = true
        clip.isUserInteractionEnabled = false
        window.addSubview(clip)
        flightGeneration += 1
        let currentGeneration = flightGeneration
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                guard flight?.generation == currentGeneration else { return }
                land()
            }
        }
        let above = flightCopy(
            0, in: clip, source: source, parts: parts, fill: fill, theme: theme, cornerRadius: cornerRadius, modern: modern)
        let below = flightCopy(
            1, in: host, source: source, parts: parts, fill: fill, theme: theme, cornerRadius: cornerRadius, modern: modern)
        // Over the composer it fades out from 0.14 s while the copy under its glass fades in from 0.12 s.
        fade(above.layer, from: 1, to: 0, duration: 0.14, delay: 0.14)
        fade(below.layer, from: 0.01, to: 1, duration: 0.1, delay: 0.12)
        flight = ([above, below], cell.item?.id ?? "", cell, currentGeneration)
        CATransaction.commit()
        return true
    }

    /// One flying copy in `host`; only the one over the composer carries the composer's own pieces.
    private static func flightCopy(
        _ index: Int, in host: UIView, source: Source, parts: HistoryMessageCell.FlightParts, fill image: UIImage?,
        theme: DiguesTheme, cornerRadius: CGFloat, modern: Bool
    ) -> UIView {
        let withSource = index == 0
        let bubble = parts.bubble
        let fieldRect = source.field
        let plan = geometry(
            bubble: bubble, text: parts.text, lineHeight: parts.lineHeight, field: fieldRect, typed: source.typed,
            typedBottom: source.typedBottom, inputOneLine: source.inputOneLine)
        let copy = UIView(frame: host.convert(bubble, from: nil))
        copy.isUserInteractionEnabled = false
        host.addSubview(copy)
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -bubble.minX, dy: -bubble.minY) }
        // The bubble's bottom and leading edge start on the field's.
        move(copy.layer, by: plan.start)
        /// Where a window rect sits in the copy when the flight starts.
        func atStart(_ rect: CGRect) -> CGRect { local(rect).offsetBy(dx: -plan.start.x, dy: -plan.start.y) }

        // A real clipsToBounds container morphs from the field's shape to the bubble's while keeping subviews anchored.
        let content = UIView(frame: copy.bounds)
        content.clipsToBounds = true
        copy.addSubview(content)
        animateFrame(content.layer, from: plan.fieldStart)
        animate(content.layer, "bounds.origin.y", from: plan.fieldStart.minY, to: 0, timing: DiguesHistoryMotion.sendVertical)

        let fill = UIImageView(image: image)
        fill.frame = copy.bounds
        content.addSubview(fill)
        animateFrame(fill.layer, from: plan.fieldStart)
        fade(fill.layer, from: 0, to: 1, duration: 0.1)

        if withSource {
            let fieldCopy = UIView(
                frame: CGRect(
                    x: 0, y: 0,
                    width: bubble.width - (modern ? 0 : DiguesMetrics.Bubble.tailProtrusion),
                    height: bubble.height))
            fieldCopy.backgroundColor =
                theme.chrome.glassPanelTint.map(UIColor.init)
                ?? (theme.isDark ? UIColor.white.withAlphaComponent(0.08) : UIColor.white.withAlphaComponent(0.75))
            fieldCopy.layer.cornerCurve = .continuous
            fieldCopy.layer.cornerRadius = cornerRadius
            content.addSubview(fieldCopy)
            animateFrame(fieldCopy.layer, from: plan.fieldStart)
            animate(
                fieldCopy.layer, "cornerRadius", from: min(fieldRect.height / 2, source.fieldRadius), to: cornerRadius,
                timing: DiguesHistoryMotion.sendVertical)
            fade(fieldCopy.layer, from: 1, to: 0, duration: 0.15)
        }

        let body = parts.body.views[index]
        body.frame = local(parts.body.frame)
        content.addSubview(body)
        move(body.layer, by: plan.textOffset)
        fade(body.layer, from: 0, to: 1, duration: 0.08)
        if withSource {
            let inputCopy = source.inputCopy
            inputCopy.frame = atStart(source.input)
            content.addSubview(inputCopy)
            if plan.crossfadeInput {
                let target = inputCopy.layer.position
                inputCopy.layer.position = CGPoint(x: target.x - plan.textOffset.x, y: target.y - plan.textOffset.y)
                move(inputCopy.layer, by: plan.textOffset)
                fade(inputCopy.layer, from: 1, to: 0, duration: 0.1)
            } else {
                fade(inputCopy.layer, from: 1, to: 0, duration: 0.06)
            }
        }

        if let header = parts.header {
            let view = header.views[index]
            view.frame = local(header.frame)
            content.addSubview(view)
            move(view.layer, by: plan.textOffset)
            fade(view.layer, from: 0, to: 1, duration: 0.08)
        }

        if let quote = parts.quote {
            // Each of the panel's pieces flies onto its counterpart in the quote: the line onto the quote's corner,
            // the title and the text onto theirs by their leading edges and middles.
            let reply = source.reply
            let pairs: [(destination: HistoryMessageCell.FlightPiece?, source: Piece?, byMiddle: Bool)] = [
                (quote.background, reply?.line, false), (quote.title, reply?.title, true), (quote.text, reply?.text, true),
            ]
            // The panel's pieces leave inside the panel's own rect, which slides down to the quote's top.
            let panel = UIView(frame: copy.bounds)
            if let rect = reply?.panel {
                let from = atStart(rect)
                let drop = local(quote.background.frame).minY - from.minY
                panel.frame = from.offsetBy(dx: 0, dy: drop)
                panel.bounds.origin = panel.frame.origin
                panel.clipsToBounds = true
                curve(panel.layer, "position.y", from: -drop, timing: DiguesHistoryMotion.sendVertical)
                curve(panel.layer, "bounds.origin.y", from: -drop, timing: DiguesHistoryMotion.sendVertical)
            }
            if withSource { copy.addSubview(panel) }
            for (destination, piece, byMiddle) in pairs {
                guard let destination else { continue }
                let to = local(destination.frame)
                let view = destination.views[index]
                view.frame = to
                content.addSubview(view)
                fade(view.layer, from: 0, to: 1, duration: 0.1)
                guard let piece else {
                    move(view.layer, by: plan.textOffset)
                    continue
                }
                let from = atStart(piece.frame)
                let offset = CGPoint(x: from.minX - to.minX, y: byMiddle ? from.midY - to.midY : from.minY - to.minY)
                move(view.layer, by: offset)
                guard withSource else { continue }
                piece.view.frame = CGRect(
                    origin: CGPoint(x: to.minX, y: byMiddle ? to.midY - from.height / 2 : to.minY), size: from.size)
                panel.addSubview(piece.view)
                move(piece.view.layer, by: offset)
            }
            fade(panel.layer, from: 1, to: 0, duration: 0.15)
            // The panel has no picture to fly from, so the quote's fades in where it stands.
            if let image = quote.image {
                let view = image.views[index]
                view.frame = local(image.frame)
                content.addSubview(view)
                fade(view.layer, from: 0, to: 1, duration: 0.1)
            }
        }

        if let status = parts.status {
            let view = status.views[index]
            view.frame = local(status.frame)
            content.addSubview(view)
            fade(view.layer, from: 0, to: 1, duration: 0.25)
            curve(
                view.layer, "position.x", from: -(bubble.width - fieldRect.width), timing: DiguesHistoryMotion.sendHorizontal)
        }
        return copy
    }

    /// The row's slot moved by `shift` (positive: up) while the copies fly: they follow for the rest of the flight.
    static func glide(by shift: CGFloat, remaining: CFTimeInterval) {
        for copy in flight?.copies ?? [] {
            copy.center.y -= shift
            copy.layer.add(
                DiguesHistoryMotion.curve(
                    keyPath: "position.y", from: shift, duration: remaining, timing: DiguesHistoryMotion.sendVertical),
                forKey: "glide.\(CACurrentMediaTime())")
        }
    }

    /// Keeps the flying row hidden in whichever cell draws it now, and shows any other row.
    static func configure(_ cell: HistoryMessageCell, id: String) {
        if flight?.id == id {
            if let previous = flight?.row, previous !== cell { previous.layer.removeAnimation(forKey: hiddenKey) }
            hide(cell)
            flight?.row = cell
        } else {
            cell.layer.removeAnimation(forKey: hiddenKey)
        }
    }

    private static let hiddenKey = "send.hidden"

    /// A held animation, not alpha: layout passes and reconfigures set the cell's and its content's alpha back.
    private static func hide(_ cell: UIView) {
        guard cell.layer.animation(forKey: hiddenKey) == nil else { return }
        let hidden = CABasicAnimation(keyPath: "opacity")
        hidden.fromValue = 0
        hidden.toValue = 0
        hidden.duration = DiguesHistoryMotion.sendDuration + 1
        cell.layer.add(hidden, forKey: hiddenKey)
    }

    /// The sent row arrived without its flight: the picture belongs to no later row.
    static func forget() { source = nil }

    /// The chat leaves or the send failed: nothing may fly from this composer's picture any more.
    static func reset() {
        source = nil
        land()
    }

    /// Shows the row and drops the copy; safe to call when nothing flies.
    static func land() {
        guard let current = flight else { return }
        flight = nil
        current.row.layer.removeAnimation(forKey: hiddenKey)
        for copy in current.copies {
            if let clip = copy.superview as? Clip { clip.removeFromSuperview() }
            copy.removeFromSuperview()
        }
    }

    // MARK: Pieces

    /// The window's area under the navigation bar, where the copy over the composer flies.
    private final class Clip: UIView {}

    private static func marker(_ kind: SendSourceMarker.Kind, in view: UIView) -> UIView? {
        if let marker = view as? SendSourceMarker.Marker, marker.kind == kind, marker.window != nil, !marker.bounds.isEmpty {
            return marker
        }
        for child in view.subviews where !child.isHidden {
            if let found = marker(kind, in: child) { return found }
        }
        return nil
    }

    private static func inputView(in view: UIView) -> ComposerTextView.InputView? {
        if let input = view as? ComposerTextView.InputView, !input.isHidden { return input }
        for child in view.subviews where !child.isHidden {
            if let found = inputView(in: child) { return found }
        }
        return nil
    }

    /// The bubble's fill at its final size, stretched from its middle so its corners and tail keep their shape.
    static func background(
        size: CGSize, position: BubbleMergePosition, theme: DiguesTheme, radius: CGFloat, scale: CGFloat,
        modern: Bool = false
    ) -> UIImage? {
        let slice = backgroundSlice(size: size, radius: radius, modern: modern)
        let renderer = ImageRenderer(
            content: BubbleBackground(direction: .outgoing, position: position)
                .frame(width: slice.renderSize.width, height: slice.renderSize.height)
                .environment(\.diguesTheme, theme)
                .environment(\.colorScheme, theme.isDark ? .dark : .light)
                .environment(\.bubbleCornerRadius, radius)
                .environment(\.bubbleAuxiliaryRadius, modern ? 4 : DiguesMetrics.Bubble.auxiliaryRadius)
                .environment(\.bubbleTailGutter, modern ? 0 : DiguesMetrics.Bubble.tailProtrusion))
        renderer.scale = max(1, scale)
        return renderer.uiImage?.resizableImage(withCapInsets: slice.capInsets, resizingMode: .stretch)
    }

    // MARK: Motion

    /// Additive move from `offset` to the layer's place: vertical curve for y, horizontal for x.
    private static func move(_ layer: CALayer, by offset: CGPoint) {
        curve(layer, "position.y", from: offset.y, timing: DiguesHistoryMotion.sendVertical)
        curve(layer, "position.x", from: offset.x, timing: DiguesHistoryMotion.sendHorizontal)
    }

    /// Non-additive frame morph: widths and x on the horizontal curve, heights and y on the vertical.
    private static func animateFrame(_ layer: CALayer, from rect: CGRect) {
        let to = layer.frame
        animate(layer, "position.x", from: rect.midX, to: to.midX, timing: DiguesHistoryMotion.sendHorizontal)
        animate(layer, "position.y", from: rect.midY, to: to.midY, timing: DiguesHistoryMotion.sendVertical)
        animate(layer, "bounds.size.width", from: rect.width, to: to.width, timing: DiguesHistoryMotion.sendHorizontal)
        animate(layer, "bounds.size.height", from: rect.height, to: to.height, timing: DiguesHistoryMotion.sendVertical)
    }

    private static func animate(
        _ layer: CALayer, _ keyPath: String, from: CGFloat, to: CGFloat, timing: CAMediaTimingFunction
    ) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = DiguesHistoryMotion.sendDuration
        animation.timingFunction = timing
        layer.add(animation, forKey: "send.\(keyPath)")
    }

    private static func curve(_ layer: CALayer, _ keyPath: String, from: CGFloat, timing: CAMediaTimingFunction) {
        layer.add(
            DiguesHistoryMotion.curve(keyPath: keyPath, from: from, duration: DiguesHistoryMotion.sendDuration, timing: timing),
            forKey: "send.\(keyPath)")
    }

    private static func fade(_ layer: CALayer, from: Float, to: Float, duration: CFTimeInterval, delay: CFTimeInterval = 0) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        if delay > 0 { animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay }
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: "send.opacity")
    }
}
