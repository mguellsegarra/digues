import UIKit

/// Applies or clears UIKit's secure-text layer redaction on a view so screenshots, screen recordings,
/// and the App Switcher capture it blank while keeping it visible on screen.
@MainActor
enum ScreenshotBlocking {
    static func setBlocksScreenshots(_ blocksScreenshots: Bool, of view: UIView) {
        #if DEBUG
            if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
                return
            }
        #endif

        let textField = UITextField()
        guard
            let canvasView = textField.subviews.first,
            String(describing: type(of: canvasView)).contains("TextLayoutCanvasView")
        else {
            assertionFailure("Missing expected TextLayoutCanvasView for screenshot blocking")
            return
        }

        // Swap the target view's layer into the text field's canvas view, flip isSecureTextEntry
        // to apply/clear the secure redaction flag on that layer, then restore the canvas layer.
        let canvasLayer = canvasView.layer
        let layerDelegate = view.layer.delegate as AnyObject?

        canvasView.setValue(view.layer, forKey: "layer")
        textField.isSecureTextEntry = !blocksScreenshots
        textField.isSecureTextEntry = blocksScreenshots
        canvasView.setValue(canvasLayer, forKey: "layer")

        assert(view.layer.delegate as AnyObject? === layerDelegate)
    }
}
