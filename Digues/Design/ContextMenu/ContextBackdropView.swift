// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import SwiftUI
import UIKit

/// Shared full-screen blur and Light/Dark dim backdrop for context menus and previews.
/// Strips the milky white tint layer from `UIBlurEffect(style: .light)` so only `gaussianBlur` + `colorSaturate`
/// remain (falling back safely to `.systemUltraThinMaterial`), while `dimColor` provides the exact Light/Dark shade.
final class ContextBackdropView: UIView {
    private var effectView: UIVisualEffectView?
    private weak var blurSublayer: CALayer?
    private var defaultBlurRadius: CGFloat = 20
    private let dimView = UIControl()
    private var usingFallbackMaterial = false
    private var isVisible = false

    var onTap: (() -> Void)?

    static let lightDimColor = UIColor(red: 0, green: 10 / 255, blue: 38 / 255, alpha: 0.2)
    static let darkDimColor = UIColor.black.withAlphaComponent(0.6)
    static let regularWidthDimColor = UIColor.black.withAlphaComponent(0.4)

    static let rowHighlightColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.15)
            : UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.2)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        dimView.alpha = 0
        dimView.addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
        addSubview(dimView)
        updateDimColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitHorizontalSizeClass.self]) { (view: Self, _) in
            view.updateDimColor()
            view.rebuildBlurIfNeeded()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        effectView?.frame = bounds
        dimView.frame = bounds
    }

    private var usesBlur: Bool {
        !UIAccessibility.isReduceTransparencyEnabled && traitCollection.horizontalSizeClass != .regular
    }

    private func updateDimColor() {
        if traitCollection.horizontalSizeClass == .regular {
            dimView.backgroundColor = Self.regularWidthDimColor
        } else {
            dimView.backgroundColor =
                traitCollection.userInterfaceStyle == .dark ? Self.darkDimColor : Self.lightDimColor
        }
    }

    private func ensureBlurView() {
        guard usesBlur else {
            effectView?.removeFromSuperview()
            effectView = nil
            return
        }
        guard effectView == nil else { return }
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .light))
        blur.isUserInteractionEnabled = false
        blur.frame = bounds
        blur.alpha = 1

        var stripped = false
        for subview in blur.subviews where subview.description.contains("VisualEffectSubview") {
            subview.isHidden = true
            stripped = true
        }
        if stripped, let sublayer = blur.layer.sublayers?.first, let filters = sublayer.filters, !filters.isEmpty {
            sublayer.backgroundColor = nil
            sublayer.isOpaque = false
            // Keep only gaussianBlur so inputRadius = 0 is a true identity with no saturation flash on open/close.
            let filtered = filters.filter { filter in
                guard let object = filter as? NSObject else { return false }
                return String(describing: object) == "gaussianBlur"
            }
            if !filtered.isEmpty {
                if let gaussian = filtered.first(where: {
                    ($0 as? NSObject).map { String(describing: $0) == "gaussianBlur" } ?? false
                }) as? NSObject,
                    let radius = gaussian.value(forKey: "inputRadius") as? CGFloat, radius > 0
                {
                    defaultBlurRadius = radius
                }
                sublayer.filters = filtered
                sublayer.setValue(0 as NSNumber, forKeyPath: "filters.gaussianBlur.inputRadius")
                blurSublayer = sublayer
                usingFallbackMaterial = false
            } else {
                blur.effect = nil
                blurSublayer = nil
                usingFallbackMaterial = true
            }
        } else {
            blur.effect = nil
            blurSublayer = nil
            usingFallbackMaterial = true
        }

        insertSubview(blur, at: 0)
        effectView = blur
    }

    private func rebuildBlurIfNeeded() {
        let wasVisible = isVisible
        effectView?.removeFromSuperview()
        effectView = nil
        blurSublayer = nil
        if wasVisible {
            ensureBlurView()
            if usingFallbackMaterial {
                effectView?.effect = UIBlurEffect(style: .systemUltraThinMaterial)
            } else {
                blurSublayer?.setValue(defaultBlurRadius as NSNumber, forKeyPath: "filters.gaussianBlur.inputRadius")
            }
        }
    }

    func setVisible(_ visible: Bool, animated: Bool, duration: TimeInterval = 0.2) {
        guard visible != isVisible || (visible && effectView == nil && usesBlur) else { return }
        isVisible = visible
        if visible { ensureBlurView() }
        let targetRadius: CGFloat = visible ? defaultBlurRadius : 0

        if !usingFallbackMaterial, let sublayer = blurSublayer {
            let keyPath = "filters.gaussianBlur.inputRadius"
            let currentRadius =
                (sublayer.presentation()?.value(forKeyPath: keyPath) as? CGFloat)
                ?? (sublayer.value(forKeyPath: keyPath) as? CGFloat)
                ?? (visible ? 0 : defaultBlurRadius)
            sublayer.removeAnimation(forKey: keyPath)
            sublayer.setValue(targetRadius as NSNumber, forKeyPath: keyPath)
            if animated {
                let anim = CABasicAnimation(keyPath: keyPath)
                anim.fromValue = currentRadius as NSNumber
                anim.toValue = targetRadius as NSNumber
                anim.duration = duration
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                sublayer.add(anim, forKey: keyPath)
            }
        }

        let apply = {
            self.dimView.alpha = visible ? 1 : 0
            if self.usingFallbackMaterial, let effectView = self.effectView {
                effectView.effect = visible ? UIBlurEffect(style: .systemUltraThinMaterial) : nil
            }
        }
        if animated {
            UIView.animate(
                withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut], animations: apply)
        } else {
            UIView.performWithoutAnimation(apply)
        }
    }
}

/// SwiftUI bridge for `ContextBackdropView`, used by `StickerPeek` so its blur and Light/Dark dim match everywhere.
struct ContextBackdropRepresentable: UIViewRepresentable {
    let visible: Bool
    let duration: TimeInterval

    func makeUIView(context: Context) -> ContextBackdropView {
        let view = ContextBackdropView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ContextBackdropView, context: Context) {
        view.setVisible(visible, animated: true, duration: duration)
    }
}

extension CALayer {
    /// Spring animation matching upstream `makeSpringAnimation` (`mass = 5, stiffness = 900, damping = 104 / 110`).
    func animateContextSpring(
        from: Any,
        to: Any,
        keyPath: String,
        duration: Double = 0.42,
        delay: Double = 0,
        damping: CGFloat = 104,
        additive: Bool = false
    ) {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.fromValue = from
        spring.toValue = to
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = damping
        spring.initialVelocity = 0
        spring.isAdditive = additive
        spring.timingFunction = CAMediaTimingFunction(name: .linear)
        let settling = spring.settlingDuration
        spring.duration = settling
        spring.speed = Float(settling / max(duration, 0.001))
        if delay > 0 {
            spring.beginTime = convertTime(CACurrentMediaTime(), from: nil) + delay
            spring.fillMode = .backwards
        }
        add(spring, forKey: additive ? nil : keyPath)
    }
}
