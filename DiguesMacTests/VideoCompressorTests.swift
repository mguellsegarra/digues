import CoreGraphics
import Testing

@testable import Digues

struct VideoCompressorTests {
    @Test func highQualityKeepsMoreOfALargeVideoWithoutUpscalingSmallClips() {
        let size = CGSize(width: 1920, height: 1080)
        #expect(VideoCompressor.outputSize(for: size).width == 848)
        #expect(VideoCompressor.outputSize(for: size, quality: .high) == size)
        let small = CGSize(width: 320, height: 240)
        #expect(VideoCompressor.outputSize(for: small, quality: .high) == small)
    }
}
