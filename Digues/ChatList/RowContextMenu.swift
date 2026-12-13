import SwiftUI
import UIKit

/// Long-press preview and menu for a chat list row; tapping the preview commits (opens the item).
struct RowContextMenu {
    let menu: () -> UIMenu
    let preview: (_ environment: EnvironmentValues, _ onReady: @escaping () -> Void) -> UIViewController
    var waitsForReady: Bool = true
    var preferredPreviewHeight: CGFloat? = nil
    let commit: () -> Void
}
