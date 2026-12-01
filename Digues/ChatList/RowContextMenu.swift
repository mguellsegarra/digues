import SwiftUI
import UIKit

/// Long-press preview and menu for a chat list row; tapping the preview commits (opens the item).
struct RowContextMenu {
    let menu: () -> UIMenu
    let preview: (EnvironmentValues) -> UIViewController
    let commit: () -> Void
}
