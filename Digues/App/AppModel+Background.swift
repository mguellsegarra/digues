import Chatmail
import SwiftUI

extension AppModel {
    func notificationPermissionChanged(_ granted: Bool) {
        notificationsAuthorized = granted
        if granted {
            UIApplication.shared.registerForRemoteNotifications()
        } else if UIApplication.shared.isRegisteredForRemoteNotifications {
            UIApplication.shared.unregisterForRemoteNotifications()
        }
    }

    /// Same initials and colours as the chat list, for chats without a photo.
    func initialsAvatar(_ chat: ChatInfo) -> Data? {
        let renderer = ImageRenderer(content: AvatarView(id: chat.id, name: chat.name, coreColor: chat.color, size: 120))
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }
}
