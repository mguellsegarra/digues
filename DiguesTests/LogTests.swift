import Foundation
import Testing

@testable import Digues

struct LogTests {
    private func makeLog(enabled: Bool) -> (Log, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "LogTests-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "LogTests-\(UUID().uuidString)")!
        let log = Log(directory: dir, defaults: defaults)
        log.setEnabled(enabled)
        return (log, dir)
    }

    @Test func writesNothingWhenOff() throws {
        let (log, dir) = makeLog(enabled: false)
        log.write(.error, "secret@example.org")
        log.flush()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        #expect(log.contents().isEmpty)
    }

    @Test func turningOffDeletesTheLog() throws {
        let (log, dir) = makeLog(enabled: true)
        log.write(.error, "kept")
        #expect(log.contents().contains("kept"))
        log.setEnabled(false)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        log.write(.error, "after")
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func keepsAtMostTheLastHour() throws {
        let (log, dir) = makeLog(enabled: true)
        let t0 = Date.now
        log.write(.warning, "a", at: t0)
        log.write(.warning, "b", at: t0 + 40 * 60)  // rotates: a moves to previous.log
        #expect(messages(log.contents(now: t0 + 40 * 60)) == ["a", "b"])
        log.write(.warning, "c", at: t0 + 75 * 60)  // rotates: a is dropped, b moves to previous.log
        #expect(messages(log.contents(now: t0 + 75 * 60)) == ["b", "c"])
        // Idle for over an hour: reading drops everything older than that.
        #expect(log.contents(now: t0 + 200 * 60).isEmpty)
        let excluded = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)
    }

    @Test func buffersInfoUntilFlush() throws {
        let (log, dir) = makeLog(enabled: true)
        log.write(.info, "buffered")
        let file = dir.appending(path: "current.log")
        #expect(try String(contentsOf: file, encoding: .utf8).isEmpty)
        log.flush()
        #expect(try String(contentsOf: file, encoding: .utf8).contains("buffered"))
    }

    /// Message part of each line ("<timestamp> <level> <message>").
    private func messages(_ text: String) -> [String] {
        text.split(separator: "\n").map { String($0.split(separator: " ", maxSplits: 2)[2]) }
    }
}
