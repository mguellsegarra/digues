import Foundation
import Synchronization
#if DEBUG
import os
#endif

/// App log: off by default; when on, keeps at most the last hour in Application Support/Logs (excluded from backup).
/// Two 30-minute segments (`current.log`, `previous.log`): rotation is a rename, never a rewrite.
/// Lines are buffered and written with one `write` per 16 KB, per warning/error, or on `flush()`.
final class Log: Sendable {
    enum Level: String, Sendable { case info = "I", warning = "W", error = "E" }

    static let shared = Log(directory: URL.applicationSupportDirectory.appending(path: "Logs", directoryHint: .isDirectory))
    static let enabledKey = "loggingEnabled"
    static let segment: TimeInterval = 30 * 60
    static let exportPrefix = "Digues-log-"
    private static let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static func info(_ message: @autoclosure () -> String) { shared.write(.info, message()) }
    static func warning(_ message: @autoclosure () -> String) { shared.write(.warning, message()) }
    static func error(_ message: @autoclosure () -> String) { shared.write(.error, message()) }

    private struct State {
        var enabled: Bool
        var fd: Int32 = -1
        var buffer = Data()
        var currentStart: Date?
        var previousStart: Date?
        var deadline = Date.distantPast
    }

    let directory: URL
    private var currentURL: URL { directory.appending(path: "current.log") }
    private var previousURL: URL { directory.appending(path: "previous.log") }
    private let state: Mutex<State>
    nonisolated(unsafe) private let defaults: UserDefaults // documented as thread-safe
    #if DEBUG
    private let osLog = Logger(subsystem: "dev.ondori.Digues", category: "app")
    #endif

    init(directory: URL, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
        state = Mutex(State(enabled: defaults.bool(forKey: Self.enabledKey)))
        // A share sheet killed mid-way (crash, force quit) leaves its export behind; it is readable over USB.
        let tmp = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] where name.hasPrefix(Self.exportPrefix) {
            try? FileManager.default.removeItem(at: tmp.appending(path: name))
        }
    }

    deinit { state.withLock { if $0.fd >= 0 { close($0.fd) } } }

    var isEnabled: Bool { state.withLock { $0.enabled } }

    /// Turning logging off deletes what was kept, so nothing private stays on disk.
    func setEnabled(_ on: Bool) {
        defaults.set(on, forKey: Self.enabledKey)
        state.withLock { s in
            s.enabled = on
            guard !on else { return }
            closeFile(&s)
            s.buffer.removeAll()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func write(_ level: Level, _ message: String, at now: Date = .now) {
        state.withLock { s in
            guard s.enabled else { return }
            #if DEBUG
            osLog.log(level: level == .info ? .info : level == .warning ? .default : .error,
                      "\(level.rawValue) \(message, privacy: .private)")
            #endif
            rotateIfNeeded(&s, now: now)
            s.buffer.append(contentsOf: "\(now.formatted(Self.stamp)) \(level.rawValue) \(message)\n".utf8)
            if level != .info || s.buffer.count >= 16_384 { flushBuffer(&s) }
        }
    }

    func flush() { state.withLock { flushBuffer(&$0) } }

    /// Kept log, oldest first (at most the last hour).
    func contents(now: Date = .now) -> String {
        state.withLock { s in
            guard s.enabled else { return "" }
            rotateIfNeeded(&s, now: now)
            flushBuffer(&s)
            return [previousURL, currentURL].compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
        }
    }

    // MARK: Segments (called with the lock held)

    /// Each line costs one clock read and a compare; files are touched only when a segment ends.
    private func rotateIfNeeded(_ s: inout State, now: Date) {
        if s.currentStart == nil { openFile(&s) }
        guard now >= s.deadline, let currentStart = s.currentStart else { return }
        let fm = FileManager.default
        // previous.log holds lines from [previousStart, previousStart + segment): all of them are under an hour old
        // until previousStart + 2 * segment.
        if let previous = s.previousStart, now >= previous + 2 * Self.segment {
            try? fm.removeItem(at: previousURL)
            s.previousStart = nil
        }
        if now >= currentStart + Self.segment {
            flushBuffer(&s)
            closeFile(&s)
            try? fm.removeItem(at: previousURL)
            if now < currentStart + 2 * Self.segment, (try? fm.moveItem(at: currentURL, to: previousURL)) != nil {
                s.previousStart = currentStart
            } else {
                try? fm.removeItem(at: currentURL)
                s.previousStart = nil
            }
            openFile(&s, start: now)
        }
        s.deadline = min(s.currentStart! + Self.segment, s.previousStart.map { $0 + 2 * Self.segment } ?? .distantFuture)
    }

    private func openFile(_ s: inout State, start: Date? = nil) {
        var dir = directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true // covers the files inside, and survives the rename
        try? dir.setResourceValues(values)
        s.fd = open(currentURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        s.currentStart = start ?? creationDate(currentURL) ?? .now
        s.previousStart = start == nil ? creationDate(previousURL) : s.previousStart
        s.deadline = .distantPast
    }

    private func closeFile(_ s: inout State) {
        if s.fd >= 0 { close(s.fd) }
        s.fd = -1
        s.currentStart = nil
    }

    private func flushBuffer(_ s: inout State) {
        guard s.fd >= 0, !s.buffer.isEmpty else { return }
        s.buffer.withUnsafeBytes { _ = Darwin.write(s.fd, $0.baseAddress, $0.count) }
        s.buffer.removeAll(keepingCapacity: true)
    }

    private func creationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.creationDate] as? Date
    }
}
