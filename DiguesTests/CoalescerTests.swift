import Testing

@testable import Digues

@MainActor
struct CoalescerTests {
    @Test func cancellingDropsPendingRunsAndTheNextRunStartsAtOnce() async {
        let coalescer = Coalescer()
        var runs: [String] = []
        let (gate, open) = AsyncStream<Void>.makeStream()
        let first = coalescer.run {
            runs.append("first")
            // Ends on cancellation, so the test needs no timing.
            for await _ in gate {}
        }
        // Asked while the first runs: it would run that work again, unless cancelled.
        coalescer.run {}
        coalescer.cancel()
        await coalescer.run { runs.append("fresh") }.value
        await first.value
        open.finish()

        #expect(runs.filter { $0 == "first" }.count == 1)
        #expect(runs.contains("fresh"))
    }
}
