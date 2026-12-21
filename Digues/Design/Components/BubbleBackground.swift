import SwiftUI

// MARK: - BubbleBackground

/// Theme-aware fill and optional Classic outline (`1px + 0.25pt`) for `BubbleShape`.
public struct BubbleBackground: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.bubbleCornerRadius) private var cornerRadius
    @Environment(\.bubbleAuxiliaryRadius) private var auxiliaryRadius
    @Environment(\.bubbleTailGutter) private var tailGutter
    @Environment(\.modernBubbleFill) private var modernBubbleFill
    @Environment(RowEntrance.self) private var entrance: RowEntrance?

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
        let effectiveTailGutter = reservesTailGutter && tailGutter > 0
        let shape = BubbleShape(
            direction: direction,
            position: position,
            mainRadius: cornerRadius,
            auxiliaryRadius: auxiliaryRadius,
            tailWidth: effectiveTailGutter ? tailGutter : 0,
            reservesTailGutter: effectiveTailGutter
        )

        let isModernOutline = modernBubbleFill == .outline && direction == .outgoing

        ZStack {
            fillLayer(for: shape)

            if let strokeColor {
                shape.stroke(
                    strokeColor,
                    style: StrokeStyle(
                        lineWidth: isModernOutline ? 1.5 : hairline + DiguesMetrics.Bubble.strokeExtraWidth,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
                .padding(isModernOutline ? 0.75 : 0)
            }
        }
        .opacity(entrance?.fillHidden == true ? 0 : 1)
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
