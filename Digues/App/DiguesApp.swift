import SwiftUI

@main
struct DiguesApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var model = AppModel()
    @State private var appearance = AppearanceStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(appearance)
                .task {
                    model.screens.appearance = appearance
                    ShareHandoff.answer { [model] in
                        guard model.isIORunning, let client = model.client else { return false }
                        // Core's sending loop doesn't see rows another process queued until it is woken.
                        Task { try? await client.maybeNetwork() }
                        return true
                    }
                    await AttachmentExport.sweep()
                    await appearance.prepareWallpapers()
                    appDelegate.model = model
                    await model.start()
                    appDelegate.applyPushToken()
                    guard case .ready = model.phase else { return }
                    // The first message would otherwise initialize the link and phone number detector during layout.
                    await Task.detached(priority: .utility) {
                        _ = MessageLinks.matches(in: "Hello")
                    }.value
                }
                // initial: a launch straight into the foreground has no later change to report.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    model.scenePhaseChanged(phase)
                    PrivacyCover.update(active: phase == .active)
                }
        }
        .backgroundTask(.appRefresh(AppModel.refreshTaskId)) { await model.backgroundRefresh() }
    }
}
