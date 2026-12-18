import BackgroundTasks
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        AppModel.registerNotificationCategories()
        // Older versions scheduled a refresh and subscribed to silent pushes.
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: "dev.ondori.Digues.refresh")
        Task { await PushToken.unsubscribeLegacyHeartbeats() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard model.notificationsAuthorized, let session = model.session else { return }
        let previous = UserDefaults.standard.string(forKey: "pushToken")
        guard let token = try? PushToken.webPush(apnsToken: deviceToken) else { return }
        session.setPushDeviceToken(token)
        Task {
            await PushToken.syncDirectRelayTokens(
                client: session.client, token: token, authorized: model.notificationsAuthorized)
        }
        // The inbox may already be idle by the time the first permission prompt is answered.
        if token != previous, model.isIORunning, application.applicationState != .background {
            Task { try? await session.client.maybeNetwork() }
        }
    }
}
