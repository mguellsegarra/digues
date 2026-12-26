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
        let pixel = try samplePixel(in: cg, at: CGPoint(x: 0, y: 0))
        #expect(pixel[2] > 240 && pixel[0] < 15)
    }

    @Test func rotatedCameraPortraitPhotoPreservesRequestedRotation() async throws {
        // Raw landscape sensor (80x40) with .right orientation -> upright portrait (40x80).
        // Raw quadrants: TL=Red, TR=Green, BL=Blue, BR=Yellow.
        // Upright (.right, 90° CW): TL=Blue, TR=Red, BL=Yellow, BR=Green.
        let cameraPhoto = try makeOrientedTestImage(orientation: .right)
        #expect(cameraPhoto.size == CGSize(width: 40, height: 80))

        // 1 tap Rotate (90° CCW, .left) -> landscape (80x40).
        // Rotating upright (TL=Blue, TR=Red, BL=Yellow, BR=Green) 90° CCW:
        // TL=Red, TR=Green, BL=Blue, BR=Yellow.
        var ccw = MediaCropState(originalSize: cameraPhoto.size)
        ccw.orientation = .left
        let ccwResult = try #require(await PhotoCropScreen.render(cameraPhoto, state: ccw))
        #expect(ccwResult.size == CGSize(width: 80, height: 40))
        let ccwCG = try #require(ccwResult.cgImage)
        expectColor(try samplePixel(in: ccwCG, at: CGPoint(x: 10, y: 10)), r: 255, g: 0, b: 0)
        expectColor(try samplePixel(in: ccwCG, at: CGPoint(x: 70, y: 10)), r: 0, g: 255, b: 0)
        expectColor(try samplePixel(in: ccwCG, at: CGPoint(x: 10, y: 30)), r: 0, g: 0, b: 255)
        expectColor(try samplePixel(in: ccwCG, at: CGPoint(x: 70, y: 30)), r: 255, g: 255, b: 0)

        // 3 taps Rotate (90° CW, .right) -> landscape (80x40).
        // Rotating upright (TL=Blue, TR=Red, BL=Yellow, BR=Green) 90° CW:
        // TL=Yellow, TR=Blue, BL=Green, BR=Red.
        var cw = MediaCropState(originalSize: cameraPhoto.size)
        cw.orientation = .right
        let cwResult = try #require(await PhotoCropScreen.render(cameraPhoto, state: cw))
        #expect(cwResult.size == CGSize(width: 80, height: 40))
        let cwCG = try #require(cwResult.cgImage)
        expectColor(try samplePixel(in: cwCG, at: CGPoint(x: 10, y: 10)), r: 255, g: 255, b: 0)
        expectColor(try samplePixel(in: cwCG, at: CGPoint(x: 70, y: 10)), r: 0, g: 0, b: 255)
        expectColor(try samplePixel(in: cwCG, at: CGPoint(x: 10, y: 30)), r: 0, g: 255, b: 0)
        expectColor(try samplePixel(in: cwCG, at: CGPoint(x: 70, y: 30)), r: 255, g: 0, b: 0)
    }

    @Test(arguments: [
        UIImage.Orientation.up, .down, .left, .right,
        .upMirrored, .downMirrored, .leftMirrored, .rightMirrored,
    ])
    func renderMatchesUIKitAcrossAllImageOrientations(orientation: UIImage.Orientation) async throws {
        let image = try makeOrientedTestImage(orientation: orientation)
        let state = MediaCropState(originalSize: image.size)
        let rendered = try #require(await PhotoCropScreen.render(image, state: state))
        let renderedCG = try #require(rendered.cgImage)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let expected = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        let expectedCG = try #require(expected.cgImage)

        #expect(rendered.size == image.size)
        let points = [
            CGPoint(x: image.size.width * 0.25, y: image.size.height * 0.25),
            CGPoint(x: image.size.width * 0.75, y: image.size.height * 0.25),
            CGPoint(x: image.size.width * 0.25, y: image.size.height * 0.75),
            CGPoint(x: image.size.width * 0.75, y: image.size.height * 0.75),
        ]
        for point in points {
            let actual = try samplePixel(in: renderedCG, at: point)
            let want = try samplePixel(in: expectedCG, at: point)
            expectColor(actual, r: want[0], g: want[1], b: want[2])
        }
    }

    @Test func cameraExportCropRotateAndSaveRoundTrip() async throws {
        let cameraPhoto = try makeOrientedTestImage(orientation: .right)
        let attachment = try await AttachmentExport.write(cameraPhoto)
        defer { try? FileManager.default.removeItem(at: attachment.url.deletingLastPathComponent()) }

        let loaded = try #require(await PastedMediaSheet.original(attachment.url))
        #expect(loaded.imageOrientation == .right)
        #expect(loaded.size == CGSize(width: 40, height: 80))

        var state = MediaCropState(originalSize: loaded.size)
        state.orientation = .left
        let rotated = try #require(await PhotoCropScreen.render(loaded, state: state))
        try await PastedMediaSheet.save(rotated, to: attachment.url)

        let saved = try #require(UIImage(contentsOfFile: attachment.url.path))
        #expect(saved.imageOrientation == .up)
        #expect(saved.size == CGSize(width: 80, height: 40))
        let savedCG = try #require(saved.cgImage)
        expectColor(try samplePixel(in: savedCG, at: CGPoint(x: 10, y: 10)), r: 255, g: 0, b: 0)
        expectColor(try samplePixel(in: savedCG, at: CGPoint(x: 70, y: 10)), r: 0, g: 255, b: 0)
        expectColor(try samplePixel(in: savedCG, at: CGPoint(x: 10, y: 30)), r: 0, g: 0, b: 255)
        expectColor(try samplePixel(in: savedCG, at: CGPoint(x: 70, y: 30)), r: 255, g: 255, b: 0)
    }

    @Test func originalLoaderIgnoresRetinaFilenameScale() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let image = try makeOrientedTestImage(orientation: .up)
        let url = dir.appending(path: "photo@2x.jpg")
        try await PastedMediaSheet.save(image, to: url)

        let loaded = try #require(await PastedMediaSheet.original(url))
        #expect(loaded.scale == 1)
        #expect(loaded.size == CGSize(width: 80, height: 40))
    }

    @Test func confirmImmediatelyFinishesInFlightRotationAnimation() throws {
        let image = try makeOrientedTestImage(orientation: .right)
        let view = MediaCropView(
            image: image, state: MediaCropState(originalSize: image.size),
            hasRotationWheel: false, hasPerspective: false)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        view.update(
            containerFrame: view.bounds, rotationDialFrame: .zero, selectorFrame: .zero, transition: .immediate)

        view.rotate90(animated: true)
        #expect(view.isAnimating)
        view.confirmImmediately()
        #expect(!view.isAnimating)
        #expect(view.state.orientation == .left)
    }

    private func makeOrientedTestImage(orientation: UIImage.Orientation) throws -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let raw = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
            UIColor.green.setFill()
            context.fill(CGRect(x: 40, y: 0, width: 40, height: 20))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 20, width: 40, height: 20))
            UIColor.yellow.setFill()
            context.fill(CGRect(x: 40, y: 20, width: 40, height: 20))
        }
        let cg = try #require(raw.cgImage)
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }

    private func samplePixel(in cg: CGImage, at point: CGPoint) throws -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // CGContext has bottom-left origin; flip UIKit top-left y to sample the requested pixel.
        let x = Int(point.x)
        let y = cg.height - 1 - Int(point.y)
        context.draw(cg, in: CGRect(x: -x, y: -y, width: cg.width, height: cg.height))
        return pixel
    }

    private func expectColor(_ pixel: [UInt8], r: UInt8, g: UInt8, b: UInt8) {
        #expect(abs(Int(pixel[0]) - Int(r)) < 20)
        #expect(abs(Int(pixel[1]) - Int(g)) < 20)
        #expect(abs(Int(pixel[2]) - Int(b)) < 20)
    }
}
