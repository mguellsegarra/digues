import SwiftUI

@main
struct DiguesApp: App {
    @State private var model = AppModel()
    @State private var appearance = AppearanceStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(appearance)
                .task {
                    await model.start()
                    guard case .ready = model.phase else { return }
                    // The first message would otherwise initialize the link and phone number detector during layout.
                    await Task.detached(priority: .utility) {
                        _ = MessageLinks.matches(in: "Hello")
                    }.value
                }
                .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
        }
        .backgroundTask(.appRefresh(AppModel.refreshTaskId)) { await model.backgroundRefresh() }
    }
}
