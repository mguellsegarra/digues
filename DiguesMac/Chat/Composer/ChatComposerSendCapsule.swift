import AppKit
import CoreImage

@MainActor
final class ChatComposerSendCapsule: NSButton {
    static let size = CGSize(width: 40, height: 32)
    static let inset: CGFloat = 4
    private let icon = NSImageView()
    private var symbol = ""
    private var transition = 0
    private(set) var isShown = false
    private var fill = NSColor.controlAccentColor

    init(target: AnyObject?, action: Selector) {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = Self.size.height / 2
        setAccessibilityRole(.button)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        icon.contentTintColor = .white
        icon.wantsLayer = true
        icon.setAccessibilityElement(false)
        addSubview(icon)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { isShown && super.hitTest(point) != nil ? self : nil }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, isShown else { return false }
        return sendAction(action, to: target)
    }

    override func layout() {
        super.layout()
        icon.frame = bounds
    }

    func show(symbol next: String, label: String, accent: NSColor) {
        fill = accent
        layer?.backgroundColor = accent.cgColor
        toolTip = next == "xmark" ? label : shortcutTip(label, String(localized: "Return", comment: "Keyboard key"))
        setAccessibilityLabel(label)
        icon.alphaValue = isEnabled ? 1 : 0.5
        guard next != symbol else { return }
        if isShown, !symbol.isEmpty, window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            let layer = icon.layer
        {
            let swap = CATransition()
            swap.type = .fade
            swap.duration = 0.2
            layer.add(swap, forKey: "symbolSwap")
            let grow = CABasicAnimation(keyPath: "transform")
            grow.fromValue = Self.centeredScale(0.2, layer: layer)
            grow.toValue = CATransform3DIdentity
            grow.duration = swap.duration
            layer.add(grow, forKey: "symbolScale")
        }
        symbol = next
        icon.image = NSImage(systemSymbolName: next, accessibilityDescription: nil)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        layer?.backgroundColor = fill.withAlphaComponent(0.8).cgColor
        super.mouseDown(with: event)
        layer?.backgroundColor = fill.cgColor
    }

    func setShown(_ shown: Bool, animated: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        setAccessibilityElement(shown)
        transition += 1
        let change = transition
        guard animated, let layer else {
            layer?.removeAllAnimations()
            layer?.filters = nil
            isHidden = !shown
            return
        }

        let current = layer.animation(forKey: "capsuleScale") == nil ? nil : layer.presentation()
        let small = Self.centeredScale(0.1, layer: layer)
        let scale = Self.spring(
            "transform", from: current?.transform ?? (shown ? small : CATransform3DIdentity),
            to: shown ? CATransform3DIdentity : small)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = current?.opacity ?? (shown ? 0 : 1)
        fade.toValue = shown ? 1 : 0
        fade.duration = 0.08
        for animation in [scale, fade] {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }

        isHidden = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            Task { @MainActor in
                guard let self, self.transition == change else { return }
                self.isHidden = !shown
                self.layer?.removeAnimation(forKey: "capsuleFade")
                self.layer?.removeAnimation(forKey: "capsuleScale")
                self.layer?.filters = nil
            }
        }
        layer.add(scale, forKey: "capsuleScale")
        layer.add(fade, forKey: "capsuleFade")
        if let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 0]) {
            blur.name = "soften"
            layer.filters = [blur]
            let radius = CABasicAnimation(keyPath: "filters.soften.inputRadius")
            radius.fromValue = shown ? 6 : 0
            radius.toValue = shown ? 0 : 6
            radius.duration = 0.15
            layer.add(radius, forKey: "soften")
        }
        if shown, symbol == "paperplane.fill" {
            let flight = Self.spring("position", from: CGPoint(x: -22, y: 18), to: CGPoint.zero)
            flight.isAdditive = true
            icon.layer?.add(flight, forKey: "flight")
        }
        CATransaction.commit()
    }

    private static func spring(_ key: String, from: Any, to: Any) -> CASpringAnimation {
        let motion = CASpringAnimation(keyPath: key)
        motion.mass = 1
        motion.stiffness = 555
        motion.damping = 47
        motion.fromValue = from
        motion.toValue = to
        motion.duration = motion.settlingDuration
        return motion
    }

    // AppKit owns the backing layer's anchor point; keep the centre fixed at either anchor.
    private static func centeredScale(_ factor: CGFloat, layer: CALayer) -> CATransform3D {
        var result = CATransform3DMakeScale(factor, factor, 1)
        result.m41 = (0.5 - layer.anchorPoint.x) * layer.bounds.width * (1 - factor)
        result.m42 = (0.5 - layer.anchorPoint.y) * layer.bounds.height * (1 - factor)
        return result
    }
}
