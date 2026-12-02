import BackgroundTasks
import Chatmail
import Intents
import SwiftUI
import UserNotifications

/// Without push, iOS wakes the app now and then to fetch; new messages become local notifications.
extension AppModel {
    static let refreshTaskId = "dev.ondori.Digues.refresh"

    func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: PowerSaving.shared.refreshInterval)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Runs from the app refresh task, maybe after a cold launch in the background.
    func backgroundRefresh() async {
        PowerSaving.shared.update()
        scheduleRefresh()
        guard PowerSaving.shared.allows(.backgroundUpdates) else { return }
        await start()
        guard let client, case .ready = phase else { return }
        // iOS gives a refresh task about 30 s; core stops by itself after the timeout.
        _ = try? await client.request("background_fetch", [20.0], as: CoreNull.self)
    }

    /// Shows the chat's picture instead of the app icon, on the iPhone and the paired watch.
    func withAvatar(
        _ content: UNMutableNotificationContent, chat: ChatInfo, sender: String?, thread: String
    ) async -> UNNotificationContent {
        let photo = await Self.imageData(atPath: chat.profileImage) ?? initialsAvatar(chat)
        let image = photo.map { INImage(imageData: $0) }
        let isGroup = chat.chatType != "Single"
        let person = INPerson(
            personHandle: INPersonHandle(value: thread, type: .unknown), nameComponents: nil,
            displayName: isGroup ? sender : chat.name, image: isGroup ? nil : image, contactIdentifier: nil,
            customIdentifier: thread)
        let me = INPerson(
            personHandle: INPersonHandle(value: "me", type: .unknown), nameComponents: nil, displayName: nil, image: nil,
            contactIdentifier: nil, customIdentifier: nil, isMe: true)
        let intent = INSendMessageIntent(
            recipients: isGroup ? [me, person] : nil, outgoingMessageType: .outgoingMessageText, content: content.body,
            speakableGroupName: isGroup ? INSpeakableString(spokenPhrase: chat.name) : nil,
            conversationIdentifier: thread, serviceName: nil, sender: person, attachments: nil)
        if isGroup { intent.setImage(image, forParameterNamed: \.speakableGroupName) }
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        do {
            try await interaction.donate()
            return try content.updating(from: intent)
        } catch {
            // Without the communication entitlement the plain notification with the app icon still posts.
            return content
        }
    }

    /// Same initials and colours as the chat list, for chats without a photo.
    private func initialsAvatar(_ chat: ChatInfo) -> Data? {
        let renderer = ImageRenderer(content: AvatarView(id: chat.id, name: chat.name, coreColor: chat.color, size: 120))
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }

    @concurrent
    private static func imageData(atPath path: String?) async -> Data? {
        guard let path else { return nil }
        return try? Data(contentsOf: URL(filePath: path))
    }
}
