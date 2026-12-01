import AppKit

/// `-DiguesSnapshot`: once the content is ready, puts the window behind every other window and off the visible
/// screens, prints its number for `screencapture -l` and quits after a few seconds. Checks never take the screen.
@MainActor
enum Snapshot {
    static let isEnabled: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-DiguesSnapshot")
        #else
            false
        #endif
    }()

    static func run(_ controller: MainWindowController) {
        controller.onContentReady = { [weak controller] in
            guard let window = controller?.window else { return }
            let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
            window.setFrameOrigin(NSPoint(x: right + 2000, y: 0))
            window.orderBack(nil)
            print("window \(window.windowNumber)")
            fflush(stdout)
            Task { @MainActor in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                exit(0)
            }
        }
    }
}
