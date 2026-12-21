import SwiftUI

// MARK: - CheckmarksView

public struct CheckmarksView: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.historyRowId) private var historyRowId
    @Environment(\.modernChat) private var modernChat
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
        let isModernReceipt =
            !isList && modernChat
            && (status == .sending || status == .sent || status == .delivered || status == .read)
        // The date advances 13pt for an 11pt receipt, including the space before it.
        // The second stroke can draw into the bubble's trailing inset.
        let receiptWidth: CGFloat =
            if isModernReceipt {
                18
            } else {
                max(0, size * 13 / 11 - DiguesMetrics.Bubble.timestampItemSpacing)
            }
        let receiptHeight: CGFloat = isModernReceipt ? 12 : failedDiameter
        return Group {
            switch status {
            case .sending:
                if modernChat && !isList {
                    ModernSendingCircleView(color: sendingTint, animate: !reduceMotion)
                } else {
                    SendingClockView(
                        color: sendingTint,
                        size: size,
                        animate: !reduceMotion
                    )
                    // Clock centre 8.5pt past the date: 3pt item spacing + half the 13pt slot - 1.
                    .padding(.leading, isList ? 0 : -1)
                }
            case .sent where isList, .delivered where isList, .read where isList:
                ListChecksShape(isRead: status == .read)
                    .stroke(resolvedTint, style: StrokeStyle(lineWidth: 4.0 / 3, lineCap: .round, lineJoin: .round))
            case .sent, .delivered, .read:
                if modernChat {
                    ModernDoubleCheckView(
                        isRead: status == .read,
                        isDelivered: status == .delivered || status == .read,
                        color: resolvedTint
                    )
                } else {
                    // 11x9 checks, 0.99pt stroke: the read check sits 6pt right of the sent one in a slot that
                    // starts 1pt after the date (HStack spacing 3 - 2) and is 17pt wide either way.
                    DoubleChecksShape(isRead: status == .read)
                        .stroke(
                            resolvedTint,
                            style: StrokeStyle(lineWidth: 0.99 * size / 11, lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: checkWidth, height: size * 9 / 11)
                        .padding(.leading, checkLeadingInset)
                }
            case .failed:
                FailedIndicatorView(
                    color: theme.bubbles.failedIndicator,
                    size: failedDiameter
                )
            }
        }
        // The list gives every status a 24pt slot before the date, so a check ends 4pt short of it.
        .frame(width: isList ? 24 : receiptWidth, height: isList ? 17 : receiptHeight, alignment: isList ? .center : .leading)
        .animation(.easeInOut(duration: DiguesMotion.checkmarkCrossfadeDuration), value: status)
        .id(historyRowId)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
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
            // The dark themes draw the clock as bright as the title, the light ones as grey as the date.
            return theme.isDark ? theme.chatList.titleText : theme.chatList.timestampText
        case .mediaOverlay:
            return theme.bubbles.mediaOverlayPillText
        }
    }

    private var accessibilityLabel: String { status.label }
}

/// Modern-style rotating dashed circle for `.sending` (`12×12` right-aligned inside `18×12`).
private struct ModernSendingCircleView: View {
    let color: Color
    let animate: Bool

    var body: some View {
        if animate {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let angle = (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4) * 360
                dashedCircle(rotationDegrees: angle)
            }
            .frame(width: 18, height: 12, alignment: .trailing)
        } else {
            dashedCircle(rotationDegrees: 0)
                .frame(width: 18, height: 12, alignment: .trailing)
        }
    }

    private func dashedCircle(rotationDegrees: Double) -> some View {
        Circle()
            .stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, dash: [2.2, 2.4]))
            .frame(width: 10.5, height: 10.5)
            .rotationEffect(.degrees(rotationDegrees))
    }
}

/// Modern double-circle checkmarks for Modern mode bubbles:
/// outlined double circles for sent/delivered, filled circles with cutout checkmarks for read.
private struct ModernDoubleCheckView: View {
    let isRead: Bool
    let isDelivered: Bool
    let color: Color

    var body: some View {
        let d: CGFloat = 12
        let overlap: CGFloat = 6
        let totalWidth = d + overlap
        Canvas { ctx, canvasSize in
            let r = d / 2
            let cy = canvasSize.height / 2
            let leftCenter = CGPoint(x: r, y: cy)
            let rightCenter = CGPoint(x: r + overlap, y: cy)
            let strokeWidth = max(1.0, d * 0.11)

            func circlePath(center: CGPoint, radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }

            func checkPath(center: CGPoint, radius: CGFloat) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: center.x - radius * 0.46, y: center.y + radius * 0.04))
                p.addLine(to: CGPoint(x: center.x - radius * 0.12, y: center.y + radius * 0.36))
                p.addLine(to: CGPoint(x: center.x + radius * 0.48, y: center.y - radius * 0.30))
                return p
            }

            let checkStyle = StrokeStyle(lineWidth: max(1.1, d * 0.13), lineCap: .round, lineJoin: .round)

            if isRead {
                // Two overlapping filled circles with cutout checkmarks and a crisp separator gap.
                ctx.fill(circlePath(center: leftCenter, radius: r - 0.3), with: .color(color.opacity(0.75)))
                ctx.blendMode = .destinationOut
                ctx.stroke(checkPath(center: leftCenter, radius: r), with: .color(.black), style: checkStyle)
                ctx.fill(circlePath(center: rightCenter, radius: r + 0.6), with: .color(.black))
                ctx.blendMode = .normal
                ctx.fill(circlePath(center: rightCenter, radius: r - 0.3), with: .color(color))
                ctx.blendMode = .destinationOut
                ctx.stroke(checkPath(center: rightCenter, radius: r), with: .color(.black), style: checkStyle)
            } else {
                // Outlined circle(s) with crisp checkmark inside both circles when delivered.
                if isDelivered {
                    ctx.stroke(
                        circlePath(center: leftCenter, radius: r - strokeWidth / 2),
                        with: .color(color.opacity(0.85)), lineWidth: strokeWidth)
                    ctx.stroke(
                        checkPath(center: leftCenter, radius: r * 0.85),
                        with: .color(color.opacity(0.85)), style: checkStyle)
                    ctx.blendMode = .destinationOut
                    ctx.fill(circlePath(center: rightCenter, radius: r + 0.5), with: .color(.black))
                    ctx.blendMode = .normal
                }
                let mainCenter = isDelivered ? rightCenter : leftCenter
                ctx.stroke(
                    circlePath(center: mainCenter, radius: r - strokeWidth / 2),
                    with: .color(color.opacity(0.95)), lineWidth: strokeWidth)
                ctx.stroke(checkPath(center: mainCenter, radius: r * 0.85), with: .color(color.opacity(0.95)), style: checkStyle)
            }
        }
        .compositingGroup()
        .frame(width: totalWidth, height: d)
    }
}

/// Chat list checks in a 24pt box centred on the date line: a 3.5pt and a 7.5x8pt arm; read adds a second long arm
/// 4pt to the right.
private struct ListChecksShape: Shape {
    let isRead: Bool

    func path(in rect: CGRect) -> Path {
        let y = rect.midY - 12.83
        func p(_ px: CGFloat, _ py: CGFloat) -> CGPoint { CGPoint(x: rect.minX + px, y: y + py) }
        var path = Path()
        if isRead {
            path.move(to: p(5, 13))
            path.addLine(to: p(8.5, 16.5))
            path.addLine(to: p(15.7, 8.46))
            path.move(to: p(12.5, 16.5))
            path.addLine(to: p(19.7, 8.46))
        } else {
            path.move(to: p(9, 13))
            path.addLine(to: p(12.5, 16.5))
            path.addLine(to: p(19.7, 8.46))
        }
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
