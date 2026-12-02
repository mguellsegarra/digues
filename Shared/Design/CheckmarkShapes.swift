import SwiftUI

/// Delivery checkmarks drawn by both apps: the bubble receipt and the chat list status.
struct SingleCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.10, y: rect.minY + h * 0.56))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.38, y: rect.minY + h * 0.84))
        path.addLine(to: CGPoint(x: rect.minX + w * 0.92, y: rect.minY + h * 0.18))
        return path
    }
}

/// generateCheckImage paths in its 11pt box (offset by 1,1): the full check, and for read a partial one (the long
/// stroke only) 6pt to the right.
struct DoubleChecksShape: Shape {
    let isRead: Bool

    func path(in rect: CGRect) -> Path {
        let k = rect.height / 9
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        path.move(to: p(1, 5))
        path.addLine(to: p(3.95, 7.95))
        path.addLine(to: p(10.5, 1))
        if isRead {
            path.move(to: p(7.5, 8))
            path.addLine(to: p(14, 1))
        }
        return path
    }
}

struct DoubleCheckmarkShape: Shape {
    let overlapRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        let h = rect.height
        let singleWidth = h * 1.15
        let offset = h * overlapRatio

        var path = Path()
        // First (leading) checkmark.
        path.move(to: CGPoint(x: rect.minX + singleWidth * 0.06, y: rect.minY + h * 0.56))
        path.addLine(to: CGPoint(x: rect.minX + singleWidth * 0.34, y: rect.minY + h * 0.84))
        path.addLine(to: CGPoint(x: rect.minX + singleWidth * 0.88, y: rect.minY + h * 0.18))

        // Second (trailing) checkmark shifted right by 6pt (at 11pt size), trimmed at the valley so strokes never collide.
        let secondOriginX = rect.minX + offset
        path.move(to: CGPoint(x: secondOriginX + singleWidth * 0.25, y: rect.minY + h * 0.75))
        path.addLine(to: CGPoint(x: secondOriginX + singleWidth * 0.34, y: rect.minY + h * 0.84))
        path.addLine(to: CGPoint(x: secondOriginX + singleWidth * 0.88, y: rect.minY + h * 0.18))
        return path
    }
}
