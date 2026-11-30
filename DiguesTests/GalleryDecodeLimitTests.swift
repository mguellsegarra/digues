import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Digues

struct GalleryDecodeLimitTests {
    private func gif(frames: Int, side: Int) throws -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        let destination = try #require(CGImageDestinationCreateWithURL(path as CFURL, UTType.gif.identifier as CFString, frames, nil))
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        for _ in 0..<frames { CGImageDestinationAddImage(destination, image, nil) }
        #expect(CGImageDestinationFinalize(destination))
        return path.path
    }

    @Test func smallGIFAnimates() throws {
        let image = try #require(UIImage.gallery(contentsOfFile: gif(frames: 3, side: 8)))
        #expect(image.images?.count == 3)
    }

    @Test func tooManyFramesShowsFirstFrameOnly() throws {
        let image = try #require(UIImage.gallery(contentsOfFile: gif(frames: UIImage.maxFrames + 1, side: 4)))
        #expect(image.images == nil)
    }

    @Test func tooManyPixelsShowsFirstFrameOnly() throws {
        // 31 frames of 1024² is just over 32 Mpx.
        let image = try #require(UIImage.gallery(contentsOfFile: gif(frames: 31, side: 1024)))
        #expect(image.images == nil)
        #expect(max(image.size.width, image.size.height) <= CGFloat(UIImage.maxStillSide))
    }
}
