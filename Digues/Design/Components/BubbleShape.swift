import SwiftUI

// MARK: - Direction & Merge Position

public enum BubbleDirection: Sendable, Hashable {
    case incoming
    case outgoing

    /// Standard text bubble content insets (top/bottom 6pt ± hairline, horizontal 11pt, plus 6pt tail gutter).
    public func textContentInsets(
        hairline: CGFloat = 0,
        includeTailGutter: Bool = true,
        horizontalInset: CGFloat = DiguesMetrics.Bubble.textHorizontalInset
    ) -> EdgeInsets {
        let gutter = includeTailGutter ? DiguesMetrics.Bubble.tailProtrusion : 0
        return EdgeInsets(
            top: DiguesMetrics.Bubble.textTopInset + hairline,
            leading: horizontalInset + (self == .incoming ? gutter : 0),
            bottom: max(0, DiguesMetrics.Bubble.textBottomInset - hairline),
            trailing: horizontalInset + (self == .outgoing ? gutter : 0)
        )
    }
}

public enum BubbleMergePosition: Sendable, Hashable, CaseIterable {
    /// Standalone bubble (no merged neighbors): all 16pt corners, tail drawn.
    case standalone
    /// First bubble in a merged cluster (neighbor below): inner bottom corner 8pt, no tail.
    case first
    /// Middle bubble in a merged cluster (neighbors above and below): both inner corners 8pt, no tail.
    case middle
    /// Last bubble in a merged cluster (neighbor above): inner top corner 8pt, tail drawn.
    case last
    /// Bubble seated above attached action/keyboard buttons: both bottom corners 8pt, no tail.
    case aboveButtons
    /// Lifted inside a context menu: all 16pt corners, no tail, no tail gutter.
    case extracted

    public var drawsTail: Bool {
        switch self {
        case .standalone, .last:
            true
        case .first, .middle, .aboveButtons, .extracted:
            false
        }
    }

    public static func from(hasMergedAbove: Bool, hasMergedBelow: Bool) -> BubbleMergePosition {
        switch (hasMergedAbove, hasMergedBelow) {
        case (false, false):
            .standalone
        case (false, true):
            .first
        case (true, true):
            .middle
        case (true, false):
            .last
        }
    }
}

// MARK: - Corner Radii

public struct BubbleCornerRadii: Sendable, Hashable {
    public let topLeft: CGFloat
    public let topRight: CGFloat
    public let bottomLeft: CGFloat
    public let bottomRight: CGFloat

    public init(topLeft: CGFloat, topRight: CGFloat, bottomLeft: CGFloat, bottomRight: CGFloat) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }

    /// Resolves the 4-corner radius matrix for `direction` and `position` per UI spec §3.3.
    public static func resolve(
        direction: BubbleDirection,
        position: BubbleMergePosition,
        mainRadius: CGFloat = DiguesMetrics.Bubble.mainRadius,
        auxiliaryRadius: CGFloat = DiguesMetrics.Bubble.auxiliaryRadius
    ) -> BubbleCornerRadii {
        let canMerge = mainRadius >= DiguesMetrics.Bubble.mergeCornerThreshold
        let merged = canMerge ? auxiliaryRadius : mainRadius

        // Canonical outgoing radii: [TL, TR, BL, BR] where TR/BR sit on the merged edge.
        let outgoing: BubbleCornerRadii
        switch position {
        case .standalone, .extracted:
            outgoing = BubbleCornerRadii(
                topLeft: mainRadius,
                topRight: mainRadius,
                bottomLeft: mainRadius,
                bottomRight: mainRadius
            )
        case .first:
            outgoing = BubbleCornerRadii(
                topLeft: mainRadius,
                topRight: mainRadius,
                bottomLeft: mainRadius,
                bottomRight: merged
            )
        case .middle:
            outgoing = BubbleCornerRadii(
                topLeft: mainRadius,
                topRight: merged,
                bottomLeft: mainRadius,
                bottomRight: merged
            )
        case .last:
            outgoing = BubbleCornerRadii(
                topLeft: mainRadius,
                topRight: merged,
                bottomLeft: mainRadius,
                bottomRight: mainRadius
            )
        case .aboveButtons:
            outgoing = BubbleCornerRadii(
                topLeft: mainRadius,
                topRight: mainRadius,
                bottomLeft: merged,
                bottomRight: merged
            )
        }

        switch direction {
        case .outgoing:
            return outgoing
        case .incoming:
            return BubbleCornerRadii(
                topLeft: outgoing.topRight,
                topRight: outgoing.topLeft,
                bottomLeft: outgoing.bottomRight,
                bottomRight: outgoing.bottomLeft
            )
        }
    }
}

// MARK: - BubbleShape

/// Chat bubble `Shape` with cluster-aware corner merging and an analytical curved tail.
///
/// The bubble body is inset by `tailWidth` (default `6pt`) on the tail edge so every bubble in a merged
/// cluster aligns along the same vertical edge, while `.standalone` and `.last` tails sweep cleanly into
/// that gutter.
public struct BubbleShape: Shape, Sendable {
    public let direction: BubbleDirection
    public let position: BubbleMergePosition
    public let mainRadius: CGFloat
    public let auxiliaryRadius: CGFloat
    public let tailWidth: CGFloat
    public let reservesTailGutter: Bool

    public init(
        direction: BubbleDirection,
        position: BubbleMergePosition = .standalone,
        mainRadius: CGFloat = DiguesMetrics.Bubble.mainRadius,
        auxiliaryRadius: CGFloat = DiguesMetrics.Bubble.auxiliaryRadius,
        tailWidth: CGFloat = DiguesMetrics.Bubble.tailProtrusion,
        reservesTailGutter: Bool = true
    ) {
        self.direction = direction
        self.position = position
        self.mainRadius = mainRadius
        self.auxiliaryRadius = auxiliaryRadius
        self.tailWidth = tailWidth
        self.reservesTailGutter = reservesTailGutter
    }

    public func path(in bounds: CGRect) -> Path {
        let inset = DiguesMetrics.Bubble.backgroundInset
        let rect = bounds.insetBy(dx: inset, dy: inset)
        guard rect.width > 0, rect.height > 0 else { return Path() }

        let canonicalRadii = BubbleCornerRadii.resolve(
            direction: .outgoing,
            position: position,
            mainRadius: mainRadius,
            auxiliaryRadius: auxiliaryRadius
        )

        let effectiveTailWidth: CGFloat =
            (position == .extracted || !reservesTailGutter)
            ? 0
            : min(tailWidth, rect.width * 0.25)

        let canonicalPath = buildOutgoingPath(
            in: rect,
            radii: canonicalRadii,
            tailWidth: effectiveTailWidth,
            drawsTail: position.drawsTail && effectiveTailWidth > 0
        )

        switch direction {
        case .outgoing:
            return canonicalPath
        case .incoming:
            let mirror = CGAffineTransform(translationX: rect.minX + rect.maxX, y: 0)
                .scaledBy(x: -1, y: 1)
            return canonicalPath.applying(mirror)
        }
    }

    private func buildOutgoingPath(
        in rect: CGRect,
        radii: BubbleCornerRadii,
        tailWidth: CGFloat,
        drawsTail: Bool
    ) -> Path {
        let minX = rect.minX
        let minY = rect.minY
        let maxY = rect.maxY
        let bodyMaxX = max(minX, rect.maxX - tailWidth)
        let bodyWidth = bodyMaxX - minX
        let bodyHeight = rect.height
        let maxRadius = min(bodyWidth * 0.5, bodyHeight * 0.5)

        let tl = min(radii.topLeft, maxRadius)
        let tr = min(radii.topRight, maxRadius)
        let bl = min(radii.bottomLeft, maxRadius)
        let br = min(radii.bottomRight, maxRadius)

        var path = Path()

        // Start after top-left corner arc.
        path.move(to: CGPoint(x: minX + tl, y: minY))

        // Top edge + top-right corner.
        path.addLine(to: CGPoint(x: bodyMaxX - tr, y: minY))
        if tr > 0 {
            path.addArc(
                center: CGPoint(x: bodyMaxX - tr, y: minY + tr),
                radius: tr,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
        }

        // Right edge + bottom-right corner (with or without curved tail).
        if drawsTail {
            addCurvedTail(to: &path, wallX: bodyMaxX, minY: minY + tr, maxY: maxY, cornerRadius: br)
        } else {
            path.addLine(to: CGPoint(x: bodyMaxX, y: maxY - br))
            if br > 0 {
                path.addArc(
                    center: CGPoint(x: bodyMaxX - br, y: maxY - br),
                    radius: br,
                    startAngle: .degrees(0),
                    endAngle: .degrees(90),
                    clockwise: false
                )
            }
        }

        // Bottom edge + bottom-left corner.
        path.addLine(to: CGPoint(x: minX + bl, y: maxY))
        if bl > 0 {
            path.addArc(
                center: CGPoint(x: minX + bl, y: maxY - bl),
                radius: bl,
                startAngle: .degrees(90),
                endAngle: .degrees(180),
                clockwise: false
            )
        }

        // Left edge + top-left corner.
        path.addLine(to: CGPoint(x: minX, y: minY + tl))
        if tl > 0 {
            path.addArc(
                center: CGPoint(x: minX + tl, y: minY + tl),
                radius: tl,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        }

        path.closeSubpath()
        return path
    }

    /// Bubble tail, in points from the body's tail wall `w` and bottom `b`: the wall runs down to the
    /// top ellipse's tangent 8.5pt above the bottom; the upper edge follows that ellipse (centre 11.5pt out, radii
    /// 11.5 x 10.5) to the tip on the bottom line, 4.75pt out; the lower edge is the bottom ellipse's quad curve
    /// (from 4.5pt out, control 9pt in, to 8.5pt up) back to where it meets the bottom corner arc, which closes it.
    private func addCurvedTail(to path: inout Path, wallX w: CGFloat, minY: CGFloat, maxY b: CGFloat, cornerRadius br: CGFloat) {
        path.addLine(to: CGPoint(x: w, y: max(minY, b - 8.5)))
        path.addArc(
            center: .zero, radius: 1, startAngle: .degrees(180), endAngle: .radians(.pi - asin(8.5 / 10.5)),
            clockwise: true, transform: CGAffineTransform(translationX: w + 11.5, y: b - 8.5).scaledBy(x: 11.5, y: 10.5))
        let p0 = CGPoint(x: w - 9, y: b - 8.5), p1 = CGPoint(x: w - 9, y: b), p2 = CGPoint(x: w + 4.5, y: b)
        path.addLine(to: p2)
        let center = CGPoint(x: w - br, y: b - br)
        let t = Self.cornerCrossing(p0: p0, p1: p1, p2: p2, center: center, radius: br)
        let join = Self.quad(p0, p1, p2, t)
        // The part of the curve from t to its end, reversed (de Casteljau control).
        path.addQuadCurve(to: join, control: CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t))
        guard br > 0 else { return }
        path.addArc(
            center: center, radius: br, startAngle: .radians(atan2(join.y - center.y, join.x - center.x)),
            endAngle: .degrees(90), clockwise: false)
    }

    static func quad(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * p0.x + 2 * u * t * p1.x + t * t * p2.x, y: u * u * p0.y + 2 * u * t * p1.y + t * t * p2.y)
    }

    /// Where the tail's lower curve leaves the corner circle: it starts inside it and ends outside, so bisect.
    static func cornerCrossing(p0: CGPoint, p1: CGPoint, p2: CGPoint, center: CGPoint, radius: CGFloat) -> CGFloat {
        func inside(_ t: CGFloat) -> Bool { let q = quad(p0, p1, p2, t); return hypot(q.x - center.x, q.y - center.y) < radius }
        guard inside(0) else { return 0 }
        var lo: CGFloat = 0, hi: CGFloat = 1
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if inside(mid) { lo = mid } else { hi = mid }
        }
        return hi
    }
}

// MARK: - BubbleBackground

/// Theme-aware fill and optional Classic outline (`1px + 0.25pt`) for `BubbleShape`.
public struct BubbleBackground: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.bubbleCornerRadius) private var cornerRadius

    private let direction: BubbleDirection
    private let position: BubbleMergePosition
    private let isHighlighted: Bool
    private let reservesTailGutter: Bool

    public init(
        direction: BubbleDirection,
        position: BubbleMergePosition = .standalone,
        isHighlighted: Bool = false,
        reservesTailGutter: Bool = true
    ) {
        self.direction = direction
        self.position = position
        self.isHighlighted = isHighlighted
        self.reservesTailGutter = reservesTailGutter
    }

    public var body: some View {
        let shape = BubbleShape(
            direction: direction,
            position: position,
            mainRadius: cornerRadius,
            reservesTailGutter: reservesTailGutter
        )

        ZStack {
            fillLayer(for: shape)

            if let strokeColor {
                shape.stroke(
                    strokeColor,
                    style: StrokeStyle(
                        lineWidth: hairline + DiguesMetrics.Bubble.strokeExtraWidth,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }
        }
    }

    @ViewBuilder
    private func fillLayer(for shape: BubbleShape) -> some View {
        if isHighlighted {
            shape.fill(
                direction == .outgoing
                    ? theme.bubbles.outgoingHighlightedFill
                    : theme.bubbles.incomingHighlightedFill
            )
        } else {
            switch direction {
            case .incoming:
                shape.fill(theme.bubbles.incomingFill)
            case .outgoing:
                let colors = theme.bubbles.outgoingFillColors
                if colors.count > 1 {
                    shape.fill(
                        LinearGradient(
                            colors: colors,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                } else {
                    shape.fill(theme.bubbles.outgoingFill)
                }
            }
        }
    }

    private var strokeColor: Color? {
        direction == .outgoing ? theme.bubbles.outgoingStroke : theme.bubbles.incomingStroke
    }
}

// MARK: - Previews

private struct BubbleShapePreviewContent: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    var body: some View {
        ZStack {
            ChatWallpaperView()

            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    sampleBubble("First incoming bubble", direction: .incoming, position: .first)
                    sampleBubble("Middle merged message", direction: .incoming, position: .middle)
                    sampleBubble("Last in cluster gets the tail", direction: .incoming, position: .last)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 0) {
                    sampleBubble("First outgoing", direction: .outgoing, position: .first)
                    sampleBubble("Middle outgoing message", direction: .outgoing, position: .middle)
                    sampleBubble("Tail only on the last bubble!", direction: .outgoing, position: .last)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)

                HStack {
                    sampleBubble("Standalone", direction: .incoming, position: .standalone)
                    Spacer()
                    sampleBubble("Extracted", direction: .outgoing, position: .extracted)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func sampleBubble(
        _ text: String,
        direction: BubbleDirection,
        position: BubbleMergePosition
    ) -> some View {
        Text(text)
            .font(DiguesTypography.messageBody())
            .foregroundStyle(direction == .outgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
            .padding(direction.textContentInsets(hairline: hairline, includeTailGutter: position != .extracted))
            .background(BubbleBackground(direction: direction, position: position))
    }
}

#Preview("Light") {
    BubbleShapePreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    BubbleShapePreviewContent()
        .preferredColorScheme(.dark)
}
