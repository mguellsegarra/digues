import SwiftUI

@main
struct DiguesApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    private var model: AppModel { appDelegate.model }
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
                    MessageNotification.recordAppLanguage()
                    await AttachmentExport.sweep()
                    await ICloudProfile.sweepLeftovers()
                    await appearance.prepareWallpapers()
                    await model.start()
                    guard case .ready = model.phase else { return }
                    await Self.warmLinkDetector()
                }
                // initial: a launch straight into the foreground has no later change to report.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    model.scenePhaseChanged(phase)
                    if phase == .active { Self.capTextSize() }
                    if phase == .background, PrivacyCover.hasOpenLockedChat {
                        model.screens.tabs?.closeDetails()
                        model.screens.webxdcDock.reset()
                        PrivacyCover.clearOpenLockedChats()
                    }
                    PrivacyCover.update(active: phase == .active)
                }
        }
    }

    /// The text steps stop at the first accessibility size (`DiguesTypography.step`); system text and bars stop
    /// there too, so they keep their room. A size changed in Settings is read when the app comes back.
    private static func capTextSize() {
        let size = min(UIApplication.shared.preferredContentSizeCategory, .accessibilityMedium)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.traitOverrides.preferredContentSizeCategory = size
        }
    }

    /// The first message would otherwise initialize the link and phone number detector during layout.
    @concurrent private static func warmLinkDetector() async {
        _ = MessageLinks.matches(in: "Hello")
    }
}
