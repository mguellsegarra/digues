import Testing

@testable import Digues

struct PinnedCycleTests {
    @Test(arguments: [(nil, [1, 2, 3], 2), (2, [1, 2, 3], 1), (9, [1, 2, 3], 2), (nil, [], nil)] as [(Int?, [Int], Int?)])
    func showsTheRememberedPinOrTheNewest(id: Int?, ids: [Int], shown: Int?) {
        #expect(PinnedCycle.shown(id, in: ids) == shown)
    }

    @Test(arguments: [(2, 1), (1, 0), (0, nil)] as [(Int, Int?)])
    func stepsBackThenFollowsTheNewestAgain(index: Int, previous: Int?) {
        #expect(PinnedCycle.previous(index) == previous)
    }
}
