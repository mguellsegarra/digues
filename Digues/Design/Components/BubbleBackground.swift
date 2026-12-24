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
    private var angleDegrees: Double = 180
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

    func configure(colors: [Color], angleDegrees: Double, host: ViewportGradientHost) {
        if self.host !== host {
            self.host?.unregister(self)
            self.host = host
            host.register(self)
        }
        uiColors = colors.map { UIColor($0) }
        self.angleDegrees = angleDegrees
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

    nonisolated static func gradientPoints(
        referenceRectInLocal rect: CGRect,
        bounds: CGRect,
        angleDegrees: Double = 180
    ) -> (start: CGPoint, end: CGPoint) {
        let unit = DiguesTheme.BubbleColors.gradientUnitPoints(angleDegrees: angleDegrees)
        let r = rect.standardized
        guard bounds.width > 0, bounds.height > 0, r.width >= 1, r.height >= 1 else {
            return unit
        }
        let refMinX = (r.minX - bounds.minX) / bounds.width
        let refMaxX = (r.maxX - bounds.minX) / bounds.width
        let refMinY = (r.minY - bounds.minY) / bounds.height
        let refMaxY = (r.maxY - bounds.minY) / bounds.height
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(
                x: refMinX + p.x * (refMaxX - refMinX),
                y: refMinY + p.y * (refMaxY - refMinY)
            )
        }
        return (map(unit.start), map(unit.end))
    }

    func updateGradient() {
        guard let gradientLayer else { return }
        let points: (start: CGPoint, end: CGPoint)
        if let window, let ref = host?.referenceView, ref.window === window,
            bounds.width > 0, bounds.height > 0, ref.bounds.width > 0, ref.bounds.height > 0
        {
            let referenceRectInLocal = convert(ref.bounds, from: ref)
            points = Self.gradientPoints(
                referenceRectInLocal: referenceRectInLocal,
                bounds: bounds,
                angleDegrees: angleDegrees
            )
        } else {
            points = DiguesTheme.BubbleColors.gradientUnitPoints(angleDegrees: angleDegrees)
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
    let angleDegrees: Double
    let host: ViewportGradientHost

    func makeUIView(context: Context) -> ViewportGradientUIView {
        ViewportGradientUIView()
    }

    func updateUIView(_ uiView: ViewportGradientUIView, context: Context) {
        uiView.configure(colors: colors, angleDegrees: angleDegrees, host: host)
    }

    static func dismantleUIView(_ uiView: ViewportGradientUIView, coordinator: ()) {
        uiView.detach()
    }
}

/// Anchors a `ViewportGradientHost` to its SwiftUI container's bounds (used by chat previews).
struct ViewportGradientReferenceView: UIViewRepresentable {
    let host: ViewportGradientHost

    func makeUIView(context: Context) -> ReferenceUIView {
        let view = ReferenceUIView()
        view.host = host
        return view
    }

    func updateUIView(_ uiView: ReferenceUIView, context: Context) {
        uiView.host = host
        host.referenceView = uiView
        host.updateAll()
    }

    static func dismantleUIView(_ uiView: ReferenceUIView, coordinator: ()) {
        if uiView.host?.referenceView === uiView {
            uiView.host?.referenceView = nil
        }
        uiView.host = nil
    }

    final class ReferenceUIView: UIView {
        weak var host: ViewportGradientHost?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            host?.referenceView = self
            host?.updateAll()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            host?.referenceView = self
            host?.updateAll()
        }
    }
}

// MARK: - BubbleBackground

/// Theme-aware fill and optional Classic outline (`1px + 0.25pt`) for `BubbleShape`.
public struct BubbleBackground: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.bubbleCornerRadius) private var cornerRadius
    @Environment(\.bubbleAuxiliaryRadius) private var auxiliaryRadius
    @Environment(\.bubbleTailGutter) private var tailGutter
    @Environment(\.viewportGradientHost) private var viewportGradientHost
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
                shape.fill(theme.bubbles.incomingFill)
            case .outgoing:
                let colors = theme.bubbles.outgoingFillColors
                if colors.count > 1 {
                    let angleDegrees = theme.bubbles.outgoingGradientAngleDegrees
                    if let viewportGradientHost {
                        shape.fill(.clear)
                            .overlay {
                                ViewportGradientFill(
                                    colors: colors, angleDegrees: angleDegrees, host: viewportGradientHost)
                            }
                            .clipShape(shape)
                    } else {
                        let unit = DiguesTheme.BubbleColors.gradientUnitPoints(angleDegrees: angleDegrees)
                        shape.fill(
                            LinearGradient(
                                colors: colors,
                                startPoint: UnitPoint(x: unit.start.x, y: unit.start.y),
                                endPoint: UnitPoint(x: unit.end.x, y: unit.end.y)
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
