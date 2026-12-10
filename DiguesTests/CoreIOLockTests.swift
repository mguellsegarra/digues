import Foundation
import Testing

@testable import Digues

@MainActor
struct CoreIOLockTests {
    @Test func onlyOneHolderRunsTheNetworkUntilItLetsGo() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appending(path: "core-io.lock").path
        // flock locks belong to the open file, so two locks in one process stand for the app and the extension.
        let app = CoreIOLock(path: path)
        let share = CoreIOLock(path: path)

        #expect(await app.acquire())
        #expect(await app.acquire(until: .now))
        #expect(await share.acquire(until: .now) == false)
        app.release()
        #expect(await share.acquire(until: .now) == false)
        app.release()
        #expect(await share.acquire(until: .now))
        #expect(await app.acquire(until: .now) == false)
        share.release()
    }
}
