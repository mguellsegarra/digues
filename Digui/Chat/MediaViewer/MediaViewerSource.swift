import Chatmail
import SwiftUI
import UIKit

/// Where a gallery item sits on screen before the viewer opens, so it can grow out of it and shrink back.
@MainActor
struct MediaViewerSource {
    /// The media's rect in window coordinates, or nil when it is off screen.
    var frame: (ChatMessage) -> CGRect?
    /// Hides the source while the viewer shows it (GalleryUI hides the bubble's media during the transition).
    var setHidden: (ChatMessage, Bool) -> Void
    /// Flies the bubble's own drawing (corners, border, date) between `expanded` (window coordinates) and the
    /// bubble, inside the chat under its bars and composer like GalleryUI's transition surface. Core Animation runs
    /// it, so a busy main thread doesn't stall it. Returns what removes it; nil when the bubble is off screen.
    var flyBubble: (_ message: ChatMessage, _ expanded: CGRect, _ closing: Bool) -> (() -> Void)?

    /// Finds visible history cells in the key window.
    static let history = MediaViewerSource(
        frame: { message in
            guard let (cell, rect) = locate(message), let window = cell.window else { return nil }
            return cell.contentView.convert(rect, to: window)
        },
        setHidden: { message, hidden in
            guard let (cell, rect) = locate(message) else { return }
            cell.setExtracted(hidden ? rect : nil)
        },
        flyBubble: { message, expanded, closing in
            guard let (cell, rect) = locate(message), let list = cell.superview, let surface = list.superview else {
                return nil
            }
            let copy = UIImageView(
                image: UIGraphicsImageRenderer(bounds: rect).image { _ in
                    cell.contentView.drawHierarchy(in: cell.contentView.bounds, afterScreenUpdates: false)
                })
            let bubble = cell.contentView.convert(rect, to: surface)
            let full = surface.convert(expanded, from: nil)
            copy.frame = closing ? full : bubble
            copy.alpha = closing ? 0 : 1
            surface.insertSubview(copy, aboveSubview: list)
            // GalleryUI's 0.25 s curve; the copy shows within 0.025 s on a close and fades out over an open.
            let flight = UIViewPropertyAnimator(
                duration: 0.25, controlPoint1: CGPoint(x: 0.38, y: 0.7), controlPoint2: CGPoint(x: 0.125, y: 1)
            ) { copy.frame = closing ? bubble : full }
            flight.startAnimation()
            UIView.animate(withDuration: closing ? 0.025 : 0.25, delay: 0, options: .curveLinear) {
                copy.alpha = closing ? 1 : 0
            }
            return {
                flight.stopAnimation(true)
                copy.removeFromSuperview()
            }
        })

    /// The media part of the bubble: a caption below the picture is not part of the transition.
    private static func locate(_ message: ChatMessage) -> (HistoryMessageCell, CGRect)? {
        guard let window = UIApplication.shared.activeWindow,
            let cell = find(message.id, in: window), var rect = cell.bubbleFrame
        else { return nil }
        if !message.text.isEmpty, message.dimensionsWidth > 0, message.dimensionsHeight > 0 {
            rect.size.height = min(rect.height, rect.width * CGFloat(message.dimensionsHeight) / CGFloat(message.dimensionsWidth))
        }
        return (cell, rect)
    }

    private static func find(_ id: Int, in view: UIView) -> HistoryMessageCell? {
        if let cell = view as? HistoryMessageCell, cell.message?.id == id, !cell.isHidden { return cell }
        for child in view.subviews {
            if let cell = find(id, in: child) { return cell }
        }
        return nil
    }
}

/// Presents the viewer over the chat without UIKit's slide, so it can grow out of the bubble.
/// SwiftUI's fullScreenCover with animations disabled loses touch input, so this goes through UIKit.
@MainActor
enum MediaViewerPresenter {
    static func present<Content: View>(_ content: (_ close: @escaping () -> Void) -> Content) {
        guard let top = UIApplication.shared.topViewController else { return }
        let host = UIHostingController<AnyView>(rootView: AnyView(EmptyView()))
        host.rootView = AnyView(content { [weak host] in host?.dismiss(animated: false) })
        host.modalPresentationStyle = .overFullScreen
        host.modalPresentationCapturesStatusBarAppearance = true
        host.view.backgroundColor = .clear
        // Over full screen keeps the chat underneath in the accessibility tree; VoiceOver must stay in the viewer.
        host.view.accessibilityViewIsModal = true
        UIApplication.shared.dismissKeyboard()
        top.present(host, animated: false)
    }
}
