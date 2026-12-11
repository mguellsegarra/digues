import CoreGraphics
import Testing

@testable import Digues

struct SquareCropTests {
    @Test(arguments: [
        (2.0, CGRect(x: 0.25, y: 0, width: 0.5, height: 1)),
        (0.5, CGRect(x: 0, y: 0.25, width: 1, height: 0.5)),
        (1.0, CGRect(x: 0, y: 0, width: 1, height: 1)),
    ])
    func theRoundCropStartsAsTheLargestCentredSquare(aspect: Double, expected: CGRect) {
        #expect(SquareCrop.centered(aspect: aspect) == expected)
    }

    /// On a 2:1 picture a unit square is twice as tall as it is wide.
    @Test(arguments: [
        (CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.3, y: 0.2), CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.4)),
        (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.4, y: 0.1), CGRect(x: 0.3, y: 0.1, width: 0.2, height: 0.4)),
        (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1), CGRect(x: 0.5, y: 0.5, width: 0.25, height: 0.5)),
    ])
    func aDraggedCornerKeepsTheCropSquareInsideThePicture(anchor: CGPoint, point: CGPoint, expected: CGRect) {
        let rect = SquareCrop.resized(anchor: anchor, to: point, aspect: 2)
        #expect(abs(rect.minX - expected.minX) < 1e-9 && abs(rect.minY - expected.minY) < 1e-9)
        #expect(abs(rect.width - expected.width) < 1e-9 && abs(rect.height - expected.height) < 1e-9)
        #expect(abs(rect.width * 2 - rect.height) < 1e-9)
    }
}
