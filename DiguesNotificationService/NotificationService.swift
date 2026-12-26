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

    /// Thread-safe holder so `serviceExtensionTimeWillExpire` can release `CoreIOLock` before iOS suspends the process.
    final class LockHolder: Sendable {
        private let state = Mutex<(fd: Int32?, released: Bool)>((nil, false))

        func hold(_ fd: Int32) {
            let releaseImmediately = state.withLock { state -> Bool in
                if state.released { return true }
                state.fd = fd
                return false
            }
            if releaseImmediately { CoreIOLock.release(fd) }
        }

        func release() {
            guard
                let fd = state.withLock({ state -> Int32? in
                    state.released = true
                    defer { state.fd = nil }
                    return state.fd
                })
            else { return }
            CoreIOLock.release(fd)
        }
    }

    /// Per push: iOS may hand this instance another one before the first finished.
    private let pending = Mutex<[UUID: (call: Call, lock: LockHolder, work: Task<Void, Never>?)]>([:])

    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let key = UUID()
        let call = Call(push: request.content, handler: contentHandler)
        let lock = LockHolder()
        pending.withLock { $0[key] = (call, lock, nil) }
        let work = Task { @MainActor in
            let content = await PushFetch.content(replacing: call.push, lockHolder: lock)
            self.finish(key, content)
        }
        pending.withLock { $0[key]?.work = work }
    }

    /// Out of time: release any held App Group flock before handing back the fallback banner.
    override func serviceExtensionTimeWillExpire() {
        let entries = pending.withLock { pending in
            defer { pending.removeAll() }
            for entry in pending.values { entry.work?.cancel() }
            return Array(pending.values)
        }
        for entry in entries {
            entry.lock.release()
            entry.call.handler(PushFetch.fallback(for: entry.call.push))
        }
    }

    /// The handler runs exactly once, whichever of the fetch and the deadline comes first.
    private func finish(_ key: UUID, _ content: UNNotificationContent) {
        guard let entry = pending.withLock({ $0.removeValue(forKey: key) }) else { return }
        entry.lock.release()
        entry.call.handler(content)
    }
}

@MainActor
enum PushFetch {
    nonisolated static func fallback(for push: UNNotificationContent) -> UNNotificationContent {
        guard NotificationPreferences.isEnabled(), !NotificationPreferences.store.bool(forKey: SyncPause.key) else {
            return MessageNotification.quiet()
        }
        guard !NotificationPreferences.playsSound(),
            let copy = push.mutableCopy() as? UNMutableNotificationContent
        else { return push }
        copy.sound = nil
        return copy
    }

    static func content(
        replacing push: UNNotificationContent, lockHolder: NotificationService.LockHolder
    ) async -> UNNotificationContent {
        defer { lockHolder.release() }
        let started = ContinuousClock.now
        await MessageNotification.removeQuiet()
        let nothing = MessageNotification.quiet()
        guard NotificationPreferences.isEnabled(), !NotificationPreferences.store.bool(forKey: SyncPause.key) else {
            return nothing
        }
        // Taken before asking the app: an app that starts its network meanwhile waits for it and already answers yes.
        guard let lock = await CoreIOLock.acquire(within: .seconds(10)) else { return fallback(for: push) }
        lockHolder.hold(lock)
        guard !Task.isCancelled else { return fallback(for: push) }
        // The app's network is running: it receives this message and posts its own banner.
        if await ShareHandoff.appIsSending() {
            lockHolder.release()
            return nothing
        }
        guard !Task.isCancelled else { return fallback(for: push) }
        let elapsed = started.duration(to: .now)
        let elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        // Keep lock wait + fetch + drain under ~20 s so banner/avatar work finishes well before iOS's 30 s limit.
        let fetchTimeout = min(10.0, max(4.0, 18.0 - elapsedSeconds))
        let session: EphemeralCoreSession
        do {
            session = try await openCore()
        } catch {
            // The message stays on the relay; the app fetches it later, the generic banner tells the user meanwhile.
            return fallback(for: push)
        }
        guard !Task.isCancelled else {
            await session.close()
            return fallback(for: push)
        }
        let messages: [IncomingMessage]
        do {
            await StockStrings.apply(to: session.client, language: MessageNotification.recordedAppLanguage())
            guard !Task.isCancelled else {
                await session.close()
                return fallback(for: push)
            }
            messages = try await fetch(session, timeout: fetchTimeout)
        } catch {
            await session.close()
            return fallback(for: push)
        }
        guard !Task.isCancelled else {
            await session.close()
            return fallback(for: push)
        }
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
        // Close SQLite handles and release the App Group flock before avatar/intent work and before iOS suspends us.
        await session.close()
        lockHolder.release()
        func isStillAllowed(_ banner: PushBanner) -> Bool {
            let currentLocked = ChatLockPreferences.isLocked(accountId: banner.accountId, chatId: banner.chat.id)
            let currentLevel = ChatLockPreferences.effectiveNotificationLevel(
                accountId: banner.accountId, chatId: banner.chat.id)
            return currentLevel >= banner.level && (banner.isLocked || !currentLocked)
        }
        var contents: [(banner: PushBanner, content: UNNotificationContent)] = []
        for banner in banners {
            guard !Task.isCancelled else { return fallback(for: push) }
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
        guard let newest = valid.last, !Task.isCancelled else { return valid.isEmpty ? nothing : fallback(for: push) }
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

    /// The profiles in the shared container, opened read-only (`writable = 0`) so the NSE never rewrites `accounts.toml`.
    @concurrent private static func openCore() async throws -> EphemeralCoreSession {
        guard let group = AppGroup.containerURL else { throw CocoaError(.fileNoSuchFile) }
        let directory = group.appending(path: "accounts", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: directory.appending(path: "accounts.toml").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try EphemeralCoreSession(directory: directory, writable: false)
    }

    /// Runs core's network once while the caller holds the lock, then drains buffered events until
    /// `AccountsBackgroundFetchDone` (core buffers 10,000 events from `dc_jsonrpc_init`, so draining
    /// afterwards never strands a background `get_next_event_batch` call on cancellation).
    private static func fetch(_ session: EphemeralCoreSession, timeout: Double) async throws -> [IncomingMessage] {
        do {
            // About 30 s in all: the lock wait, this and the banners must fit.
            _ = try await session.client.request("background_fetch", [timeout], as: CoreNull.self)
        } catch {
            _ = await Task { try? await session.client.request("stop_background_fetch", [], as: CoreNull.self) }.value
            throw error
        }
        var collected: [IncomingMessage] = []
        while !Task.isCancelled, let events = try await session.nextEventBatch() {
            for event in events {
                switch event.kind {
                case .incomingMsg, .incomingCall:
                    guard let chatId = event.chatId, let msgId = event.msgId else { continue }
                    collected.append(
                        IncomingMessage(
                            accountId: event.contextId, chatId: chatId, msgId: msgId,
                            isCall: event.kind == .incomingCall))
                case .incomingWebxdcNotify:
                    guard let chatId = event.chatId, let msgId = event.msgId, let text = event.text, !text.isEmpty
                    else { continue }
                    collected.append(
                        IncomingMessage(
                            accountId: event.contextId, chatId: chatId, msgId: msgId,
                            webxdcText: text, webxdcHref: event.href))
                case .unknown("AccountsBackgroundFetchDone"):
                    return collected
                default:
                    break
                }
            }
        }
        return collected
    }
}
