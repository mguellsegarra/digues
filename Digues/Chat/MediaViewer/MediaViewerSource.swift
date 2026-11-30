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
    /// The media as the bubble draws it (corners, border, date), flown under the picture so the flight lands on it.
    var snapshot: (ChatMessage) -> UIImage?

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
        snapshot: { message in
            guard let (cell, rect) = locate(message) else { return nil }
            return UIGraphicsImageRenderer(bounds: rect).image { _ in
                cell.contentView.drawHierarchy(in: cell.contentView.bounds, afterScreenUpdates: false)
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
