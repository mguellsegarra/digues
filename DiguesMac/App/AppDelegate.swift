import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, DiguesMenuActions {
    private let model = AppModel(withAccountRemoval: ChatComposition.withAccountRemoval)
    private var windowController: MainWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // A snapshot run shows no Dock icon and never becomes the active app.
        if Snapshot.isEnabled { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = MacAppIcon.image(for: MacAppIcon.selected())
        _ = Updates.controller
        NSApp.mainMenu = MainMenu.make()
        let controller = MainWindowController(model: model)
        windowController = controller
        MacChatAppearance.shared.start()

        model.onActivateForNotification = { [weak self] in
            guard let self, !Snapshot.isEnabled else { return }
            self.windowController?.showWindow(nil)
            self.windowController?.window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }

        if Snapshot.isEnabled {
            // Without a scene phase core's network stays off and nothing asks for permissions.
            if Snapshot.usesNetwork { model.scenePhaseChanged(.active) }
            Snapshot.run(controller)
        } else {
            // AppModel leaves the network alone until a phase is known, so report the first one here.
            PowerSaving.shared.onBackgroundUpdatesChange = { [weak self] in self?.syncActivity(active: NSApp.isActive) }
            syncActivity(active: NSApp.isActive)
            controller.showWindow(nil)
        }
        Task {
            await BackupSettingsViewController.sweepLeftovers()
            await ICloudProfile.sweepLeftovers()
        }
        Task { await model.start() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !Snapshot.isEnabled else { return }
        MacPrivacyCover.hide()
        model.scenePhaseChanged(.active)
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard !Snapshot.isEnabled else { return }
        MacPrivacyCover.show()
        syncActivity(active: false)
    }

    private func syncActivity(active: Bool) {
        model.scenePhaseChanged(active ? .active : PowerSaving.shared.allows(.backgroundUpdates) ? .inactive : .background)
    }

    /// Closing the window keeps the network and notifications running; the Dock icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { windowController?.showWindow(nil) }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        var handled = false
        for url in urls where model.open(url) { handled = true }
        if handled, !Snapshot.isEnabled {
            windowController?.showWindow(nil)
            windowController?.window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Snapshot.isEnabled else { return .terminateNow }
        Task { @MainActor in
            let canQuit = await Self.canQuit(confirmDiscard: confirmDiscardOnQuit)
            if canQuit {
                await model.calls.endBeforeQuitting()
                await BackupSettingsViewController.runningExport?.value
            }
            sender.reply(toApplicationShouldTerminate: canQuit)
        }
        return .terminateLater
    }

    static func canQuit(confirmDiscard: () -> Bool) async -> Bool {
        let saved = await ChatComposition.flushAll()
        return (saved && !ChatComposition.hasUnsentItems) || confirmDiscard()
    }

    private func confirmDiscardOnQuit() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Quit anyway?")
        alert.informativeText = String(localized: "Quitting will discard unsaved drafts or unsent messages and attachments.")
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Quit")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: App Menu Actions

    @objc func openSettings(_ sender: Any?) {
        showMainWindow(sender)
        windowController?.showSettings()
    }

    @objc func showAbout(_ sender: Any?) {
        showMainWindow(sender)
        windowController?.showSettings(section: .about)
    }

    @objc func showMainWindow(_ sender: Any?) {
        if Snapshot.isEnabled { return }
        windowController?.showWindow(nil)
        windowController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc func openHelp(_ sender: Any?) {
        if let url = URL(string: "https://delta.chat/en/help") {
            SystemActions.open(url)
        }
    }

    @objc func toggleSyncPause(_ sender: Any?) {
        SyncPause.shared.isOn.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleSyncPause(_:)) {
            menuItem.title = SyncPause.shared.isOn ? String(localized: "Go Online") : String(localized: "Go Offline")
        }
        return true
    }
}
