import Foundation

/// The app and the share extension run core on the same profiles. While the app's network runs it sends what the
/// extension queued, so the extension starts its own only when the app doesn't answer: one message never goes twice.
@MainActor
enum ShareHandoff {
    private static let ping = "dev.ondori.Digues.share.ping" as CFString
    private static let pong = "dev.ondori.Digues.share.pong" as CFString
    private static let center = CFNotificationCenterGetDarwinNotifyCenter()
    /// The Darwin center needs an observer token; the app and the extension each use this one.
    private static let token = UnsafeRawPointer(bitPattern: 0xD16)

    private static var takeOver: (@MainActor () -> Bool)?
    private static var waiting: CheckedContinuation<Bool, Never>?

    /// App side, once at launch: answers the extension when `takeOver` sends its queue and returns true.
    static func answer(_ takeOver: @escaping @MainActor () -> Bool) {
        guard Self.takeOver == nil else { return }
        Self.takeOver = takeOver
        CFNotificationCenterAddObserver(
            center, token,
            { _, _, _, _, _ in
                Task { @MainActor in
                    if ShareHandoff.takeOver?() == true { ShareHandoff.post(ShareHandoff.pong) }
                }
            }, ping, nil, .deliverImmediately)
    }

    /// Extension side, after queueing: whether the running app took the sending over. A suspended app can't answer.
    static func appIsSending() async -> Bool {
        CFNotificationCenterAddObserver(
            center, token,
            { _, _, _, _, _ in Task { @MainActor in ShareHandoff.finish(true) } }, pong, nil, .deliverImmediately)
        defer { CFNotificationCenterRemoveObserver(center, token, CFNotificationName(pong), nil) }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            post(ping)
            Task {
                // Harmless: a late answer finds nothing waiting.
                try? await Task.sleep(for: .milliseconds(400))
                finish(false)
            }
        }
    }

    private static func finish(_ answer: Bool) {
        waiting?.resume(returning: answer)
        waiting = nil
    }

    private static func post(_ name: CFString) {
        CFNotificationCenterPostNotification(center, CFNotificationName(name), nil, nil, true)
    }
}

/// Core skips its inventory lock on iOS, so only the process holding this file lock runs core's network on the shared
/// profiles. The kernel drops an flock when its holder exits, so a crash never leaves it held.
@MainActor
final class CoreIOLock {
    private enum Attempt: Sendable {
        case held(Int32), busy, unavailable
    }

    private let path: String?
    private var descriptor: Int32 = -1
    private var holders = 0

    init(path: String?) { self.path = path }

    /// The lock both the app and the share extension take.
    static func shared() -> CoreIOLock {
        let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        return CoreIOLock(path: group?.appending(path: "core-io.lock").path)
    }

    /// Waits until this process holds the lock, or `deadline` passes. Every true needs one `release()`.
    func acquire(until deadline: ContinuousClock.Instant? = nil) async -> Bool {
        while holders == 0 {
            switch await Self.attempt(path) {
            case .held(let fd):
                // A second caller of this process may have taken it while this attempt ran.
                if holders == 0 { descriptor = fd } else { close(fd) }
            case .unavailable:
                // No shared container: no other process can reach these profiles either.
                break
            case .busy:
                if let deadline, ContinuousClock.now >= deadline { return false }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return false }
                continue
            }
            break
        }
        holders += 1
        return true
    }

    func release() {
        guard holders > 0 else { return }
        holders -= 1
        guard holders == 0, descriptor >= 0 else { return }
        close(descriptor)
        descriptor = -1
    }

    @concurrent nonisolated private static func attempt(_ path: String?) async -> Attempt {
        guard let path else { return .unavailable }
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return .unavailable }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return .held(fd) }
        let failure = errno
        close(fd)
        return failure == EWOULDBLOCK ? .busy : .unavailable
    }
}
