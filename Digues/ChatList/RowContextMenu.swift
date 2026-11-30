import SwiftUI
import UIKit

/// Long-press preview and menu for a list row whose preview opens the item when tapped. SwiftUI's
/// `contextMenu(preview:)` has no commit action, so this installs a `UIContextMenuInteraction` on the row's
/// hosting cell (put it in the row's `.background`); the cell's own taps and swipe actions keep working.
struct RowContextMenu: UIViewRepresentable {
    var isEnabled = true
    let menu: () -> UIMenu
    let preview: (EnvironmentValues) -> UIViewController
    let commit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) {
        context.coordinator.config = self
        context.coordinator.environment = context.environment
        view.install()
    }

    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) {
        coordinator.interaction.view?.removeInteraction(coordinator.interaction)
    }

    final class Anchor: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            install()
        }

        func install() {
            guard let coordinator else { return }
            var view = superview
            while let current = view, !(current is UICollectionViewCell) { view = current.superview }
            guard let cell = view, coordinator.interaction.view !== cell else { return }
            // A reused cell may still carry the interaction of the row it showed before.
            for old in cell.interactions where (old as? UIContextMenuInteraction)?.delegate is Coordinator {
                cell.removeInteraction(old)
            }
            cell.addInteraction(coordinator.interaction)
        }
    }

    @MainActor final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var config: RowContextMenu?
        var environment = EnvironmentValues()
        lazy var interaction = UIContextMenuInteraction(delegate: self)

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let config, config.isEnabled else { return nil }
            let environment = environment
            return UIContextMenuConfiguration(
                identifier: nil,
                previewProvider: { config.preview(environment) },
                actionProvider: { _ in config.menu() })
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
            animator: any UIContextMenuInteractionCommitAnimating
        ) {
            animator.preferredCommitStyle = .dismiss
            let commit = config?.commit
            animator.addAnimations { commit?() }
        }
    }
}
