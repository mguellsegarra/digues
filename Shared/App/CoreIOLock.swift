import Darwin
import Foundation

/// Core skips its inventory lock on iOS, so the app, the share extension and the notification service extension take
/// turns running its network. Held only while one fetches or sends: iOS kills a suspended process that holds a lock
/// in the shared container.
enum CoreIOLock {
    static var sharedFile: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")?
            .appending(path: "core-io.lock")
    }

    /// The descriptor that holds the lock, or nil if another process kept it past `timeout`.
    @concurrent static func acquire(within timeout: Duration, file: URL? = sharedFile) async -> Int32? {
        // No shared container: no other process to take turns with.
        guard let url = file else { return -1 }
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        // Core's own files then fail to open as well, and the caller reports that.
        guard fd >= 0 else { return -1 }
        let deadline = ContinuousClock.now + timeout
        // Polls instead of blocking, so a suspended waiter never ends up holding it.
        while true {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
            guard ContinuousClock.now < deadline else { break }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
        }
        close(fd)
        return nil
    }

    static func release(_ fd: Int32) {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
    }

    /// The app's own network may start once no extension is fetching or sending; the app never keeps the lock.
    static func waitUntilFree(within timeout: Duration) async -> Bool {
        guard let fd = await acquire(within: timeout) else { return false }
        release(fd)
        return true
    }

    /// Runs `body` holding the lock, so no extension opens core while it rewrites its accounts file.
    static func holding<T>(_ body: () async throws -> T) async rethrows -> T {
        #if os(iOS)
            // An extension holds it for a fetch of about 15 s at most; past that the change goes ahead.
            let fd = await acquire(within: .seconds(15))
            defer { if let fd { release(fd) } }
        #endif
        return try await body()
    }
}
