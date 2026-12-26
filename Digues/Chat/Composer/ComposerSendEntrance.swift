// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import SwiftUI

/// Send button entrance and exit: scales from the trailing edge on the enclosing layout curve while fading and
/// unblurring.
struct ComposerSendEntrance: Transition {
    let reduceMotion: Bool

    /// Trailing scale anchor offset: `(46 - 2 * 3) / 2 - 3`.
    static let hiddenOffsetX: CGFloat = 17
    static let hiddenScale: CGFloat = 0.001
    static let hiddenBlur: CGFloat = 4
    static let alphaDuration: Double = 0.2
    static let blurDuration: Double = 0.18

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
}
