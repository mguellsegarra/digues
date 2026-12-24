// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
import SwiftUI
import UIKit

// MARK: - ViewportGradientHost

/// Tracks live outgoing gradient views so scroll and layout ticks remap each bubble to the upright viewport.
@MainActor
final class ViewportGradientHost {
    weak var referenceView: UIView?
    private let views = NSHashTable<ViewportGradientUIView>.weakObjects()

    func register(_ view: ViewportGradientUIView) {
        views.add(view)
    }

    func unregister(_ view: ViewportGradientUIView) {
        views.remove(view)
    }

    func updateAll() {
        for view in views.allObjects {
            view.updateGradient()
        }
    }
}

extension EnvironmentValues {
    @Entry var viewportGradientHost: ViewportGradientHost? = nil
}

final class ViewportGradientUIView: UIView {
    override static var layerClass: AnyClass { CAGradientLayer.self }

    private var gradientLayer: CAGradientLayer? { layer as? CAGradientLayer }
    private var uiColors: [UIColor] = []
    private var angleRadians: Double = 0
    private weak var host: ViewportGradientHost?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(colors: [Color], angleRadians: Double, host: ViewportGradientHost) {
        if self.host !== host {
            self.host?.unregister(self)
            self.host = host
            host.register(self)
        }
        self.angleRadians = angleRadians
        uiColors = colors.map { UIColor($0) }
        if window != nil {
            applyColors()
            updateGradient()
        }
    }

    func detach() {
        host?.unregister(self)
        host = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            applyColors()
            updateGradient()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateGradient()
    }

    /// Maps an angle-oriented gradient spanning `referenceFrame` (in local points) into this view's unit square.
    nonisolated static func gradientPoints(
        referenceFrame: CGRect, bounds: CGRect, angleRadians: Double
    ) -> (start: CGPoint, end: CGPoint) {
        guard bounds.width > 0, bounds.height > 0, abs(referenceFrame.width) >= 1, abs(referenceFrame.height) >= 1 else {
            return (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
        }
        let sx = sin(angleRadians)
        let sy = -cos(angleRadians)
        let maxAxis = max(abs(sx), abs(sy))
        let scale = maxAxis > 0 ? 0.5 / maxAxis : 0.5
        let startRef = CGPoint(x: 0.5 + sx * scale, y: 0.5 + sy * scale)
        let endRef = CGPoint(x: 0.5 - sx * scale, y: 0.5 - sy * scale)

        let refMinX = (referenceFrame.minX - bounds.minX) / bounds.width
        let refMaxX = (referenceFrame.maxX - bounds.minX) / bounds.width
        let refMinY = (referenceFrame.minY - bounds.minY) / bounds.height
        let refMaxY = (referenceFrame.maxY - bounds.minY) / bounds.height

        func lerp(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return (
            CGPoint(x: lerp(startRef.x, refMinX, refMaxX), y: lerp(startRef.y, refMinY, refMaxY)),
            CGPoint(x: lerp(endRef.x, refMinX, refMaxX), y: lerp(endRef.y, refMinY, refMaxY))
        )
    }

    func updateGradient() {
        guard let gradientLayer else { return }
        let points: (start: CGPoint, end: CGPoint)
        if let window, let ref = host?.referenceView, ref.window === window, bounds.width > 0, bounds.height > 0,
            ref.bounds.width > 0, ref.bounds.height > 0
        {
            let topLeft = convert(CGPoint(x: ref.bounds.minX, y: ref.bounds.minY), from: ref)
            let bottomRight = convert(CGPoint(x: ref.bounds.maxX, y: ref.bounds.maxY), from: ref)
            let refFrame = CGRect(
                x: min(topLeft.x, bottomRight.x),
                y: min(topLeft.y, bottomRight.y),
                width: abs(bottomRight.x - topLeft.x),
                height: abs(bottomRight.y - topLeft.y))
            points = Self.gradientPoints(referenceFrame: refFrame, bounds: bounds, angleRadians: angleRadians)
        } else {
            let fallback = ColorOrGradientSetting.gradientPoints(angleRadians: angleRadians, isCircle: false)
            points = (CGPoint(x: fallback.start.x, y: fallback.start.y), CGPoint(x: fallback.end.x, y: fallback.end.y))
        }
        let changed =
            abs(gradientLayer.startPoint.x - points.start.x) > 0.0005
            || abs(gradientLayer.startPoint.y - points.start.y) > 0.0005
            || abs(gradientLayer.endPoint.x - points.end.x) > 0.0005
            || abs(gradientLayer.endPoint.y - points.end.y) > 0.0005
        guard changed else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.startPoint = points.start
        gradientLayer.endPoint = points.end
        CATransaction.commit()
    }

    private func applyColors() {
        guard window != nil, let gradientLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = uiColors.map { $0.resolvedColor(with: traitCollection).cgColor }
        CATransaction.commit()
    }
}

private struct ViewportGradientFill: UIViewRepresentable {
    let colors: [Color]
    let angleRadians: Double
    let host: ViewportGradientHost

    func makeUIView(context: Context) -> ViewportGradientUIView {
        ViewportGradientUIView()
    }

    func updateUIView(_ uiView: ViewportGradientUIView, context: Context) {
        uiView.configure(colors: colors, angleRadians: angleRadians, host: host)
    }

    static func dismantleUIView(_ uiView: ViewportGradientUIView, coordinator: ()) {
        uiView.detach()
    }
}

// MARK: - BubbleBackground

/// Theme-aware fill and optional outline for `BubbleShape`.
public struct BubbleBackground: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.bubbleCornerRadius) private var cornerRadius
    @Environment(\.bubbleAuxiliaryRadius) private var auxiliaryRadius
    @Environment(\.bubbleTailGutter) private var tailGutter
    @Environment(\.viewportGradientHost) private var viewportGradientHost
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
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
                if !reduceTransparency, let blurStyle = theme.bubbles.incomingBlurStyle {
                    switch blurStyle {
                    case .thin:
                        shape.fill(.thinMaterial)
                    case .ultraThin:
                        shape.fill(.ultraThinMaterial)
                    }
                } else {
                    shape.fill(theme.bubbles.incomingFill)
                }
            case .outgoing:
                let colors = theme.bubbles.outgoingFillColors
                let angle = theme.bubbles.outgoingGradientAngle
                if colors.count > 1 {
                    if let viewportGradientHost {
                        shape.fill(.clear)
                            .overlay {
                                ViewportGradientFill(colors: colors, angleRadians: angle, host: viewportGradientHost)
                            }
                            .clipShape(shape)
                    } else {
                        let points = ColorOrGradientSetting.gradientPoints(angleRadians: angle, isCircle: false)
                        shape.fill(
                            LinearGradient(
                                colors: colors,
                                startPoint: points.start,
                                endPoint: points.end
                            )
                        )
                    }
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
