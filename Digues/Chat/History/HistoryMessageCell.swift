import Chatmail
import SwiftUI
import UIKit

final class HistoryMessageCell: UICollectionViewCell {
    var item: HistoryItem?
    private var highlight: UIView?
    private weak var marker: HistoryBubbleMarker.Marker?

    var message: ChatMessage? {
        guard case let .message(message, _, _, _, _, _, _) = item else { return nil }
        return message
    }

    /// The album picture under `point` (content view coordinates); nil outside an album.
    func albumMessage(at point: CGPoint) -> ChatMessage? {
        guard case let .message(_, _, _, _, _, _, album) = item, !album.isEmpty else { return nil }
        let tile = (markers(in: contentView) as [AlbumTileMarker.Marker]).first {
            $0.convert($0.bounds, to: contentView).contains(point)
        }
        return album.first { $0.id == tile?.messageId }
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

    func flash(theme: DiguesTheme, cornerRadius: CGFloat) {
        guard let rect = bubbleFrame else { return }
        highlight?.removeFromSuperview()
        // The hosting configuration owns contentView. Its sibling uses the same visual rect and vertical flip.
        let overlay = UIView(frame: contentView.convert(rect, to: self))
        overlay.transform = CGAffineTransform(scaleX: 1, y: contentView.transform.d)
        overlay.isUserInteractionEnabled = false
        let shape = CAShapeLayer()
        let fill: Color
        switch item {
        case .message(let message, let position, _, _, _, _, let album):
            shape.path =
                BubbleShape(
                    direction: message.isOutgoing ? .outgoing : .incoming,
                    position: message.reactionsOutsideBubble(album: album) ? position.mergedBelow : position,
                    mainRadius: cornerRadius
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

    override func prepareForReuse() {
        super.prepareForReuse()
        marker = nil
        item = nil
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
