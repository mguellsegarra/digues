import Chatmail
import UIKit
import UserNotifications

/// Per-reply lock holder so a background task's expiry or cleanup can only release its own `CoreIOLock` descriptor.
@MainActor
private final class ReplyLockHolder {
    private var fd: Int32?

    func hold(_ fd: Int32) {
        self.fd = fd
    }

    func release() {
        guard let fd else { return }
        self.fd = nil
        CoreIOLock.release(fd)
    }
}

extension AppModel {
    func notificationPermissionChanged(_ granted: Bool) {
        if notificationsAuthorized != granted { notificationsAuthorized = granted }
        if granted && NotificationPreferences.isEnabled() {
            UIApplication.shared.registerForRemoteNotifications()
        } else if UIApplication.shared.isRegisteredForRemoteNotifications {
            UIApplication.shared.unregisterForRemoteNotifications()
        }
    }

    /// Queues a notification reply immediately inside an iOS background task, then serializes background IO delivery.
    func handleNotificationReply(accountId: Int, chatId: Int, text: String) async {
        let lockHolder = ReplyLockHolder()
        var backgroundId: UIBackgroundTaskIdentifier = .invalid
        var deliveryTask: Task<Void, Never>?
        let finishBackground: @MainActor () -> Void = {
            guard backgroundId != .invalid else { return }
            let id = backgroundId
            backgroundId = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
        backgroundId = UIApplication.shared.beginBackgroundTask(withName: "NotificationReply") {
            MainActor.assumeIsolated {
                deliveryTask?.cancel()
                // iOS kills a suspended process that still holds a flock in the shared group container.
                lockHolder.release()
                finishBackground()
            }
        }
        defer {
            lockHolder.release()
            finishBackground()
        }
        // Queue in SQLite immediately so a quick second reply never loses text if its background task expires while waiting.
        guard let client = await sendNotificationReply(accountId: accountId, chatId: chatId, text: text) else { return }
        let previous = replyDeliveryTask
        let delivery = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            await self.deliverNotificationReply(accountId: accountId, client: client, lockHolder: lockHolder)
        }
        deliveryTask = delivery
        replyDeliveryTask = delivery
        await delivery.value
        if replyDeliveryTask == delivery { replyDeliveryTask = nil }
    }

    /// Updates the badge and briefly runs core's network to deliver a queued reply while the app is in the background.
    private func deliverNotificationReply(accountId: Int, client: any CoreClient, lockHolder: ReplyLockHolder) async {
        await updateBadgeCount(client)
        if !notificationsAuthorized {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            if status == .authorized || status == .provisional || status == .ephemeral {
                notificationsAuthorized = true
            }
        }
        if isIORunning {
            try? await client.maybeNetwork()
            return
        }
        await Self.deliverInBackground(
            accountId: accountId, client: client, lockFile: CoreIOLock.sharedFile,
            isIORunning: { [weak self] in self?.isIORunning ?? false },
            paused: { SyncPause.shared.isOn },
            onLockAcquired: { lockHolder.hold($0) },
            onLockRelease: { _ in lockHolder.release() })
    }

    /// Testable seam for background delivery: holds `CoreIOLock`, starts IO, waits for `is_sending_finished`, then stops IO.
    static func deliverInBackground(
        accountId: Int, client: any CoreClient, lockFile: URL?,
        isIORunning: @MainActor () -> Bool,
        paused: @MainActor () -> Bool,
        onLockAcquired: @MainActor (Int32) -> Void = { _ in },
        onLockRelease: @MainActor (Int32) -> Void = { CoreIOLock.release($0) },
        lockTimeout: Duration = .seconds(5),
        sendTimeout: Duration = .seconds(15)
    ) async {
        guard !isIORunning(), !paused(), !Task.isCancelled else { return }
        guard let fd = await CoreIOLock.acquire(within: lockTimeout, file: lockFile) else { return }
        onLockAcquired(fd)
        var released = false
        defer {
            if !released {
                released = true
                onLockRelease(fd)
            }
        }
        guard !isIORunning(), !paused(), !Task.isCancelled else { return }
        var started = false
        do {
            _ = try await client.request("start_io", [accountId], as: CoreNull.self)
            started = true
        } catch is CancellationError {
            // Cancelled right around `start_io`: stop IO in an uncancelled task so core never stays running without the lock.
            started = true
        } catch {
            return
        }
        if started {
            let deadline = ContinuousClock.now + sendTimeout
            while ContinuousClock.now < deadline {
                if isIORunning() || Task.isCancelled { break }
                if (try? await client.request("is_sending_finished", [], as: Bool.self)) == true { break }
                do { try await Task.sleep(for: .milliseconds(300)) } catch { break }
            }
            // If the user opened the app mid-send, the foreground reconciler owns IO; leave it running.
            if !isIORunning() {
                // Run uncancelled: `RPCClient.request` checks cancellation at entry and would skip `stop_io` on expiry.
                await Task { _ = try? await client.request("stop_io", [accountId], as: CoreNull.self) }.value
            }
        }
        if !released {
            released = true
            onLockRelease(fd)
        }
    }

    private func updateBadgeCount(_ client: any CoreClient) async {
        let center = UNUserNotificationCenter.current()
        if NotificationPreferences.isEnabled(), NotificationPreferences.showsBadge() {
            if let count = await MessageNotification.badgeCount(client) {
                try? await center.setBadgeCount(count)
            }
        } else {
            try? await center.setBadgeCount(0)
        }
    }
}
