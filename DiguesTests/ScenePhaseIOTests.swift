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
}
