import Chatmail
import SwiftUI
import UIKit

/// Parts of a row hidden while a copy stands in for them: a received group row's avatar, and a sent text's bubble
/// fill, date and quote while its flight takes them apart.
@MainActor @Observable
final class RowEntrance {
    var avatarHidden = false
    var fillHidden = false
    var metaHidden = false
    var quoteTextHidden = false
    var quoteBackgroundHidden = false
    /// Album tiles (by message id) whose sent picture is still flying in.
    var hiddenAlbumTiles: Set<Int> = []
}

final class HistoryMessageCell: UICollectionViewCell {
    var item: HistoryItem?
    let entrance = RowEntrance()
    private var avatarCopy: UIView?
    private var entranceEnd: Task<Void, Never>?
    private var highlight: UIView?
    private weak var marker: HistoryBubbleMarker.Marker?
    private var selectionBadge: HistorySelectionBadge?
    private var showsSelection = false
    private var isMessageSelected = false
    private static let selectionShift: CGFloat = 36
    private static let selectionLeading: CGFloat = 10

    var message: ChatMessage? {
        guard case let .message(message, _, _, _, _, _, _, _, _) = item else { return nil }
        return message
    }

    /// The album picture under `point` (content view coordinates); nil outside an album.
    func albumMessage(at point: CGPoint) -> ChatMessage? {
        guard case let .message(_, _, _, _, _, _, album, _, _) = item, !album.isEmpty else { return nil }
        let tile = (markers(in: contentView) as [AlbumTileMarker.Marker]).first {
            $0.convert($0.bounds, to: contentView).contains(point)
        }
        return album.first { $0.id == tile?.messageId }
    }

    /// Each album tile's frame in content view coordinates, by message id.
    func albumTileFrames() -> [Int: CGRect] {
        (markers(in: contentView) as [AlbumTileMarker.Marker]).reduce(into: [:]) {
            $0[$1.messageId] = $1.convert($1.bounds, to: contentView)
        }
    }

    func setHiddenAlbumTiles(_ ids: Set<Int>) {
        guard entrance.hiddenAlbumTiles != ids else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { entrance.hiddenAlbumTiles = ids }
        contentView.layoutIfNeeded()
    }

    /// The row rises into place while its avatar stays at the group's bottom, as a still copy in `container`;
    /// a new sender's avatar fades in and grows there.
    func pinAvatar(in container: UIView, newAvatar: Bool) {
        endEntrance()
        guard let marker: HistoryAvatarMarker.Marker = findMarker(in: contentView) else { return }
        let frame = marker.convert(marker.bounds, to: contentView)
        guard !frame.isEmpty,
            let copy = contentView.resizableSnapshotView(
                from: frame, afterScreenUpdates: true, withCapInsets: .zero)
        else { return }
        copy.frame = contentView.convert(frame, to: container)
        copy.isUserInteractionEnabled = false
        container.addSubview(copy)
        avatarCopy = copy
        setAvatarHidden(true)
        if newAvatar {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = DiguesHistoryMotion.avatarEntranceScale
            for animation in [fade, grow] {
                animation.toValue = 1
                animation.duration = DiguesHistoryMotion.insertionFadeDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                copy.layer.add(animation, forKey: animation.keyPath)
            }
        }
        entranceEnd = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(DiguesHistoryMotion.insertionDuration)) } catch { return }
            self?.endEntrance()
        }
    }

    /// One piece of a sent bubble, drawn `copies` times (one per flying copy), with its frame in window coordinates.
    struct FlightPiece {
        let views: [UIView]
        let frame: CGRect
    }

    /// A sent bubble taken apart for its flight, in window coordinates, each piece without the bubble fill: what sits
    /// above the text, the text and what follows it, the date, and a quote's background, author and snippet.
    struct FlightParts {
        let bubble: CGRect
        let header: FlightPiece?
        let body: FlightPiece
        let text: CGRect
        /// One line of the bubble's text, spacing included.
        let lineHeight: CGFloat
        let status: FlightPiece?
        let quote: (background: FlightPiece, title: FlightPiece?, text: FlightPiece?, image: FlightPiece?)?
    }

    nonisolated static func validFlightRects(bubble: CGRect, text: CGRect, in bounds: CGRect) -> Bool {
        guard bubble.width > 0, bubble.height > 0, text.width > 0, text.height > 0 else { return false }
        return bounds.insetBy(dx: -1, dy: -1).contains(bubble)
            && bubble.insetBy(dx: -1, dy: -1).contains(text)
            && bubble.maxX > bounds.midX
    }

    func flightParts(in window: UIWindow, copies: Int) -> FlightParts? {
        // Reused cells still hold the previous row's marker frames until the hosted SwiftUI content lays out.
        contentView.layoutIfNeeded()
        guard let bubble = bubbleFrame, let marker: HistoryTextMarker.Marker = findMarker(in: contentView) else { return nil }
        let text = marker.convert(marker.bounds, to: contentView)
        guard Self.validFlightRects(bubble: bubble, text: text, in: contentView.bounds) else { return nil }
        let font = marker.measure.flatMap { $0.length > 0 ? $0.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil }
        let lineHeight = (font?.lineHeight ?? text.height) + marker.lineSpacing
        let quoteParts = (markers(in: contentView) as [SendSourceMarker.Marker]).reduce(into: [SendSourceMarker.Kind: CGRect]()) {
            $0[$1.kind] = $1.convert($1.bounds, to: contentView)
        }
        // The first picture draws the state just set; the others repeat it from the same frame.
        func snapshot(_ rect: CGRect?) -> FlightPiece? {
            guard let rect, rect.width > 0, rect.height > 0 else { return nil }
            let views = (0..<copies).compactMap { index in
                contentView.resizableSnapshotView(from: rect, afterScreenUpdates: index == 0, withCapInsets: .zero)
            }
            return views.count == copies ? FlightPiece(views: views, frame: contentView.convert(rect, to: window)) : nil
        }
        hide(fill: true)
        let statusMarker: HistoryStatusMarker.Marker? = findMarker(in: contentView)
        let status = snapshot(statusMarker.map { $0.convert($0.bounds, to: contentView) })
        hide(fill: true, meta: true, quoteText: true, quoteBackground: true)
        let header = snapshot(CGRect(x: bubble.minX, y: bubble.minY, width: bubble.width, height: text.minY - bubble.minY))
        let body = snapshot(CGRect(x: bubble.minX, y: text.minY, width: bubble.width, height: bubble.maxY - text.minY))
        var quote: (background: FlightPiece, title: FlightPiece?, text: FlightPiece?, image: FlightPiece?)?
        if let backgroundRect = quoteParts[.quoteBackground] {
            hide(fill: true, meta: true, quoteText: true)
            let background = snapshot(backgroundRect)
            hide(fill: true, meta: true, quoteBackground: true)
            if let background {
                quote = (
                    background, snapshot(quoteParts[.quoteTitle]), snapshot(quoteParts[.quoteText]),
                    snapshot(quoteParts[.quoteImage])
                )
            }
        }
        hide()
        guard let body else { return nil }
        return FlightParts(
            bubble: contentView.convert(bubble, to: window), header: header, body: body,
            text: contentView.convert(text, to: window), lineHeight: lineHeight, status: status, quote: quote)
    }

    private func hide(fill: Bool = false, meta: Bool = false, quoteText: Bool = false, quoteBackground: Bool = false) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            entrance.fillHidden = fill
            entrance.metaHidden = meta
            entrance.quoteTextHidden = quoteText
            entrance.quoteBackgroundHidden = quoteBackground
        }
        contentView.layoutIfNeeded()
    }

    /// Puts the avatar back in the row; safe to call when no entrance runs.
    func endEntrance() {
        entranceEnd?.cancel()
        entranceEnd = nil
        guard let copy = avatarCopy else { return }
        avatarCopy = nil
        setAvatarHidden(false)
        copy.removeFromSuperview()
    }

    private func setAvatarHidden(_ hidden: Bool) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { entrance.avatarHidden = hidden }
        // Draw it now, in the same frame as the copy appearing or leaving.
        contentView.layoutIfNeeded()
    }

    var bubbleFrame: CGRect? {
        if marker == nil || marker?.isDescendant(of: contentView) != true {
            marker = findMarker(in: contentView)
        }
        return marker.map { $0.convert($0.bounds, to: contentView) }
    }

    /// The URL under `point` (content view coordinates) in the message text, if any.
    func link(at point: CGPoint) -> URL? {
        for marker in markers(in: contentView) as [HistoryTextMarker.Marker] {
            let frame = marker.convert(marker.bounds, to: contentView)
            guard frame.contains(point), let measure = marker.measure else { continue }
            return MessageLinks.link(
                at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY), in: measure,
                width: frame.width, lineSpacing: marker.lineSpacing)
        }
        return nil
    }

    private func markers<Marker: UIView>(in view: UIView) -> [Marker] {
        if let marker = view as? Marker { return [marker] }
        return view.subviews.flatMap { markers(in: $0) as [Marker] }
    }

    private func findMarker<Marker: UIView>(in view: UIView) -> Marker? {
        if let marker = view as? Marker { return marker }
        for child in view.subviews {
            if let marker: Marker = findMarker(in: child) { return marker }
        }
        return nil
    }

    func setExtracted(_ rect: CGRect?) {
        guard let rect else {
            contentView.layer.mask = nil
            return
        }
        let mask = CAShapeLayer()
        let path = UIBezierPath(rect: contentView.bounds)
        path.append(UIBezierPath(rect: rect))
        mask.fillRule = .evenOdd
        mask.path = path.cgPath
        contentView.layer.mask = mask
    }

    func flash(theme: DiguesTheme, cornerRadius: CGFloat, modern: Bool = false) {
        guard let rect = bubbleFrame else { return }
        highlight?.removeFromSuperview()
        // The hosting configuration owns contentView. Its sibling uses the same visual rect and vertical flip.
        let overlay = UIView(frame: contentView.convert(rect, to: self))
        overlay.transform = CGAffineTransform(scaleX: 1, y: contentView.transform.d)
        overlay.isUserInteractionEnabled = false
        let shape = CAShapeLayer()
        let fill: Color
        switch item {
        case .message(let message, let position, _, _, _, _, let album, let burstPosition, _):
            let effectivePosition = modern ? burstPosition : position
            let hasOutsideReactions =
                modern
                ? !(album.isEmpty ? [message] : album).allSatisfy { $0.reactions?.reactions.isEmpty ?? true }
                : message.reactionsOutsideBubble(album: album)
            let shapePosition = !modern && hasOutsideReactions ? effectivePosition.mergedBelow : effectivePosition
            let auxRadius: CGFloat = modern ? 4 : DiguesMetrics.Bubble.auxiliaryRadius
            let tailWidth: CGFloat = modern ? 0 : DiguesMetrics.Bubble.tailProtrusion
            shape.path =
                BubbleShape(
                    direction: message.isOutgoing ? .outgoing : .incoming,
                    position: shapePosition,
                    mainRadius: cornerRadius,
                    auxiliaryRadius: auxRadius,
                    tailWidth: tailWidth,
                    reservesTailGutter: tailWidth > 0
                ).path(in: overlay.bounds).cgPath
            fill = message.isOutgoing ? theme.bubbles.outgoingHighlightedFill : theme.bubbles.incomingHighlightedFill
        case .service:
            shape.path = UIBezierPath(roundedRect: overlay.bounds, cornerRadius: DiguesMetrics.Pills.datePillHeight / 2).cgPath
            fill = theme.accent
        default: return
        }
        shape.fillColor = UIColor(fill).withAlphaComponent(0.45).cgColor
        overlay.layer.addSublayer(shape)
        addSubview(overlay)
        highlight = overlay
        UIView.animate(withDuration: 0.3, delay: 0.7, options: [.allowUserInteraction]) {
            overlay.alpha = 0
        } completion: { _ in
            overlay.removeFromSuperview()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let selectionBadge, showsSelection {
            selectionBadge.center = CGPoint(x: Self.selectionLeading + HistorySelectionBadge.side / 2, y: bounds.midY)
        }
    }

    func setSelection(active: Bool, selected: Bool, theme: DiguesTheme, animated: Bool) {
        guard case let .message(message, _, _, _, _, _, _, _, _) = item else {
            showsSelection = false
            isMessageSelected = false
            selectionBadge?.removeFromSuperview()
            selectionBadge = nil
            contentView.layer.sublayerTransform = CATransform3DIdentity
            return
        }
        let modeChanged = showsSelection != active
        showsSelection = active
        contentView.isUserInteractionEnabled = !active
        let shift: CGFloat = active && !message.isOutgoing ? Self.selectionShift : 0
        let previousTransform = contentView.layer.sublayerTransform
        let targetTransform = shift == 0 ? CATransform3DIdentity : CATransform3DMakeTranslation(shift, 0, 0)
        func animateShift() {
            contentView.layer.sublayerTransform = targetTransform
            guard animated && modeChanged, !CATransform3DEqualToTransform(previousTransform, targetTransform) else { return }
            let slide = CABasicAnimation(keyPath: "sublayerTransform")
            slide.fromValue = NSValue(caTransform3D: previousTransform)
            slide.toValue = NSValue(caTransform3D: targetTransform)
            slide.duration = 0.2
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            contentView.layer.add(slide, forKey: "selection.shift")
        }
        if active {
            let badge: HistorySelectionBadge
            if let existing = selectionBadge {
                badge = existing
            } else {
                let created = HistorySelectionBadge()
                created.transform = CGAffineTransform(scaleX: 1, y: -1)
                addSubview(created)
                selectionBadge = created
                badge = created
            }
            let targetCenter = CGPoint(x: Self.selectionLeading + HistorySelectionBadge.side / 2, y: bounds.midY)
            badge.setSelected(selected, theme: theme, animated: animated && !modeChanged && isMessageSelected != selected)
            isMessageSelected = selected
            animateShift()
            if animated && modeChanged {
                badge.center = CGPoint(x: targetCenter.x - 42, y: bounds.midY)
                badge.alpha = 0
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    badge.center = targetCenter
                    badge.alpha = 1
                }
            } else {
                badge.center = targetCenter
                badge.alpha = 1
            }
        } else {
            isMessageSelected = false
            animateShift()
            guard let badge = selectionBadge else { return }
            if animated && modeChanged {
                let exitX = badge.center.x - 42
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    badge.center = CGPoint(x: exitX, y: self.bounds.midY)
                    badge.alpha = 0
                } completion: { [weak self, weak badge] _ in
                    guard let self, !self.showsSelection, let badge else { return }
                    badge.removeFromSuperview()
                    if self.selectionBadge === badge { self.selectionBadge = nil }
                }
            } else {
                badge.removeFromSuperview()
                selectionBadge = nil
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        marker = nil
        item = nil
        showsSelection = false
        isMessageSelected = false
        contentView.isUserInteractionEnabled = true
        selectionBadge?.removeFromSuperview()
        selectionBadge = nil
        endEntrance()
        highlight?.removeFromSuperview()
        setExtracted(nil)
        layer.mask = nil
        layer.removeAnimation(forKey: "height.y")
        for key in layer.animationKeys() ?? [] where key.hasPrefix("insertion.") { layer.removeAnimation(forKey: key) }
        contentView.layer.removeAllAnimations()
        contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
        contentView.layer.sublayerTransform = CATransform3DIdentity
    }
}

/// The reply circle behind a swiped row: the date pill's fill, shown only through a ring that draws with the swipe and a
/// disc that fills in, then a wave and a solid fill once the reply is armed.
final class HistoryReplyBadge: UIView {
    private static let side: CGFloat = 33
    private let ring = CAShapeLayer()
    private let fill = CAShapeLayer()
    private let semiFill = CAShapeLayer()
    private let shapes = UIView()
    private let arrow = UIImageView()
    private var armed = false

    init(theme: DiguesTheme) {
        let side = Self.side
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        isUserInteractionEnabled = false
        let background = UIVisualEffectView(
            effect: theme.datePillBlurs || theme.datePillInvertedPattern ? UIBlurEffect(style: .systemUltraThinMaterial) : nil)
        background.frame = bounds.insetBy(dx: -22, dy: -22)
        if !theme.datePillInvertedPattern { background.contentView.backgroundColor = UIColor(theme.bubbles.datePillBackground) }
        addSubview(background)

        shapes.frame = background.bounds
        let disc = CGRect(x: 22, y: 22, width: side, height: side)
        ring.frame = disc.insetBy(dx: -20, dy: -20)
        ring.path = Self.circle(in: ring.bounds, radius: side / 2)
        ring.fillColor = nil
        ring.strokeColor = UIColor.white.cgColor
        ring.lineCap = .round
        ring.strokeEnd = 0
        fill.frame = disc
        fill.fillColor = nil
        fill.strokeColor = UIColor.white.cgColor
        fill.isHidden = true
        semiFill.frame = disc
        semiFill.path = UIBezierPath(ovalIn: semiFill.bounds).cgPath
        semiFill.fillColor = UIColor(white: 1, alpha: 0.6).cgColor
        semiFill.opacity = 0
        [ring, fill, semiFill].forEach(shapes.layer.addSublayer)
        background.mask = shapes

        arrow.image = UIImage(
            systemName: "arrowshape.turn.up.left.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15))
        arrow.frame = bounds
        arrow.contentMode = .center
        arrow.tintColor = UIColor(theme.bubbles.pillText)
        arrow.alpha = 0
        addSubview(arrow)
        layer.allowsGroupOpacity = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let width = 2 - 1 / traitCollection.displayScale
        ring.lineWidth = width
        if !armed { fill.lineWidth = width }
    }

    private static func circle(in bounds: CGRect, radius: CGFloat) -> CGPath {
        UIBezierPath(
            arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius,
            startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true
        ).cgPath
    }

    /// `progress` is the swipe over the reply distance; at 1 the reply is armed.
    func update(progress: CGFloat) {
        let progress = max(0, min(1, progress))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let icon = armed ? progress : min(1, progress * 1.2)
        let scale = armed ? progress : 0.65 + icon * 0.35
        if armed { shapes.alpha = progress } else { ring.strokeEnd = progress }
        semiFill.opacity = Float(progress)
        layer.sublayerTransform = CATransform3DMakeScale(scale, scale, 1)
        arrow.alpha = icon
        arrow.transform = CGAffineTransform(scaleX: icon, y: icon)
        CATransaction.commit()
        if progress == 1 { arm() }
    }

    private func arm() {
        guard !armed else { return }
        armed = true
        UIView.animate(
            withDuration: 0.2, animations: { self.transform = CGAffineTransform(scaleX: 1.1, y: 1.1) },
            completion: { _ in UIView.animate(withDuration: 0.15) { self.transform = .identity } })

        let wavePath = Self.circle(in: ring.bounds, radius: 35)
        let wave = CASpringAnimation(keyPath: "path")
        wave.fromValue = ring.path
        wave.toValue = wavePath
        wave.stiffness = 555.027
        wave.damping = 47.118
        let thin = CABasicAnimation(keyPath: "lineWidth")
        thin.fromValue = ring.lineWidth
        thin.toValue = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [wave, thin, fade]
        for animation in [wave, thin, fade, group] { animation.duration = 0.3 }
        ring.path = wavePath
        ring.lineWidth = 0
        ring.opacity = 0
        ring.add(group, forKey: "wave")

        // A thick stroke around a smaller circle grows inward into a solid disc.
        let solid = UIBezierPath(ovalIn: fill.bounds.insetBy(dx: 9, dy: 9)).cgPath
        let outline = UIBezierPath(ovalIn: fill.bounds).cgPath
        let grow = CABasicAnimation(keyPath: "lineWidth")
        grow.fromValue = fill.lineWidth
        grow.toValue = 18
        let shrink = CABasicAnimation(keyPath: "path")
        shrink.fromValue = outline
        shrink.toValue = solid
        let solidify = CAAnimationGroup()
        solidify.animations = [grow, shrink]
        for animation in [grow, shrink, solidify] { animation.duration = 0.3 }
        fill.isHidden = false
        fill.path = solid
        fill.lineWidth = 18
        fill.add(solidify, forKey: "fill")
    }
}

/// Circular checkmark shown on the leading edge of each message row during multi-message selection.
private final class HistorySelectionBadge: UIView {
    static let side: CGFloat = 28
    private static let diameter: CGFloat = 24
    private let circle = UIView()
    private let check = UIImageView()
    private var isSelected = false

    init() {
        let side = Self.side
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        isUserInteractionEnabled = false
        let inset = (side - Self.diameter) / 2
        circle.frame = CGRect(x: inset, y: inset, width: Self.diameter, height: Self.diameter)
        circle.layer.cornerRadius = Self.diameter / 2
        circle.layer.borderWidth = 1.5
        circle.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        circle.backgroundColor = UIColor.black.withAlphaComponent(0.14)
        addSubview(circle)

        check.image = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .bold))
        check.tintColor = .white
        check.contentMode = .center
        check.frame = circle.bounds
        check.alpha = 0
        circle.addSubview(check)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ selected: Bool, theme: DiguesTheme, animated: Bool) {
        let changed = isSelected != selected
        isSelected = selected
        let fill = selected ? UIColor(theme.accent) : UIColor.black.withAlphaComponent(0.14)
        let borderWidth: CGFloat = selected ? 0 : 1.5
        let apply = {
            self.circle.backgroundColor = fill
            self.circle.layer.borderWidth = borderWidth
            self.check.alpha = selected ? 1 : 0
            self.check.transform = selected ? .identity : CGAffineTransform(scaleX: 0.5, y: 0.5)
        }
        guard animated && changed else {
            apply()
            return
        }
        if selected {
            circle.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
            UIView.animate(springDuration: 0.24, bounce: 0.3) {
                self.circle.transform = .identity
                apply()
            }
        } else {
            UIView.animate(withDuration: 0.16) { apply() }
        }
    }
}
