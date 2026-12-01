import SwiftUI

// MARK: - Delivery Status

public enum MessageDeliveryStatus: Sendable, Hashable, CaseIterable {
    /// Queued or transmitting (rotating clock, 6.0s/rev).
    case sending
    /// Sent from client (single checkmark).
    case sent
    /// Accepted by relay/server (single checkmark, Delta Chat `OutDelivered`).
    case delivered
    /// Read receipt received (double checkmark with 6pt overlap).
    case read
    /// Delivery failed (red exclamation badge).
    case failed
}

public enum CheckmarksContext: Sendable, Hashable {
    case bubble
    case chatList
    case mediaOverlay
}

// MARK: - CheckmarksView

public struct CheckmarksView: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }

    private let status: MessageDeliveryStatus
    private let context: CheckmarksContext
    private let tint: Color?
    private let size: CGFloat

    public init(
        status: MessageDeliveryStatus,
        context: CheckmarksContext = .bubble,
        tint: Color? = nil,
        size: CGFloat = 11
    ) {
        self.status = status
        self.context = context
        self.tint = tint
        self.size = size
    }

    public var body: some View {
        let checkWidth = size * 17 / 11
        let checkLeadingInset: CGFloat = -2
        let failedDiameter = max(12, size + 2)
        let isList = context == .chatList
        // The date advances 13pt for an 11pt receipt, including the space before it.
        // The second stroke can draw into the bubble's trailing inset.
        let receiptWidth = max(0, size * 13 / 11 - DiguesMetrics.Bubble.timestampItemSpacing)
        return Group {
            switch status {
            case .sending:
                SendingClockView(
                    color: sendingTint,
                    size: size,
                    animate: !reduceMotion
                )
                // Clock centre 8.5pt past the date: 3pt item spacing + half the 13pt slot - 1.
                .padding(.leading, -1)
            case .sent where context != .chatList, .delivered where context != .chatList, .read where context != .chatList:
                // 11x9 checks, 0.99pt stroke: the read check sits 6pt right of the sent one in a slot that
                // starts 1pt after the date (HStack spacing 3 - 2) and is 17pt wide either way.
                DoubleChecksShape(isRead: status == .read)
                    .stroke(resolvedTint, style: StrokeStyle(lineWidth: 0.99 * size / 11, lineCap: .round, lineJoin: .round))
                    .frame(width: checkWidth, height: size * 9 / 11)
                    .padding(.leading, checkLeadingInset)
            case .sent, .delivered:
                SingleCheckmarkShape()
                    .stroke(
                        resolvedTint,
                        style: StrokeStyle(
                            lineWidth: strokeWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: size * 1.15, height: size)
            case .read:
                DoubleCheckmarkShape(overlapRatio: 6.0 / 11.0)
                    .stroke(
                        resolvedTint,
                        style: StrokeStyle(
                            lineWidth: strokeWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
                    .frame(width: size * 1.68, height: size)
            case .failed:
                FailedIndicatorView(
                    color: theme.bubbles.failedIndicator,
                    size: failedDiameter
                )
            }
        }
        .frame(width: isList ? nil : receiptWidth, height: isList ? nil : failedDiameter, alignment: .leading)
        .animation(.easeInOut(duration: DiguesMotion.checkmarkCrossfadeDuration), value: status)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var strokeWidth: CGFloat {
        max(1.15, size * 0.125)
    }

    private var resolvedTint: Color {
        if let tint { return tint }
        switch context {
        case .bubble:
            return theme.bubbles.outgoingCheckmark
        case .chatList:
            return theme.chatList.checkmark
        case .mediaOverlay:
            return theme.bubbles.mediaOverlayPillText
        }
    }

    private var sendingTint: Color {
        if let tint { return tint }
        switch context {
        case .bubble:
            return theme.bubbles.outgoingSecondaryText
        case .chatList:
            return theme.chatList.timestampText
        case .mediaOverlay:
            return theme.bubbles.mediaOverlayPillText
        }
    }

    private var accessibilityLabel: String {
        switch status {
        case .sending: String(localized: "Sending")
        case .sent: String(localized: "Sent")
        case .delivered: String(localized: "Delivered")
        case .read: String(localized: "delivery.read", defaultValue: "Read", comment: "Message status: it was read")
        case .failed: String(localized: "Failed to send")
        }
    }
}

// MARK: - Vector Shapes

private struct SingleCheckmarkShape: Shape {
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

private struct DoubleCheckmarkShape: Shape {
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

private struct SendingClockView: View {
    let color: Color
    let size: CGFloat
    let animate: Bool

    var body: some View {
        let slotWidth = size * (13.0 / 11.0)
        if animate {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let seconds = timeline.date.timeIntervalSinceReferenceDate
                let minuteAngle = (seconds.truncatingRemainder(dividingBy: 6.0) / 6.0) * 360.0
                clockCanvas(minuteAngleDegrees: minuteAngle)
            }
            .frame(width: slotWidth, height: size)
        } else {
            clockCanvas(minuteAngleDegrees: 45)
                .frame(width: slotWidth, height: size)
        }
    }

    private func clockCanvas(minuteAngleDegrees: Double) -> some View {
        Canvas { context, canvasSize in
            let dialDiameter = min(canvasSize.width, canvasSize.height) - 1.2
            let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
            let radius = dialDiameter * 0.5
            let stroke = max(1.0, size * 0.105)

            let circleRect = CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: dialDiameter,
                height: dialDiameter
            )
            context.stroke(
                Path(ellipseIn: circleRect),
                with: .color(color),
                lineWidth: stroke
            )

            // Static short hour hand (pointing to ~3 o'clock).
            var hourHand = Path()
            hourHand.move(to: center)
            hourHand.addLine(to: CGPoint(x: center.x + radius * 0.45, y: center.y))
            context.stroke(
                hourHand,
                with: .color(color),
                style: StrokeStyle(lineWidth: stroke, lineCap: .round)
            )

            // Rotating minute hand (6.0s per full revolution).
            let radians = (minuteAngleDegrees - 90.0) * .pi / 180.0
            let tip = CGPoint(
                x: center.x + cos(radians) * radius * 0.68,
                y: center.y + sin(radians) * radius * 0.68
            )
            var minuteHand = Path()
            minuteHand.move(to: center)
            minuteHand.addLine(to: tip)
            context.stroke(
                minuteHand,
                with: .color(color),
                style: StrokeStyle(lineWidth: stroke, lineCap: .round)
            )
        }
    }
}

private struct FailedIndicatorView: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(color)
            Text("!")
                .font(.system(size: (size * 0.72).rounded(), weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Previews

private struct CheckmarksPreviewContent: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(MessageDeliveryStatus.allCases, id: \.self) { status in
                HStack(spacing: 16) {
                    Text(String(describing: status))
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .frame(width: 90, alignment: .leading)

                    HStack(spacing: 4) {
                        Text("18:42")
                            .font(DiguesTypography.bubbleTimestamp())
                            .foregroundStyle(theme.bubbles.outgoingSecondaryText)
                        CheckmarksView(status: status, context: .bubble)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(theme.bubbles.outgoingFill, in: Capsule())

                    CheckmarksView(status: status, context: .chatList)

                    HStack(spacing: 4) {
                        Text("18:42")
                            .font(DiguesTypography.bubbleTimestamp())
                            .foregroundStyle(theme.bubbles.mediaOverlayPillText)
                        CheckmarksView(status: status, context: .mediaOverlay)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: DiguesMetrics.Bubble.mediaOverlayPillHeight)
                    .background(theme.bubbles.mediaOverlayPillBackground, in: Capsule())
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.list.plainBackground)
    }
}

#Preview("Light") {
    CheckmarksPreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    CheckmarksPreviewContent()
        .preferredColorScheme(.dark)
}
