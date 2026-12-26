import BackgroundTasks
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        ScreenshotBlockingManager.shared.start()
        AppModel.registerNotificationCategories()
        // Older versions scheduled a refresh and subscribed to silent pushes.
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: "dev.ondori.Digues.refresh")
        registerICloudBackupTask()
        return true
    }

    private func registerICloudBackupTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: ICloudProfile.backgroundTaskIdentifier, using: .main) {
            [weak self] task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleICloudBackupTask(processingTask)
        }
    }

    private func handleICloudBackupTask(_ task: BGProcessingTask) {
        // Schedule the next run up front so a system termination still leaves the cadence intact.
        Self.scheduleICloudBackupTask(hasOptedInProfiles: !ICloudProfile.all().isEmpty)
        let model = self.model
        var completed = false
        let finish: @MainActor (Bool) -> Void = { success in
            guard !completed else { return }
            completed = true
            task.setTaskCompleted(success: success)
        }
        let work = Task { @MainActor in
            await model.start()
            await model.refreshICloudBackupsIfNeeded(allowBackground: true)
            Self.scheduleICloudBackupTask(hasOptedInProfiles: !ICloudProfile.all().isEmpty)
            finish(!Task.isCancelled)
        }
        task.expirationHandler = { @Sendable in
            Task { @MainActor in
                work.cancel()
                finish(false)
            }
        }
    }

    static func scheduleICloudBackupTask(hasOptedInProfiles: Bool) {
        guard hasOptedInProfiles else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: ICloudProfile.backgroundTaskIdentifier)
            return
        }
        let request = BGProcessingTaskRequest(identifier: ICloudProfile.backgroundTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true
        request.earliestBeginDate = Date(timeIntervalSinceNow: 24 * 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard model.notificationsAuthorized, NotificationPreferences.isEnabled(), let session = model.session else {
            return
        }
        let previous = UserDefaults.standard.string(forKey: "pushToken")
        guard let token = try? PushToken.webPush(apnsToken: deviceToken) else { return }
        session.setPushDeviceToken(token)
        Task {
            await PushToken.syncDirectRelayTokens(
                client: session.client, token: token, authorized: model.notificationsAuthorized)
        }
        let reenabled = PushToken.needsRelayReconnect
        PushToken.needsRelayReconnect = false
        // Reconnect profiles when the token changed or push was re-enabled so IMAP relays resend the token.
        if token != previous || reenabled, model.isIORunning, application.applicationState != .background {
            Task {
                if let ids = try? await session.client.getAllAccountIds() {
                    for id in ids where (try? await session.client.isConfigured(accountId: id)) == true {
                        model.reconnect(accountId: id)
                    }
                } else {
                    try? await session.client.maybeNetwork()
                }
            }
        }
    }
}
