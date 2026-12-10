import BackgroundTasks
import Chatmail
import SwiftUI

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
        guard PowerSaving.shared.allows(.backgroundUpdates), !SyncPause.shared.isOn else { return }
        await start()
        guard let client, case .ready = phase else { return }
        // The notification service extension is fetching right now and posts what it brings.
        guard let lock = await CoreIOLock.acquire(within: .seconds(5)) else { return }
        // iOS gives a refresh task about 30 s; core stops by itself after the timeout.
        _ = try? await client.request("background_fetch", [20.0], as: CoreNull.self)
        CoreIOLock.release(lock)
        // iOS suspends the app when this returns; the notifications of what was fetched must be posted by then.
        await notificationQueue?.value
    }

    /// Same initials and colours as the chat list, for chats without a photo.
    func initialsAvatar(_ chat: ChatInfo) -> Data? {
        let renderer = ImageRenderer(content: AvatarView(id: chat.id, name: chat.name, coreColor: chat.color, size: 120))
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }
}
