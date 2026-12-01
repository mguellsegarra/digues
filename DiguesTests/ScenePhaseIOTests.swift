import SwiftUI
import Testing

@testable import Digues

struct ScenePhaseIOTests {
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
}
