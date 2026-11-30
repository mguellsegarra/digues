import QuartzCore
import UIKit

/// Chat history motion (bubble send transition and list insertion).
@MainActor
enum DiguesHistoryMotion {
    /// Send transition: 0.3s, vertical and horizontal bezier curves of the send transition.
    static let sendDuration: CFTimeInterval = 0.3
    static let sendVertical = CAMediaTimingFunction(controlPoints: 0.19919472913616398, 0.010644531250000006,
                                                    0.27920937042459737, 0.91025390625)
    static let sendHorizontal = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
    /// List insertion duration with its `.spring` curve; a new item starts 1.6 heights below its slot.
    static let insertionDuration: CFTimeInterval = 0.4
    static let insertionOffsetFactor: CGFloat = 1.6
    /// Row height changes (a link preview arriving, an edit) use the same list spring.
    static let heightChange: TimeInterval = 0.4

    /// Spring timing (mass 3, stiffness 1000, damping 500), time-scaled to `duration`.
    static func listSpring(keyPath: String, from: CGFloat, duration: CFTimeInterval) -> CAAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 3
        spring.stiffness = 1000
        spring.damping = 500
        spring.fromValue = from
        spring.toValue = 0
        spring.isAdditive = true
        spring.duration = spring.settlingDuration
        spring.speed = Float(spring.settlingDuration / duration)
        return spring
    }

    static func curve(keyPath: String, from: CGFloat, duration: CFTimeInterval, timing: CAMediaTimingFunction) -> CAAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = 0
        animation.isAdditive = true
        animation.duration = duration
        animation.timingFunction = timing
        return animation
    }
}
