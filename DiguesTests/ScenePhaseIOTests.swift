import SwiftUI
import Testing

@testable import Digues

struct ScenePhaseIOTests {
    @Test func liveLocationKeepsNetworkingInBackground() {
        #expect(AppModel.runsIO(in: .background, sharingLocation: true) == true)
    }

    @Test @MainActor func failedRestoreAndStopKeepTheSessionAvailableToRetry() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let end = Date.now.addingTimeInterval(600)
        let entry: [String: Any] = ["key": ["accountId": 2, "chatId": 10], "until": end.timeIntervalSinceReferenceDate]
        defaults.set(try JSONSerialization.data(withJSONObject: [entry]), forKey: "liveLocationSessions")
        let sharing = LocationSharing(defaults: defaults, followsGPS: false, isEnabled: true)
        await sharing.attach(FakeChatCore())
        await #expect(throws: (any Error).self) { try await sharing.stop(accountId: 2, chatId: 10) }
        #expect(sharing.until(accountId: 2, chatId: 10) != nil)
        #expect(LocationSharing(defaults: defaults, isEnabled: true).until(accountId: 2, chatId: 10) != nil)
    }

    @Test func anUnknownSceneLeavesTheNetworkAlone() {
        #expect(AppModel.runsIO(in: nil) == nil)
    }

    @Test(arguments: [(ScenePhase.active, true), (.inactive, true), (.background, false)])
    func aKnownSceneDecidesTheNetwork(phase: ScenePhase, runs: Bool) {
        #expect(AppModel.runsIO(in: phase) == runs)
    }

    @Test(arguments: [ScenePhase?.none, .active, .background])
    func aCallKeepsTheNetworkRunning(phase: ScenePhase?) {
        #expect(AppModel.runsIO(in: phase, inCall: true) == true)
    }

    @Test(arguments: [ScenePhase?.none, .active, .background])
    func aPauseStopsTheNetworkUntilACallEnds(phase: ScenePhase?) {
        #expect(AppModel.runsIO(in: phase, paused: true) == false)
        #expect(AppModel.runsIO(in: phase, inCall: true, paused: true) == true)
    }
}
