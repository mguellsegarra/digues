import Chatmail
import UserNotifications

extension AppModel {
    // shortcut: Mac notifications keep the app icon, add the sender's picture when the Mac gets communication notifications.
    func withAvatar(
        _ content: UNMutableNotificationContent, chat: ChatInfo, sender: String?, thread: String
    ) async -> UNNotificationContent { content }
}
