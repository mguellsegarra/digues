import UIKit

extension AppModel {
    func notificationPermissionChanged(_ granted: Bool) {
        if notificationsAuthorized != granted { notificationsAuthorized = granted }
        if granted {
            UIApplication.shared.registerForRemoteNotifications()
        } else if UIApplication.shared.isRegisteredForRemoteNotifications {
            UIApplication.shared.unregisterForRemoteNotifications()
        }
    }
}
