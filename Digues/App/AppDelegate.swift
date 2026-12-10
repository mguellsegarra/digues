import UIKit

/// Owns the model, so a launch in the background has it too; receives the APNs token, hands its Web Push form to the
/// core and answers the bridge's heartbeats.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()
    private var apnsToken: Data?
    private var pushToken: String?
    private var appliedToCore = false
    private var registeredThisLaunch = false
    /// Whether the bridge may still hold this device, so a launch that may not fetch tells it to stop.
    private static let registeredKey = "heartbeatsRegistered"

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        model.onBackgroundStateChange = { [weak self] in self?.applyPushToken() }
        PowerSaving.shared.onBackgroundUpdatesChange = { [weak self] in self?.applyPushToken() }
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        apnsToken = deviceToken
        // Without a token the app keeps relying on background refresh.
        pushToken = try? PushToken.webPush(apnsToken: deviceToken)
        applyPushToken()
    }

    /// The token and the core session arrive in either order; whichever comes last applies it. Heartbeats only help a
    /// profile that may fetch in the background; the bridge then keeps the token and sees the IP.
    func applyPushToken() {
        guard let apnsToken else { return }
        if let pushToken, !appliedToCore, let session = model.session {
            appliedToCore = true
            session.setPushDeviceToken(pushToken)
        }
        let hasProfile: Bool
        switch model.phase {
        case .ready: hasProfile = true
        case .onboarding: hasProfile = false
        // Not known yet.
        case .starting, .failed: return
        }
        let defaults = UserDefaults.standard
        if hasProfile, PowerSaving.shared.allows(.backgroundUpdates), !SyncPause.shared.isOn {
            guard !registeredThisLaunch else { return }
            registeredThisLaunch = true
            defaults.set(true, forKey: Self.registeredKey)
            Task { await PushToken.heartbeats(.register, apnsToken: apnsToken) }
        } else if registeredThisLaunch || defaults.bool(forKey: Self.registeredKey) {
            registeredThisLaunch = false
            defaults.set(false, forKey: Self.registeredKey)
            Task { await PushToken.heartbeats(.unregister, apnsToken: apnsToken) }
        }
    }

    /// A heartbeat: fetch like a background refresh, so servers without push still bring new messages.
    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard application.applicationState != .active else { return .noData }
        await model.backgroundRefresh()
        return .newData
    }
}
