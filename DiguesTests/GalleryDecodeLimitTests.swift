import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import Digues

struct GalleryDecodeLimitTests {
    @MainActor @Test func preparedPhotosStayWarmUntilTheHistoryCanDisplayThem() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side = CGSize(width: 1280, height: 1280)
        let jpeg = UIGraphicsImageRenderer(size: side, format: format).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(origin: .zero, size: side))
        }
        let photos = (0..<12).map { directory.appending(path: "\($0).jpg") }
        for photo in photos {
            try jpeg.write(to: photo)
            _ = try #require(await BubbleImageCache.load(photo.path, isVideo: false))
        }
        #expect(photos.allSatisfy { BubbleImageCache.cached($0.path) != nil })
    }

    private func gif(frames: Int, side: Int) throws -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        let destination = try #require(
            CGImageDestinationCreateWithURL(path as CFURL, UTType.gif.identifier as CFString, frames, nil))
        let context = try #require(
            CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        for _ in 0..<frames { CGImageDestinationAddImage(destination, image, nil) }
        #expect(CGImageDestinationFinalize(destination))
        return path.path
    }

    @Test func downsampledIsCachedUntilTheFileChanges() throws {
        let path = try gif(frames: 1, side: 8)
        let first = try #require(UIImage.downsampled(contentsOfFile: path, maxPixelSize: 300))
        #expect(UIImage.downsampled(contentsOfFile: path, maxPixelSize: 300) === first)
        // A replaced avatar keeps its path.
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.moveItem(atPath: gif(frames: 1, side: 4), toPath: path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: path)
        #expect(UIImage.downsampled(contentsOfFile: path, maxPixelSize: 300)?.size.width == 4)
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
