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
    /// The question out now; callers that ask meanwhile share its answer.
    private static var check: Task<Bool, Never>?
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
        if let check { return await check.value }
        let task = Task {
            defer { check = nil }
            return await ask()
        }
        check = task
        return await task.value
    }

    private static func ask() async -> Bool {
        CFNotificationCenterAddObserver(
            center, token,
            { _, _, _, _, _ in Task { @MainActor in ShareHandoff.finish(true) } }, pong, nil, .deliverImmediately)
        defer { CFNotificationCenterRemoveObserver(center, token, CFNotificationName(pong), nil) }
        var timer: Task<Void, Never>?
        defer { timer?.cancel() }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            post(ping)
            timer = Task {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                finish(false)
            }
        }
    }

    /// Resumes once: a late answer finds nothing waiting.
    private static func finish(_ answer: Bool) {
        waiting?.resume(returning: answer)
        waiting = nil
    }

    private static func post(_ name: CFString) {
        CFNotificationCenterPostNotification(center, CFNotificationName(name), nil, nil, true)
    }
}
