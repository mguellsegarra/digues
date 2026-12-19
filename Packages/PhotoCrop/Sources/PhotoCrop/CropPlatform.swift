import UIKit

public enum MediaCropOrientation: Int, Sendable { case up, left, down, right
    var rotatedCCW: Self { Self(rawValue: (rawValue + 1) % 4) ?? .up }
    public var isSideward: Bool { self == .left || self == .right }
    var rotation: CGFloat { CGFloat(rawValue) * .pi / 2 }
}

extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
}

final class HapticFeedback {
    enum Impact { case veryLight }
    var isEnabled = true
    let light = UIImpactFeedbackGenerator(style: .light)
    let selection = UISelectionFeedbackGenerator()
    func tap() {
        guard isEnabled else { return }
        selection.selectionChanged()
    }
    func prepareTap() {
        guard isEnabled else { return }
        selection.prepare()
    }
    func impact(_ style: Impact) {
        guard isEnabled else { return }
        light.impactOccurred(intensity: 0.3)
    }
    func prepareImpact(_ style: Impact) {
        guard isEnabled else { return }
        light.prepare()
    }
}

final class ConstantDisplayLinkAnimator {
    private final class Target: NSObject {
        let update: () -> Void
        init(_ update: @escaping () -> Void) { self.update = update }
        @objc func tick() { update() }
    }
    private let link: CADisplayLink
    init(update: @escaping () -> Void) {
        link = CADisplayLink(target: Target(update), selector: #selector(Target.tick))
        link.add(to: .main, forMode: .common)
    }
    var isPaused: Bool { get { link.isPaused } set { link.isPaused = newValue } }
    deinit { link.invalidate() }
}

public enum ContainedViewLayoutTransitionCurve {
    case customSpring(mass: CGFloat, stiffness: CGFloat, damping: CGFloat, initialVelocity: CGFloat)
    var timingFunction: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeInEaseOut) }
}
public enum ContainedViewLayoutTransition {
    case immediate
    case animated(duration: Double, curve: ContainedViewLayoutTransitionCurve)
    private func run(_ changes: @escaping () -> Void, _ completion: ((Bool) -> Void)? = nil) {
        switch self {
        case .immediate: changes(); completion?(true)
        case let .animated(duration, .customSpring(mass, stiffness, damping, velocity)):
            UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: damping / (2 * sqrt(mass * stiffness)), initialSpringVelocity: velocity, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes, completion: completion)
        }
    }
    func updateFrame(view: UIView, frame: CGRect, completion: ((Bool) -> Void)? = nil) { run({ view.frame = frame }, completion) }
    func setFrame(view: UIView, frame: CGRect) { updateFrame(view: view, frame: frame) }
    func setBounds(view: UIView, bounds: CGRect) { run { view.bounds = bounds } }
    func setPosition(view: UIView, position: CGPoint) { run { view.center = position } }
    func updatePosition(layer: CALayer, position: CGPoint, completion: ((Bool) -> Void)? = nil) { run({ layer.position = position }, completion) }
    func updateTransform(layer: CALayer, transform: CGAffineTransform, completion: ((Bool) -> Void)? = nil) { updateTransform(layer: layer, transform: CATransform3DMakeAffineTransform(transform), completion: completion) }
    func updateTransform(layer: CALayer, transform: CATransform3D, completion: ((Bool) -> Void)? = nil) { run({ layer.transform = transform }, completion) }
    func updateAlpha(layer: CALayer, alpha: CGFloat) { run { layer.opacity = Float(alpha) } }
}

extension CALayer {
    func animate(from: Any, to: Any, keyPath: String, timingFunction: CAMediaTimingFunction, duration: Double, completion: @escaping (Bool) -> Void) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.timingFunction = timingFunction
        play(animation, key: keyPath, duration: duration, completion: completion)
    }
    func animateKeyframes(values: [AnyObject], duration: Double, keyPath: String, completion: @escaping (Bool) -> Void) {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        play(animation, key: keyPath, duration: duration, completion: completion)
    }
    private func play(_ animation: CAAnimation, key: String, duration: Double, completion: @escaping (Bool) -> Void) {
        animation.duration = duration
        CATransaction.begin()
        CATransaction.setCompletionBlock { completion(true) }
        add(animation, forKey: key)
        CATransaction.commit()
    }
}
