import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var windowController: MainWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // A snapshot run shows no Dock icon and never becomes the active app.
        if Snapshot.isEnabled { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        let controller = MainWindowController(model: model)
        windowController = controller
        if Snapshot.isEnabled {
            // No scene phase: core's network stays off and nothing asks for permissions.
            Snapshot.run(controller)
        } else {
            // AppModel leaves the network alone until a phase is known, so report the first one here.
            model.scenePhaseChanged(NSApp.isActive ? .active : .inactive)
            controller.showWindow(nil)
        }
        Task { await model.start() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !Snapshot.isEnabled else { return }
        model.scenePhaseChanged(.active)
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard !Snapshot.isEnabled else { return }
        model.scenePhaseChanged(.inactive)
    }

    /// Closing the window keeps the network and notifications running; the Dock icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { windowController?.showWindow(nil) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { _ = model.open(url) }
    }
}
