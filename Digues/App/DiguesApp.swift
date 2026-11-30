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
                .task { await model.start() }
                .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
        }
        .backgroundTask(.appRefresh(AppModel.refreshTaskId)) { await model.backgroundRefresh() }
    }
}
