import Chatmail
import SwiftUI
import UIKit

final class HistoryMessageCell: UICollectionViewCell {
    var item: HistoryItem?
    private var highlight: UIView?
    private weak var marker: HistoryBubbleMarker.Marker?

    var message: ChatMessage? {
        guard case let .message(message, _, _, _, _, _) = item else { return nil }
        return message
    }

    var bubbleFrame: CGRect? {
        if marker == nil || marker?.isDescendant(of: contentView) != true {
            marker = findMarker(in: contentView)
        }
        return marker.map { $0.convert($0.bounds, to: contentView) }
    }

    /// The message text's frame in the content view, for the link under a long press.
    var textFrame: CGRect? {
        let text: HistoryTextMarker.Marker? = findMarker(in: contentView)
        return text.map { $0.convert($0.bounds, to: contentView) }
    }

    /// The URL under `point` (content view coordinates) in the message text, if any.
    func link(at point: CGPoint) -> URL? {
        guard let message, let frame = textFrame, frame.contains(point) else { return nil }
        let text = message.text.isEmpty ? (message.fileName ?? "") : message.text
        return MessageLinks.link(
            at: CGPoint(x: point.x - frame.minX, y: point.y - frame.minY), in: text, width: frame.width,
            fontSize: DiguesTypography.scaled(DiguesTypography.defaultBaseSize, compatibleWith: traitCollection))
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

    func flash(theme: DiguesTheme) {
        guard let rect = bubbleFrame, case let .message(message, position, _, _, _, _) = item else { return }
        highlight?.removeFromSuperview()
        let overlay = UIView(frame: rect)
        overlay.isUserInteractionEnabled = false
        let shape = CAShapeLayer()
        shape.path =
            BubbleShape(
                direction: message.isOutgoing ? .outgoing : .incoming,
                position: message.reactionsOutsideBubble ? position.mergedBelow : position
            )
            .path(in: overlay.bounds).cgPath
        shape.fillColor =
            UIColor(message.isOutgoing ? theme.bubbles.outgoingHighlightedFill : theme.bubbles.incomingHighlightedFill)
            .withAlphaComponent(0.45).cgColor
        overlay.layer.addSublayer(shape)
        contentView.addSubview(overlay)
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
        for key in ["height.y", "insertion.x", "insertion.y"] { layer.removeAnimation(forKey: key) }
        contentView.layer.removeAllAnimations()
        contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
    }
}

final class HistoryReplyBadge: UIView {
    private let ring = CAShapeLayer()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 33, height: 33))
        isUserInteractionEnabled = false
        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.frame = bounds
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
        let arrow = UIImageView(
            image: UIImage(
                systemName: "arrowshape.turn.up.left.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)))
        arrow.frame = bounds
        arrow.contentMode = .center
        arrow.tintColor = .label
        addSubview(arrow)
        ring.path =
            UIBezierPath(
                arcCenter: CGPoint(x: 16.5, y: 16.5), radius: 16.5,
                startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true
            ).cgPath
        ring.fillColor = nil
        ring.lineWidth = 2 - 1 / traitCollection.displayScale
        ring.lineCap = .round
        layer.addSublayer(ring)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (badge: HistoryReplyBadge, _) in badge.colorRing() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        colorRing()
    }

    /// A layer colour doesn't follow the appearance by itself.
    private func colorRing() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }

    func update(progress: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fraction = min(1, progress)
        let scale = 0.65 + 0.35 * min(1, 1.2 * fraction)
        layer.sublayerTransform = CATransform3DMakeScale(scale, scale, 1)
        ring.strokeEnd = fraction
        CATransaction.commit()
        alpha = min(1, progress)
    }

    func pop() {
        let wave = CASpringAnimation(keyPath: "path")
        wave.mass = 1
        wave.stiffness = 555.027
        wave.damping = 47.118
        wave.fromValue = ring.path
        wave.toValue =
            UIBezierPath(
                arcCenter: CGPoint(x: 16.5, y: 16.5), radius: 35,
                startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true
            ).cgPath
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        wave.duration = 0.3
        fade.duration = 0.3
        group.animations = [wave, fade]
        group.duration = 0.3
        ring.opacity = 0
        ring.add(group, forKey: "threshold")
        UIView.animate(
            withDuration: 0.2,
            animations: { self.transform = CGAffineTransform(scaleX: 1.1, y: 1.1) },
            completion: { _ in UIView.animate(withDuration: 0.15) { self.transform = .identity } }
        )
    }
}
