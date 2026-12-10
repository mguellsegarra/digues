import UIKit

/// Receives the APNs token, hands its Web Push form to the core and answers the bridge's heartbeats.
final class AppDelegate: NSObject, UIApplicationDelegate {
    var model: AppModel?
    private var pushToken: String?
    private var registeredForHeartbeats = false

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
        // Heartbeats only help a profile that may fetch in the background; the bridge then keeps the token and sees the IP.
        guard !registeredForHeartbeats, case .ready? = model?.phase, PowerSaving.shared.allows(.backgroundUpdates) else { return }
        registeredForHeartbeats = true
        Task { await PushToken.registerForHeartbeats(pushToken) }
    }

    /// A heartbeat: fetch like a background refresh, so servers without push still bring new messages.
    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard application.applicationState != .active, let model else { return .noData }
        await model.backgroundRefresh()
        return .newData
    }
}
