import UIKit

/// Receives the APNs token and hands its Web Push form to the core.
final class AppDelegate: NSObject, UIApplicationDelegate {
    var model: AppModel?
    private var pushToken: String?

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // Without a token the app keeps relying on background refresh.
        pushToken = try? PushToken.webPush(apnsToken: deviceToken)
        applyPushToken()
    }

    /// The token and the core session arrive in either order; whichever comes last applies it.
    func applyPushToken() {
        guard let pushToken, let session = model?.session else { return }
        session.setPushDeviceToken(pushToken)
    }
}
