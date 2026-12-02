import AppKit
import SwiftUI

/// The iPhone's delivery receipt (clock, checks, failed badge), drawn with the same shapes and proportions.
enum ReceiptGlyph {
    enum Context { case bubble, list }

    /// Width the receipt takes after the time, matching the iPhone's slot for an `size`-point receipt.
    static func width(_ status: MessageDeliveryStatus, context: Context, size: CGFloat) -> CGFloat {
        switch (status, context) {
        case (.failed, _): max(12, size + 2)
        case (_, .bubble): size * 13 / 11
        case (.read, .list): size * 1.68
        case (.sending, .list): size * 13 / 11
        case (_, .list): size * 1.15
        }
    }

    /// Draws into `rect`, whose height is the line the receipt sits on; checks and clock centre on it.
    static func draw(
        _ status: MessageDeliveryStatus, context: Context, size: CGFloat, in rect: CGRect, color: NSColor,
        clockColor: NSColor, failedColor: NSColor, in cg: CGContext
    ) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        switch status {
        case .sending:
            let diameter = size - 1.2
            let center = CGPoint(x: rect.minX + size * 13 / 22, y: rect.midY)
            let stroke = max(1, size * 0.105)
            cg.setStrokeColor(clockColor.cgColor)
            cg.setLineWidth(stroke)
            cg.strokeEllipse(
                in: CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter))
            let radius = diameter / 2
            cg.move(to: center)
            cg.addLine(to: CGPoint(x: center.x + radius * 0.45, y: center.y))
            // The minute hand stands at 45°, the iPhone's still frame when motion is reduced.
            let angle = -45.0 * Double.pi / 180
            cg.move(to: center)
            cg.addLine(to: CGPoint(x: center.x + cos(angle) * radius * 0.68, y: center.y + sin(angle) * radius * 0.68))
            cg.strokePath()
        case .failed:
            let diameter = max(12, size + 2)
            let circle = CGRect(x: rect.minX, y: rect.midY - diameter / 2, width: diameter, height: diameter)
            cg.setFillColor(failedColor.cgColor)
            cg.fillEllipse(in: circle)
            let mark = NSAttributedString(
                string: "!",
                attributes: [
                    .font: NSFont.systemFont(ofSize: (diameter * 0.72).rounded(), weight: .bold),
                    .foregroundColor: NSColor.white,
                ])
            let markSize = mark.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
            mark.draw(at: CGPoint(x: circle.midX - markSize.width / 2, y: circle.midY - markSize.height / 2))
            NSGraphicsContext.restoreGraphicsState()
        case .sent, .delivered, .read:
            let path: Path
            let width: CGFloat
            switch context {
            case .bubble:
                // 11×9 checks with a 0.99 pt stroke, starting 1 pt after the time as on the iPhone.
                width = size * 17 / 11
                let height = size * 9 / 11
                path = DoubleChecksShape(isRead: status == .read)
                    .path(in: CGRect(x: rect.minX - 2, y: rect.midY - height / 2, width: width, height: height))
                cg.setLineWidth(0.99 * size / 11)
            case .list:
                width = status == .read ? size * 1.68 : size * 1.15
                let frame = CGRect(x: rect.minX, y: rect.midY - size / 2, width: width, height: size)
                path =
                    status == .read
                    ? DoubleCheckmarkShape(overlapRatio: 6 / 11).path(in: frame) : SingleCheckmarkShape().path(in: frame)
                cg.setLineWidth(max(1.15, size * 0.125))
            }
            cg.setStrokeColor(color.cgColor)
            cg.addPath(path.cgPath)
            cg.strokePath()
        }
    }
}
