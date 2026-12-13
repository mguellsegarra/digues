import SwiftUI

extension Transaction {
    /// The sticker panel grows or shrinks on Core Animation in this update; the composer slides with it.
    @Entry var panelSlide = false
}

/// Hosts the composer in its own layer, so its lift can slide on the render server in the same transaction as the
/// sticker panel: a SwiftUI animation runs on the main thread and falls behind the panel while that one lays out.
/// The caller moves the composer to its final place with `.offset`, without animation; the slide starts from where
/// it was, so hit-testing is right at rest.
struct ComposerLift<Content: View>: View {
    let lift: CGFloat
    @ViewBuilder let content: Content

    /// Room above the composer for what it draws over the history: suggestions, inline results, the voice lock.
    /// A hosting view only takes touches inside its bounds, so it reaches this far up and gives it back to the layout.
    private static var overflow: CGFloat { 200 }

    /// The composer's height with the room above, as the hosted layout measured it.
    @State private var height: CGFloat?

    var body: some View {
        LiftHost(
            lift: lift, overflow: Self.overflow, height: height,
            onHeight: { if $0 != height { height = $0 } },
            content: content.padding(.top, Self.overflow)
        )
        .padding(.top, -Self.overflow)
    }
}

extension View {
    /// Marks a control the composer draws above itself, so the room above the composer takes touches there.
    func composerTouchArea() -> some View {
        anchorPreference(key: ComposerTouchAreas.self, value: .bounds) { [$0] }
    }
}

private struct ComposerTouchAreas: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] { [] }
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}

private struct LiftHost<Content: View>: UIViewControllerRepresentable {
    let lift: CGFloat
    let overflow: CGFloat
    let height: CGFloat?
    let onHeight: (CGFloat) -> Void
    let content: Content

    final class Coordinator {
        var lift: CGFloat = 0
    }

    /// Lets touches on the room above the composer through to the history, except on the controls marked in it.
    final class PassThroughView: UIView {
        var overflow: CGFloat = 0
        var touchAreas: [CGRect] = []

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard point.y >= overflow || touchAreas.contains(where: { $0.contains(point) }) else { return nil }
            return super.hitTest(point, with: event)
        }
    }

    final class Controller: UIViewController {
        let host: UIHostingController<AnyView>
        var onHeight: (CGFloat) -> Void = { _ in }

        init(rootView: AnyView) {
            host = UIHostingController(rootView: rootView)
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func loadView() { view = PassThroughView() }

        var passThrough: PassThroughView? { view as? PassThroughView }

        override func viewDidLoad() {
            super.viewDidLoad()
            host.view.backgroundColor = .clear
            // The chat already places the composer above the keyboard and the home indicator.
            host.safeAreaRegions = []
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addChild(host)
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller(rootView: AnyView(EmptyView()))
        controller.host.rootView = hosted(context, controller: controller)
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onHeight = onHeight
        controller.host.rootView = hosted(context, controller: controller)
        controller.passThrough?.overflow = overflow
        let from = context.coordinator.lift
        context.coordinator.lift = lift
        guard from != lift, context.transaction.panelSlide else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = lift - from
        slide.toValue = 0
        slide.isAdditive = true
        DiguesMotion.panelExpansionTiming(slide)
        // Additive and keyed per slide, so a reversal mid-flight starts from where the composer is.
        controller.view.layer.add(slide, forKey: "panelExpansion-\(UUID())")
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Controller, context: Context) -> CGSize? {
        if let height, let width = proposal.width { return CGSize(width: width, height: height) }
        return uiViewController.host.sizeThatFits(in: CGSize(width: proposal.width ?? .infinity, height: .infinity))
    }

    private func hosted(_ context: Context, controller: Controller) -> AnyView {
        AnyView(
            content
                // Its own height at once, from the bottom: the chat's layout learns a new height a pass later.
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { [weak controller] in
                    controller?.onHeight($0)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .overlayPreferenceValue(ComposerTouchAreas.self) { [weak controller] anchors in
                    GeometryReader { proxy in
                        let rects = anchors.map { proxy[$0] }
                        Color.clear.onChange(of: rects, initial: true) {
                            controller?.passThrough?.touchAreas = rects
                        }
                    }
                    .allowsHitTesting(false)
                }
                .environment(\.diguesTheme, context.environment.diguesTheme))
    }
}

extension DiguesMotion {
    /// `panelExpansion`'s duration and curve on a Core Animation slide.
    static func panelExpansionTiming(_ animation: CABasicAnimation) {
        let (c1, c2) = panelExpansionCurve
        animation.duration = panelExpansionDuration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: Float(c1.x), Float(c1.y), Float(c2.x), Float(c2.y))
    }
}
