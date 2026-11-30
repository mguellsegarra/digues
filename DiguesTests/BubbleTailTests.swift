import CoreGraphics
import Testing

@testable import Digues

struct BubbleTailTests {
    /// The tail's lower curve leaves the 16pt corner arc about 3pt above the bottom.
    @Test func lowerCurveJoinsCornerArc() {
        let w: CGFloat = 100, b: CGFloat = 50, r: CGFloat = 16
        let p0 = CGPoint(x: w - 9, y: b - 8.5), p1 = CGPoint(x: w - 9, y: b), p2 = CGPoint(x: w + 4.5, y: b)
        let center = CGPoint(x: w - r, y: b - r)
        let t = BubbleShape.cornerCrossing(p0: p0, p1: p1, p2: p2, center: center, radius: r)
        let join = BubbleShape.quad(p0, p1, p2, t)
        #expect(abs(hypot(join.x - center.x, join.y - center.y) - r) < 0.01)
        #expect(abs(join.x - (w - 6.7)) < 0.3)
        #expect(abs(join.y - (b - 3.1)) < 0.3)
    }

    @Test func mediaFlareReachesThreePointsPastTheEdge() {
        let flare = MediaClipShape.flare(edgeX: 200, bottom: 100).boundingRect
        #expect(abs(flare.maxX - 203.02) < 0.05)
        #expect(abs(flare.minY - 92.5) < 0.01)
        let mirrored = MediaClipShape.flare(edgeX: 200, bottom: 100, mirrorAround: 150).boundingRect
        #expect(abs(mirrored.minX - 96.98) < 0.05)
    }
}
