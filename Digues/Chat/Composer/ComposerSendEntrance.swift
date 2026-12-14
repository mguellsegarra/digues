// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import QuartzCore
import SwiftUI

/// Send button entrance and exit: scales from the trailing edge on the enclosing layout curve while fading and
/// unblurring, and sweeps the send glyph diagonally inside its capsule.
struct ComposerSendEntrance: Transition {
    let reduceMotion: Bool

    /// Trailing scale anchor offset: `(46 - 2 * 3) / 2 - 3`.
    static let hiddenOffsetX: CGFloat = 17
    static let hiddenScale: CGFloat = 0.001
    static let hiddenBlur: CGFloat = 4
    static let alphaDuration: Double = 0.2
    static let blurDuration: Double = 0.18
    static let iconEntranceOffset = CGPoint(x: -22, y: 18)

    func body(content: Content, phase: TransitionPhase) -> some View {
        let hidden = !phase.isIdentity
        if reduceMotion {
            content.opacity(hidden ? 0 : 1)
        } else {
            content
                .blur(radius: hidden ? Self.hiddenBlur : 0)
                .animation(.easeInOut(duration: Self.blurDuration), value: hidden)
                .opacity(hidden ? 0 : 1)
                .animation(.easeInOut(duration: Self.alphaDuration), value: hidden)
                .scaleEffect(hidden ? Self.hiddenScale : 1)
                .offset(x: hidden ? Self.hiddenOffsetX : 0)
        }
    }

    /// Additive diagonal sweep on the paper-plane glyph layer only, on the 0.4 s layout curve.
    static func animateIconEntrance(on layer: CALayer) {
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(cgPoint: iconEntranceOffset)
        animation.toValue = NSValue(cgPoint: .zero)
        animation.isAdditive = true
        DiguesMotion.panelExpansionTiming(animation)
        layer.add(animation, forKey: "composerSendIconEntrance")
    }
}
