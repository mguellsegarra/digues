import Chatmail
import Intents
import Synchronization
import UserNotifications

/// Every message push says only "New message". This fetches it and shows what the app's own banner would show.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    /// The push's content is immutable and its handler may run on any thread.
    private struct Call: @unchecked Sendable {
        let push: UNNotificationContent
        let handler: (UNNotificationContent) -> Void
    }

    /// Per push: iOS may hand this instance another one before the first finished.
    private let pending = Mutex<[UUID: (call: Call, work: Task<Void, Never>?)]>([:])

    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let key = UUID()
        let call = Call(push: request.content, handler: contentHandler)
        pending.withLock { $0[key] = (call, nil) }
        let work = Task { @MainActor in
            let content = await PushFetch.content(replacing: call.push)
            self.finish(key, content)
        }
        pending.withLock { $0[key]?.work = work }
    }

    /// Out of time: the pushes' own banners go out.
    override func serviceExtensionTimeWillExpire() {
        let calls = pending.withLock { pending in
            defer { pending.removeAll() }
            for entry in pending.values { entry.work?.cancel() }
            return pending.values.map(\.call)
        }
        for call in calls { call.handler(call.push) }
    }

    /// The handler runs exactly once, whichever of the fetch and the deadline comes first.
    private func finish(_ key: UUID, _ content: UNNotificationContent) {
        pending.withLock { $0.removeValue(forKey: key) }?.call.handler(content)
    }
}

@MainActor
enum PushFetch {
    static func content(replacing push: UNNotificationContent) async -> UNNotificationContent {
        await MessageNotification.removeQuiet()
        let nothing = MessageNotification.quiet()
        guard NotificationPreferences.isEnabled(), !NotificationPreferences.store.bool(forKey: SyncPause.key) else {
            return nothing
        }
        // Taken before asking the app: an app that starts its network meanwhile waits for it and already answers yes.
        guard let lock = await CoreIOLock.acquire(within: .seconds(10)) else { return push }
        // The app's network is running: it receives this message and posts its own banner.
        if await ShareHandoff.appIsSending() {
            CoreIOLock.release(lock)
            return nothing
        }
        let fetched: (session: CoreSession, messages: [IncomingMessage])?
        do {
            let session = try await openCore()
            fetched = (session, try await fetch(session))
        } catch {
            // The message stays on the relay; the app fetches it later, the generic banner tells the user meanwhile.
            fetched = nil
        }
        CoreIOLock.release(lock)
        guard let (session, messages) = fetched, !Task.isCancelled else { return push }
        let center = UNUserNotificationCenter.current()
        // The app is not running to hear that a chat was read on another device, so its banners go at the next push.
        let read = await MessageNotification.readElsewhere(
            center.deliveredNotifications().map(\.request), client: session.client)
        if !read.isEmpty { center.removeDeliveredNotifications(withIdentifiers: read) }
        if NotificationPreferences.showsBadge(), let count = await MessageNotification.badgeCount(session.client) {
            try? await center.setBadgeCount(count)
        }
        let preview = NotificationPreferences.showsPreview()
        let banners = await MessageNotification.banners(
            for: messages, client: session.client, preview: preview, sound: NotificationPreferences.playsSound())
        func isStillAllowed(_ banner: PushBanner) -> Bool {
            let currentLocked = ChatLockPreferences.isLocked(accountId: banner.accountId, chatId: banner.chat.id)
            let currentLevel = ChatLockPreferences.effectiveNotificationLevel(
                accountId: banner.accountId, chatId: banner.chat.id)
            return currentLevel >= banner.level && (banner.isLocked || !currentLocked)
        }
        var contents: [(banner: PushBanner, content: UNNotificationContent)] = []
        for banner in banners {
            guard !Task.isCancelled else { return push }
            let shown: UNNotificationContent
            if banner.showsPreview {
                let photo = await MessageNotification.avatarData(for: banner.chat, sender: banner.sender)
                let intents = MessageNotification.intents(
                    for: banner.content, accountId: banner.accountId, chat: banner.chat, sender: banner.sender,
                    profile: banner.profile, photo: photo)
                shown = await MessageNotification.updating(
                    banner.content, donated: intents.donated, displayed: intents.displayed,
                    id: banner.id, accountId: banner.accountId, chatId: banner.chat.id)
            } else {
                shown = banner.content
            }
            // Recheck lock and visibility after building the avatar in case the user tightened them concurrently.
            guard isStillAllowed(banner) else {
                if banner.showsPreview { try? await INInteraction.delete(with: [banner.id]) }
                continue
            }
            contents.append((banner, shown))
        }
        // Recheck earlier banners right before delivery in case preferences tightened while later banners built.
        var valid: [(banner: PushBanner, content: UNNotificationContent)] = []
        var withdrawnIds: [String] = []
        for entry in contents {
            if isStillAllowed(entry.banner) {
                valid.append(entry)
            } else if entry.banner.showsPreview {
                withdrawnIds.append(entry.banner.id)
            }
        }
        if !withdrawnIds.isEmpty { try? await INInteraction.delete(with: withdrawnIds) }
        guard let newest = valid.last, !Task.isCancelled else { return valid.isEmpty ? nothing : push }
        // The push's banner shows the newest; the others become banners of their own in their chats' groups.
        for entry in valid.dropLast() {
            try? await center.add(UNNotificationRequest(identifier: entry.banner.id, content: entry.content, trigger: nil))
            if !isStillAllowed(entry.banner) {
                center.removeDeliveredNotifications(withIdentifiers: [entry.banner.id])
                if entry.banner.showsPreview { try? await INInteraction.delete(with: [entry.banner.id]) }
            }
        }
        guard isStillAllowed(newest.banner) else {
            if newest.banner.showsPreview { try? await INInteraction.delete(with: [newest.banner.id]) }
            return nothing
        }
        return newest.content
    }

    /// The profiles in the shared container, as the share extension opens them. Never creates a store.
    @concurrent private static func openCore() async throws -> CoreSession {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        else { throw CocoaError(.fileNoSuchFile) }
        let directory = group.appending(path: "accounts", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: directory.appending(path: "accounts.toml").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try CoreSession(directory: directory)
    }

    /// Runs core's network once, while the caller holds the lock, and returns what arrived.
    private static func fetch(_ session: CoreSession) async throws -> [IncomingMessage] {
        let events = session.events
        let collected = Collected()
        let id = events.register { event in
            switch event.kind {
            case .incomingMsg, .incomingCall:
                guard let chatId = event.chatId, let msgId = event.msgId else { return }
                collected.messages.append(
                    IncomingMessage(
                        accountId: event.contextId, chatId: chatId, msgId: msgId, isCall: event.kind == .incomingCall))
            case .incomingWebxdcNotify:
                guard let chatId = event.chatId, let msgId = event.msgId, let text = event.text, !text.isEmpty else { return }
                collected.messages.append(
                    IncomingMessage(
                        accountId: event.contextId, chatId: chatId, msgId: msgId, webxdcText: text, webxdcHref: event.href))
            case .unknown("AccountsBackgroundFetchDone"):
                collected.finish()
            default:
                break
            }
        }
        defer { events.unregister(id) }
        events.start()
        do {
            // About 30 s in all: the lock wait, this and the banners must fit.
            _ = try await session.client.request("background_fetch", [12.0], as: CoreNull.self)
        } catch {
            // Cancelled at the deadline: core's fetch goes on without this request and must end before the lock goes.
            _ = await Task { try? await session.client.request("stop_background_fetch", [], as: CoreNull.self) }.value
            await collected.done(within: .seconds(2))
            throw error
        }
        // Core reports the end of the fetch after its last message; their events may still be on the way.
        await collected.done(within: .seconds(2))
        return collected.messages
    }
}

/// What the event handler saw during one fetch.
@MainActor
private final class Collected {
    var messages: [IncomingMessage] = []
    private var isDone = false
    private var waiting: CheckedContinuation<Void, Never>?

    func finish() {
        isDone = true
        waiting?.resume()
        waiting = nil
    }

    func done(within timeout: Duration) async {
        guard !isDone else { return }
        let timer = Task {
            // Harmless: finishing twice resumes nothing.
            try? await Task.sleep(for: timeout)
            finish()
        }
        await withCheckedContinuation { waiting = $0 }
        timer.cancel()
    }
}
