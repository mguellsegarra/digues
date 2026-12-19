import CoreGraphics
import Testing

@testable import Digues

struct DictationWaveformTests {
    @Test func fillsTheWidthBeforeAnySampleArrives() {
        let slots = DictationWaveform.slots([], width: 166)
        #expect(slots.count == 37)
        #expect(slots.allSatisfy { $0 == nil })
        #expect(DictationWaveform.slots([], width: 88).count == 20)
    }

    @Test func keepsTheNewestSamplesOnTheRight() {
        let slots = DictationWaveform.slots([0.1, 0.2, 0.3], width: 11)
        #expect(slots == [0.1, 0.2, 0.3].map { CGFloat($0) })
        #expect(DictationWaveform.slots([0.5], width: 11) == [nil, nil, 0.5])
    }
}
