import PhotoCrop
import Testing
import UIKit

@testable import Digues

@MainActor
struct PhotoCropTests {
    @Test func mirroredCropExportsTheSelectedSideAtOriginalResolution() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 40, y: 0, width: 40, height: 40))
        }
        var state = MediaCropState(originalSize: image.size)
        state.mirrored = true
        state.cropRect = CGRect(x: 0, y: 0, width: 40, height: 40)
        let result = try #require(await PhotoCropScreen.render(image, state: state))
        #expect(result.size == state.cropRect.size)
        let cg = try #require(result.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixel[2] > 240 && pixel[0] < 15)
    }
}
