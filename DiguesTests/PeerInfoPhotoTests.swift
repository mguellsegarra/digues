import Testing
import UIKit

@testable import Digues

@MainActor
struct PeerInfoPhotoTests {
    @Test func expandedPortraitKeepsDetailAtTheTopAndSoftensTheBandBehindTheName() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "portrait.png")
        let size = CGSize(width: 256, height: 354)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let stripes = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            for x in stride(from: 0, to: 256, by: 8) {
                context.fill(CGRect(x: CGFloat(x), y: 0, width: 4, height: size.height))
            }
        }
        try #require(stripes.pngData()).write(to: file)
        let photo = try #require(await PeerInfoPhoto.load(path: file.path(), width: size.width))
        let before = try contrast(photo.image, at: 330)
        #expect(before > 200)
        #expect(try contrast(photo.shadedImage, at: 24) > 200)
        #expect(try contrast(photo.shadedImage, at: 330) < before / 3)
    }

    private func contrast(_ image: UIImage, at y: Int) throws -> Int {
        let row = try #require(image.cgImage?.cropping(to: CGRect(x: 96, y: y, width: 64, height: 1)))
        var samples = [UInt8](repeating: 0, count: 64)
        try samples.withUnsafeMutableBytes { bytes in
            let context = try #require(
                CGContext(
                    data: bytes.baseAddress, width: 64, height: 1, bitsPerComponent: 8, bytesPerRow: 64,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(row, in: CGRect(x: 0, y: 0, width: 64, height: 1))
        }
        return Int(try #require(samples.max())) - Int(try #require(samples.min()))
    }
}
