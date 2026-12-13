import SwiftUI
import UIKit

/// A sent text leaves the composer: the bubble grows out of the field's shape on the send curves while the field's copy
/// fades, the text comes from where it was typed, the date fades in, and the reply panel's line, title and text fly
/// into the quote. It flies twice, over the composer and under it, and passes from one to the other halfway.
/// The row shows again when it lands.
@MainActor enum SendFlight {
    private static var flight: (copies: [UIView], id: String, row: UIView, landing: Task<Void, Never>)?
    private static var source: Source?
    /// The composer card's corner radius (`ComposerBar`).
    private static let composerRadius: CGFloat = 20

    /// A piece of the composer, as drawn, with its frame in window coordinates.
    private struct Piece {
        let view: UIView
        let frame: CGRect
    }

    /// The composer as it looked when send was tapped: it may clear before the row arrives.
    private struct Source {
        let field: CGRect
        let fieldCopy: UIView
        let input: CGRect
        let inputCopy: UIView
        /// Top-leading corner of the first line's glyphs, and the bottom of the last line, in window coordinates.
        let typed: CGPoint
        let typedBottom: CGFloat
        let reply: (panel: CGRect, line: Piece, title: Piece?, text: Piece?)?
        let taken: CFTimeInterval
    }

    /// Takes the composer's picture for the next sent text's flight; call it before the field changes.
    static func prepare() {
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects) else { return }
        // A copy still flying over the composer stays out of the new picture.
        let flying = (flight?.copies ?? []).filter { !$0.isHidden }
        for copy in flying { copy.isHidden = true }
        source = UIApplication.shared.activeWindow.flatMap(picture)
        for copy in flying { copy.isHidden = false }
    }

    /// While true the composer draws without its buttons, for the field's and the reply panel's pictures.
    @MainActor @Observable final class Capture {
        var hidesControls = false
    }

    static let capture = Capture()

    private static func picture(in window: UIWindow) -> Source? {
        guard let field = marker(.field, in: window), let input = inputView(in: window) else { return nil }
        let fieldRect = field.convert(field.bounds, to: window)
        let replyRects = [SendSourceMarker.Kind.reply, .replyLine, .replyTitle, .replyText].map { kind in
            marker(kind, in: window).map { $0.convert($0.bounds, to: window) }
        }
        guard let inputCopy = input.snapshotView(afterScreenUpdates: false) else { return nil }
        // The field's background and the panel's text only: the typed text flies on its own, the buttons stay.
        setControlsHidden(true, input: input, in: window)
        let fieldCopy = window.resizableSnapshotView(from: fieldRect, afterScreenUpdates: true, withCapInsets: .zero)
        let replyPieces = replyRects.dropFirst().map { rect in
            rect.flatMap { rect in
                window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero).map {
                    Piece(view: $0, frame: rect)
                }
            }
        }
        setControlsHidden(false, input: input, in: window)
        guard let fieldCopy else { return nil }
        let inputFrame = input.convert(input.bounds, to: window)
        let insets = input.textContainerInset
        return Source(
            field: fieldRect, fieldCopy: fieldCopy, input: inputFrame, inputCopy: inputCopy,
            typed: CGPoint(
                x: inputFrame.minX + insets.left + input.textContainer.lineFragmentPadding,
                y: inputFrame.minY + insets.top - input.contentOffset.y),
            typedBottom: inputFrame.maxY - insets.bottom,
            reply: replyRects[0].flatMap { panel in replyPieces[0].map { (panel, $0, replyPieces[1], replyPieces[2]) } },
            taken: CACurrentMediaTime())
    }

    /// False without a picture from this composer's send (a text sent elsewhere) or without the bubble; the row then
    /// flies on its own. `host` is the history's view, under the composer.
    static func fly(
        cell: HistoryMessageCell, position: BubbleMergePosition, theme: DiguesTheme, cornerRadius: CGFloat, under host: UIView
    ) -> Bool {
        let prepared = source.flatMap { CACurrentMediaTime() - $0.taken < 2 ? $0 : nil }
        source = nil
        guard let window = cell.window, let source = prepared else { return false }
        land()
        // Hidden before its pictures are taken: each one commits the row in its slot, which could show for a frame.
        hide(cell)
        guard let parts = cell.flightParts(in: window, copies: 2) else {
            cell.layer.removeAnimation(forKey: hiddenKey)
            return false
        }
        let fill = background(size: parts.bubble.size, position: position, theme: theme, radius: cornerRadius)
        // Over the composer but under the navigation bar, which a tall bubble would otherwise cross.
        let top = host.convert(CGPoint(x: 0, y: host.safeAreaInsets.top), to: window).y
        let clip = Clip(frame: CGRect(x: 0, y: top, width: window.bounds.width, height: window.bounds.height - top))
        clip.clipsToBounds = true
        clip.isUserInteractionEnabled = false
        window.addSubview(clip)
        let above = flightCopy(0, in: clip, source: source, parts: parts, fill: fill, cornerRadius: cornerRadius)
        let below = flightCopy(1, in: host, source: source, parts: parts, fill: fill, cornerRadius: cornerRadius)
        // Over the composer it fades out from 0.14 s while the copy under its glass fades in from 0.12 s.
        fade(above.layer, from: 1, to: 0, duration: 0.14, delay: 0.14)
        fade(below.layer, from: 0.01, to: 1, duration: 0.1, delay: 0.12)
        let landing = Task {
            do { try await Task.sleep(for: .seconds(DiguesHistoryMotion.sendDuration)) } catch { return }
            land()
        }
        flight = ([above, below], cell.item?.id ?? "", cell, landing)
        return true
    }

    /// One flying copy in `host`; only the one over the composer carries the composer's own pieces.
    private static func flightCopy(
        _ index: Int, in host: UIView, source: Source, parts: HistoryMessageCell.FlightParts, fill image: UIImage?,
        cornerRadius: CGFloat
    ) -> UIView {
        let withSource = index == 0
        let bubble = parts.bubble
        let fieldRect = source.field
        let copy = UIView(frame: host.convert(bubble, from: nil))
        copy.isUserInteractionEnabled = false
        host.addSubview(copy)
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -bubble.minX, dy: -bubble.minY) }
        // The bubble's bottom and leading edge start on the field's.
        let start = CGPoint(x: fieldRect.minX - bubble.minX, y: fieldRect.maxY - bubble.maxY)
        move(copy.layer, by: start)
        /// Where a window rect sits in the copy when the flight starts.
        func atStart(_ rect: CGRect) -> CGRect { local(rect).offsetBy(dx: -start.x, dy: -start.y) }

        let content = UIView(frame: copy.bounds)
        copy.addSubview(content)
        let fill = UIImageView(image: image)
        fill.frame = copy.bounds
        content.addSubview(fill)
        let fieldStart = CGRect(x: 0, y: bubble.height - fieldRect.height, width: fieldRect.width, height: fieldRect.height)
        // What the bubble holds stays inside its growing shape; the reply panel's pieces fly outside it.
        let clip = CALayer()
        clip.backgroundColor = UIColor.black.cgColor
        clip.frame = content.bounds
        content.layer.mask = clip
        animateFrame(clip, from: fieldStart)
        animateFrame(fill.layer, from: fieldStart)
        fade(fill.layer, from: 0, to: 1, duration: 0.1)
        if withSource {
            let fieldCopy = source.fieldCopy
            fieldCopy.frame = CGRect(x: 0, y: 0, width: bubble.width - DiguesMetrics.Bubble.tailProtrusion, height: bubble.height)
            content.addSubview(fieldCopy)
            animateFrame(fieldCopy.layer, from: fieldStart)
            // Only the capsule: the snapshot's corners hold the wallpaper it covered.
            fieldCopy.layer.masksToBounds = true
            fieldCopy.layer.cornerCurve = .continuous
            fieldCopy.layer.cornerRadius = cornerRadius
            curve(
                fieldCopy.layer, "cornerRadius", from: min(fieldRect.height / 2, composerRadius) - cornerRadius,
                timing: DiguesHistoryMotion.sendVertical)
            fade(fieldCopy.layer, from: 1, to: 0, duration: 0.15)
        }

        // The typed text: its first line on the bubble's when it fits one line, otherwise their last lines.
        let oneLine = parts.text.height < parts.lineHeight * 1.5
        let typedAt = CGPoint(
            x: source.typed.x - start.x,
            y: (oneLine ? source.typed.y : source.typedBottom - parts.text.height) - start.y)
        let textOffset = CGPoint(x: typedAt.x - parts.text.minX, y: typedAt.y - parts.text.minY)

        let body = parts.body.views[index]
        body.frame = local(parts.body.frame)
        content.addSubview(body)
        curve(body.layer, "position", from: textOffset, timing: DiguesHistoryMotion.sendVertical)
        if oneLine {
            fade(body.layer, from: 0, to: 1, duration: 0.08)
            if withSource {
                let inputCopy = source.inputCopy
                inputCopy.frame = atStart(source.input)
                content.addSubview(inputCopy)
                let target = inputCopy.layer.position
                inputCopy.layer.position = CGPoint(x: target.x - textOffset.x, y: target.y - textOffset.y)
                move(inputCopy.layer, by: textOffset)
                fade(inputCopy.layer, from: 1, to: 0, duration: 0.1)
            }
        }

        if let header = parts.header {
            let view = header.views[index]
            view.frame = local(header.frame)
            content.addSubview(view)
            curve(view.layer, "position", from: textOffset, timing: DiguesHistoryMotion.sendVertical)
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
                    curve(view.layer, "position", from: textOffset, timing: DiguesHistoryMotion.sendVertical)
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
        current.landing.cancel()
        current.row.layer.removeAnimation(forKey: hiddenKey)
        for copy in current.copies {
            if let clip = copy.superview as? Clip { clip.removeFromSuperview() }
            copy.removeFromSuperview()
        }
    }

    // MARK: Pieces

    /// The window's area under the navigation bar, where the copy over the composer flies.
    private final class Clip: UIView {}

    private static func setControlsHidden(_ hidden: Bool, input: UIView, in window: UIWindow) {
        input.isHidden = hidden
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { capture.hidesControls = hidden }
        window.layoutIfNeeded()
    }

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
    private static func background(
        size: CGSize, position: BubbleMergePosition, theme: DiguesTheme, radius: CGFloat
    ) -> UIImage? {
        let renderer = ImageRenderer(
            content: BubbleBackground(direction: .outgoing, position: position)
                .frame(width: size.width, height: size.height)
                .environment(\.diguesTheme, theme)
                .environment(\.bubbleCornerRadius, radius))
        renderer.scale = UITraitCollection.current.displayScale
        let cap = radius + 1
        return renderer.uiImage?.resizableImage(
            withCapInsets: UIEdgeInsets(
                top: cap, left: cap, bottom: cap, right: cap + DiguesMetrics.Bubble.tailProtrusion),
            resizingMode: .stretch)
    }

    // MARK: Motion

    /// Additive move from `offset` to the layer's place: vertical curve for y, horizontal for x.
    private static func move(_ layer: CALayer, by offset: CGPoint) {
        curve(layer, "position.y", from: offset.y, timing: DiguesHistoryMotion.sendVertical)
        curve(layer, "position.x", from: offset.x, timing: DiguesHistoryMotion.sendHorizontal)
    }

    /// A frame change split like the send itself: widths and x on the horizontal curve, heights and y on the vertical.
    private static func animateFrame(_ layer: CALayer, from rect: CGRect) {
        let to = layer.frame
        curve(layer, "position.x", from: rect.midX - to.midX, timing: DiguesHistoryMotion.sendHorizontal)
        curve(layer, "position.y", from: rect.midY - to.midY, timing: DiguesHistoryMotion.sendVertical)
        curve(layer, "bounds.size.width", from: rect.width - to.width, timing: DiguesHistoryMotion.sendHorizontal)
        curve(layer, "bounds.size.height", from: rect.height - to.height, timing: DiguesHistoryMotion.sendVertical)
    }

    private static func curve(_ layer: CALayer, _ keyPath: String, from: CGFloat, timing: CAMediaTimingFunction) {
        layer.add(
            DiguesHistoryMotion.curve(keyPath: keyPath, from: from, duration: DiguesHistoryMotion.sendDuration, timing: timing),
            forKey: "send.\(keyPath)")
    }

    private static func curve(_ layer: CALayer, _ keyPath: String, from: CGPoint, timing: CAMediaTimingFunction) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = CGPoint.zero
        animation.isAdditive = true
        animation.duration = DiguesHistoryMotion.sendDuration
        animation.timingFunction = timing
        layer.add(animation, forKey: "send.\(keyPath)")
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
