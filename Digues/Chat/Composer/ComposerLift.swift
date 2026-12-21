import SwiftUI

extension Transaction {
    /// The sticker panel grows or shrinks on Core Animation in this update; the composer slides with it.
    @Entry var panelSlide = false
}

extension EnvironmentValues {
    /// Where the composer's text view hands its sticker panel, to be drawn under the composer.
    @Entry var composerPanelDock: ComposerPanelDock?
}

/// The sticker panel the composer's text view built, for `ComposerLift` to draw under the composer.
@MainActor final class ComposerPanelDock {
    /// What the dock draws under the composer: the sticker panel or the attachment keyboard.
    enum DockContent {
        case stickers(StickerPanel)
        case attachments(AttachmentKeyboardConfig)
    }

    fileprivate var onPanel: (DockContent, Bool) -> Void = { _, _ in }
    private var pendingHeightCurve: (curve: HistoryInsetCurve, expiresAt: CFTimeInterval)?

    /// `paused` while a recording or dictation holds the field.
    func update(_ content: DockContent, paused: Bool) { onPanel(content, paused) }

    /// Tags the next composer height report so `ComposerLift` and `ChatHistoryView` animate on the same curve.
    /// `window` drops the tag if the triggering change ends up not altering the bar's height.
    func animateNextHeight(_ curve: HistoryInsetCurve, window: CFTimeInterval = 0.15) {
        pendingHeightCurve = (curve, CACurrentMediaTime() + window)
    }

    /// Drops any pending height animation before an unanimated reset (such as clearing text on send).
    func clearNextHeightAnimation() {
        pendingHeightCurve = nil
    }

    /// Returns and clears the pending height animation if it hasn't expired.
    func consumeNextHeightAnimation() -> HistoryInsetCurve? {
        guard let pending = pendingHeightCurve else { return nil }
        pendingHeightCurve = nil
        return CACurrentMediaTime() <= pending.expiresAt ? pending.curve : nil
    }
}

/// Hosts the composer and the sticker panel under it in one layer, so they are glued by construction and the expanded
/// panel slides on the render server: a SwiftUI animation runs on the main thread and falls behind while the panel
/// lays out. The caller moves the composer to its final place with `.offset`, without animation; the slide starts
/// from where it was, so hit-testing is right at rest.
struct ComposerLift<Content: View>: View {
    let lift: CGFloat
    /// The chat's keyboard room, which the panel takes while it shows.
    let hold: KeyboardHold
    /// Sets the panel's lift when a drag expands or collapses it.
    let setLift: (CGFloat) -> Void
    /// How far a drag has expanded the panel, from 0 to 1, or nil once the finger is up.
    let pulled: (CGFloat?) -> Void
    @ViewBuilder let content: Content

    /// Room above the composer for what it draws over the history: suggestions, inline results, the voice lock.
    /// A hosting view only takes touches inside its bounds, so it reaches this far up and gives it back to the layout.
    private static var overflow: CGFloat { 200 }

    /// The composer's height with the room above, as the hosted layout measured it.
    @State private var height: CGFloat?

    var body: some View {
        // The panel reaches from the composer to the screen's bottom edge; like the room above, it is given back.
        let below = hold.panelShown ? hold.panelHeight + lift : 0
        LiftHost(
            lift: lift, overflow: Self.overflow, below: below, sink: hold.panelSink, keyboard: hold.panelHeight, hold: hold,
            setLift: setLift, onPull: pulled, height: height,
            onHeight: { newHeight, curve in
                guard newHeight != height else { return }
                if let curve, height != nil {
                    var transaction = Transaction(animation: curve.animation)
                    transaction.historyInsetCurve = curve
                    withTransaction(transaction) { height = newHeight }
                } else {
                    height = newHeight
                }
            },
            content: content.padding(.top, Self.overflow)
        )
        .padding(.top, -Self.overflow)
        .padding(.bottom, -below)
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
    let below: CGFloat
    let sink: CGFloat
    let keyboard: CGFloat
    let hold: KeyboardHold
    let setLift: (CGFloat) -> Void
    let onPull: (CGFloat?) -> Void
    let height: CGFloat?
    let onHeight: (CGFloat, HistoryInsetCurve?) -> Void
    let content: Content

    final class Coordinator {
        var lift: CGFloat = 0
    }

    /// Lets touches on the room above the composer through to the history, except on the controls marked in it.
    final class PassThroughView: UIView {
        var overflow: CGFloat = 0
        var touchAreas: [CGRect] = []
        weak var hostView: UIView?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let local = hostView.map { convert(point, to: $0) } ?? point
            guard point.y >= overflow || touchAreas.contains(where: { $0.contains(local) }) else { return nil }
            return super.hitTest(point, with: event)
        }
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        /// Fixed minimum height for `host.view`, anchored at the bottom so growing the composer never shifts `host.view`
        /// in screen coordinates and bottom-aligned buttons never jump.
        private static var minimumHostHeight: CGFloat { 1000 }
        let host: UIHostingController<AnyView>
        let dock = ComposerPanelDock()
        var onHeight: (CGFloat, HistoryInsetCurve?) -> Void = { _, _ in }
        var below: CGFloat = 0
        /// The panel's drop below the composer while the room closes; a transform, so the room's curve can carry it.
        var sink: CGFloat = 0 {
            didSet { applySink() }
        }
        var keyboard: CGFloat = 0
        var lift: CGFloat = 0
        var setLift: (CGFloat) -> Void = { _ in }
        var onPull: (CGFloat?) -> Void = { _ in }
        weak var hold: KeyboardHold?
        /// The composer's height with the room above.
        var contentHeight: CGFloat = 0
        var overflow: CGFloat = 0
        /// The panel's extra height: a collapse keeps it until the composer has slid down.
        private var tallLift: CGFloat = 0
        /// Tells a finished collapse from one a later slide replaced.
        private var generation = 0
        /// The slides in flight, which a snap to a new lift removes.
        private var slideKeys: [String] = []
        private enum Mode { case stickers, attachments }
        private var activeMode: Mode?
        private var pages: StickerPages?
        private var bar: UIHostingController<StickerPanel>?
        private var attachmentView: AttachmentKeyboardView?
        /// Whether `attachmentView` has had its `willPresent` since it last left the screen.
        private var wasAttachmentShown = false
        private let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        private let topRim = CALayer()
        private let topRimMask = CALayer()
        /// A drag on the history pulls the open panel down, like the keyboard it stands in for.
        private lazy var drag: UIPanGestureRecognizer = {
            let drag = UIPanGestureRecognizer(target: self, action: #selector(follow))
            drag.cancelsTouchesInView = false
            drag.delegate = self
            return drag
        }()
        /// Where the composer's top was when the drag began; the panel follows the finger below it.
        private var dragTop: CGFloat?
        /// A vertical drag on the composer or the open panel expands or collapses it, following the finger.
        private lazy var pull: UIPanGestureRecognizer = {
            let pull = UIPanGestureRecognizer(target: self, action: #selector(pullPanel))
            pull.delegate = self
            return pull
        }()
        /// How far the pull has moved the composer and the panel: down from expanded, up (negative) from collapsed.
        private var pulled: CGFloat = 0 {
            didSet {
                applySink()
                // Pulled up, the panel grows so it still reaches the bottom edge.
                if min(pulled, oldValue) < 0 {
                    view.setNeedsLayout()
                    view.layoutIfNeeded()
                }
            }
        }
        /// The distance between the collapsed and the expanded composer, fixed when the pull begins.
        private var pullRange: CGFloat = 0
        /// A recording or dictation holds the field.
        private var paused = false
        /// The view the pull began on, whose scroll views give way to it.
        private weak var pullTouch: UIView?

        init(rootView: AnyView) {
            host = UIHostingController(rootView: rootView)
            super.init(nibName: nil, bundle: nil)
            dock.onPanel = { [weak self] in self?.show($0, paused: $1) }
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
            addChild(host)
            view.addSubview(host.view)
            passThrough?.hostView = host.view
            host.didMove(toParent: self)
            view.addGestureRecognizer(pull)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.updateTopRimColor()
            }
        }

        override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate { [weak self] _ in
                guard let self, let window = view.window else { return }
                hold?.resize(to: window.bounds.size)
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let width = view.bounds.width, top = view.bounds.height - below
            let hostHeight = max(top, view.window?.bounds.height ?? Self.minimumHostHeight)
            // Bounds and centre, not the frame: a pull moves it with a transform, and anchoring a fixed height at `top`
            // keeps `host.view` stationary in screen coordinates while the composer grows upward.
            host.view.bounds = CGRect(x: 0, y: 0, width: width, height: hostHeight)
            host.view.center = CGPoint(x: width / 2, y: top - hostHeight / 2)
            guard backdrop.superview != nil else { return }
            let shown = below > 0
            let stickers = shown && activeMode == .stickers
            let attachments = shown && activeMode == .attachments
            pages?.shown = stickers
            backdrop.isHidden = !shown
            pages?.view.isHidden = !stickers
            bar?.view.isHidden = !stickers
            attachmentView?.isHidden = !attachments
            guard shown else {
                if wasAttachmentShown {
                    wasAttachmentShown = false
                    attachmentView?.willDismiss()
                }
                return
            }
            // Edge to edge like the keyboard, also past a landscape safe area.
            let edge = view.window.map { view.convert(CGRect.zero, from: $0).minX } ?? 0
            let full = view.window?.bounds.width ?? width
            let panel = CGRect(x: edge, y: top, width: full, height: keyboard + max(tallLift, lift, -pulled))
            // Bounds and centre, not the frame: the sink's transform moves them.
            for part in [backdrop, pages?.view, attachmentView] as [UIView?] { Self.place(part, panel) }
            updateTopRim(width: full)
            if stickers, let bar {
                let barHeight = bar.sizeThatFits(in: CGSize(width: width, height: .infinity)).height
                Self.place(bar.view, CGRect(x: edge, y: view.bounds.height - barHeight, width: full, height: barHeight))
            }
            if attachments, let attachmentView, !wasAttachmentShown {
                wasAttachmentShown = true
                attachmentView.willPresent()
                attachmentView.layoutIfNeeded()
                // Next turn, once the frames have settled, so the staggered entrance starts from the final layout.
                DispatchQueue.main.async { [weak attachmentView] in attachmentView?.didPresent() }
            } else if !attachments, wasAttachmentShown {
                wasAttachmentShown = false
                attachmentView?.willDismiss()
            }
        }

        private static func place(_ part: UIView?, _ frame: CGRect) {
            part?.bounds.size = frame.size
            part?.center = CGPoint(x: frame.midX, y: frame.midY)
        }

        /// Puts the sticker panel's pages and tab bar, or the attachment keyboard, under the composer.
        private func show(_ content: ComposerPanelDock.DockContent, paused: Bool) {
            prepareBackdrop()
            self.paused = paused
            let mode: Mode
            switch content {
            case .stickers(let panel):
                mode = .stickers
                showStickers(panel, paused: paused)
            case .attachments(let config):
                mode = .attachments
                showAttachments(config, paused: paused)
            }
            if activeMode != mode {
                activeMode = mode
                view.setNeedsLayout()
            }
            updateDrag()
        }

        /// The glass the panels share, built when the first one opens.
        private func prepareBackdrop() {
            guard backdrop.superview == nil else { return }
            backdrop.contentView.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(white: 0.135, alpha: 0.256) : UIColor(white: 1, alpha: 0.7)
            }
            topRim.borderWidth = 0.66
            topRim.cornerCurve = .continuous
            topRim.cornerRadius = 30
            topRim.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            topRimMask.backgroundColor = UIColor.black.cgColor
            topRim.mask = topRimMask
            updateTopRimColor()
            backdrop.contentView.layer.addSublayer(topRim)
            Self.roundTop(backdrop)
            view.addSubview(backdrop)
            applySink()
        }

        private static func roundTop(_ surface: UIView) {
            surface.clipsToBounds = true
            surface.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            surface.layer.cornerCurve = .continuous
            surface.layer.cornerRadius = 30
        }

        private func showStickers(_ panel: StickerPanel, paused: Bool) {
            let pages = pages ?? StickerPages()
            var barPart = panel
            barPart.part = .bar
            barPart.onTab = { [weak pages] in pages?.select($0) }
            pages.update(panel)
            pages.view.isUserInteractionEnabled = !paused
            if let bar {
                bar.rootView = barPart
                bar.view.isUserInteractionEnabled = !paused
                return
            }
            let bar = UIHostingController(rootView: barPart)
            bar.view.isUserInteractionEnabled = !paused
            bar.view.frame = CGRect(x: 0, y: view.bounds.height, width: view.bounds.width, height: keyboard)
            bar.view.backgroundColor = .clear
            // The bar keeps the home indicator's room itself.
            bar.safeAreaRegions = []
            for part in [pages, bar] { addChild(part) }
            Self.roundTop(pages.view)
            view.addSubview(pages.view)
            view.addSubview(bar.view)
            pages.didMove(toParent: self)
            bar.didMove(toParent: self)
            self.pages = pages
            self.bar = bar
            applySink()
        }

        private func showAttachments(_ config: AttachmentKeyboardConfig, paused: Bool) {
            let attachmentView = attachmentView ?? AttachmentKeyboardView()
            if self.attachmentView == nil {
                Self.roundTop(attachmentView)
                view.addSubview(attachmentView)
                self.attachmentView = attachmentView
                applySink()
            }
            attachmentView.isUserInteractionEnabled = !paused
            attachmentView.configure(config)
        }

        private func updateTopRimColor() {
            let isDark = traitCollection.userInterfaceStyle == .dark
            topRim.borderColor = isDark ? UIColor(white: 1, alpha: 0.09).cgColor : UIColor(white: 0, alpha: 0.06).cgColor
        }

        private func updateTopRim(width: CGFloat) {
            guard width >= 60 else {
                topRim.isHidden = true
                return
            }
            topRim.isHidden = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            topRim.frame = CGRect(x: 0, y: 0, width: width, height: 60)
            topRimMask.frame = CGRect(x: 0, y: 0, width: width, height: 30)
            CATransaction.commit()
        }

        private func applySink() {
            for part in [backdrop, pages?.view, attachmentView] as [UIView?] {
                part?.transform = CGAffineTransform(translationX: 0, y: sink + pulled)
            }
            bar?.view.transform = CGAffineTransform(translationX: 0, y: sink)
            host.view.transform = CGAffineTransform(translationX: 0, y: pulled)
        }

        /// Slides the composer and the panel to a new lift on `DiguesMotion.panelExpansion`; the tab bar stays on the
        /// bottom edge. The panel grows first, and shrinks once a collapse has slid down.
        func slide(from: CGFloat, to lift: CGFloat, animated: Bool) {
            // A pull already moved the composer part of the way: the slide starts where it is.
            let from = from - pulled
            pulled = 0
            generation += 1
            tallLift = animated ? max(tallLift, lift) : lift
            view.setNeedsLayout()
            guard animated else {
                for key in slideKeys {
                    view.layer.removeAnimation(forKey: key)
                    bar?.view.layer.removeAnimation(forKey: key)
                }
                slideKeys = []
                return
            }
            let generation = generation
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                guard let self, generation == self.generation else { return }
                slideKeys = []
                tallLift = self.lift
                view.setNeedsLayout()
            }
            // Additive and keyed per slide, so a reversal mid-flight starts from where the composer is.
            let key = "panelExpansion-\(UUID())"
            slideKeys.append(key)
            view.layer.add(Self.slide(lift - from), forKey: key)
            bar?.view.layer.add(Self.slide(from - lift), forKey: key)
            CATransaction.commit()
        }

        private static func slide(_ from: CGFloat) -> CABasicAnimation {
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = from
            slide.toValue = 0
            slide.isAdditive = true
            DiguesMotion.panelExpansionTiming(slide)
            return slide
        }

        /// The drag on the history is watched only while the panel shows at the keyboard's height.
        func updateDrag() {
            let watching = below > 0 && lift == 0
            if watching, drag.view !== view.window { view.window?.addGestureRecognizer(drag) }
            if !watching, let window = drag.view {
                window.removeGestureRecognizer(drag)
                dragTop = nil
            }
            // Only the sticker panel expands; the attachment keyboard keeps its height.
            pull.isEnabled = below > 0 && !paused && activeMode == .stickers
        }

        /// The composer's top in the window.
        private func composerTop(in window: UIWindow) -> CGFloat {
            view.convert(CGPoint(x: 0, y: host.view.frame.maxY - (contentHeight - overflow)), to: window).y
        }

        @objc private func pullPanel(_ pull: UIPanGestureRecognizer) {
            switch pull.state {
            case .began:
                guard let window = view.window else { return }
                pullRange = lift > 0 ? lift : max(0, composerTop(in: window) - window.safeAreaInsets.top)
                // What scrolls under the finger stops: the drag is the panel's now.
                var next = pullTouch
                while let view = next, view !== self.view {
                    if let scroll = view as? UIScrollView {
                        scroll.panGestureRecognizer.isEnabled = false
                        scroll.panGestureRecognizer.isEnabled = true
                    }
                    next = view.superview
                }
            case .changed:
                let moved = pull.translation(in: view).y
                pulled = lift > 0 ? min(pullRange, max(0, moved)) : max(-pullRange, min(0, moved))
                if pullRange > 0 { onPull(lift > 0 ? 1 - pulled / pullRange : -pulled / pullRange) }
            case .ended, .cancelled:
                // Past a quarter of the way it goes on to the other state; otherwise it goes back. No flick.
                if below > 0, pullRange > 0, abs(pulled) > pullRange / 4 {
                    let target = lift > 0 ? 0 : pullRange
                    // After this touch's end has reached the composer, whose flick down closes the keyboard only while
                    // the panel is collapsed.
                    DispatchQueue.main.async { [self] in
                        var transaction = Transaction(animation: nil)
                        transaction.panelSlide = !UIAccessibility.isReduceMotionEnabled
                        withTransaction(transaction) { setLift(target) }
                        onPull(nil)
                    }
                } else if pulled != 0, !UIAccessibility.isReduceMotionEnabled {
                    onPull(nil)
                    let (c1, c2) = DiguesMotion.panelExpansionCurve
                    UIViewPropertyAnimator(duration: DiguesMotion.panelExpansionDuration, controlPoint1: c1, controlPoint2: c2) {
                        self.pulled = 0
                    }
                    .startAnimation()
                } else {
                    onPull(nil)
                    pulled = 0
                }
            default:
                break
            }
        }

        private func isInsideHorizontalStrip(_ touched: UIView?) -> Bool {
            var next = touched
            while let view = next, view !== self.view {
                if view is PanelStripScrollView || view is PanelSearchHostView { return true }
                next = view.superview
            }
            return false
        }

        /// Whether a drag in this direction may move the panel: on a scroll view only down from its top, as dragging
        /// otherwise scrolls it; on a text view that scrolls, never.
        private func pullAllowed(on touched: UIView?, down: Bool) -> Bool {
            var next = touched
            while let view = next, view !== self.view {
                if let scroll = view as? UIScrollView,
                    scroll.contentSize.height > scroll.bounds.height - scroll.adjustedContentInset.top
                        - scroll.adjustedContentInset.bottom
                {
                    return !(scroll is UITextView) && down && scroll.contentOffset.y <= -scroll.adjustedContentInset.top
                }
                next = view.superview
            }
            return true
        }

        @objc private func follow(_ drag: UIPanGestureRecognizer) {
            guard let window = view.window, let hold else { return }
            switch drag.state {
            case .began:
                dragTop = view.convert(CGPoint(x: 0, y: host.view.frame.maxY - (contentHeight - overflow)), to: window).y
            case .changed:
                guard let dragTop else { return }
                hold.dragPanel(max(0, drag.location(in: window).y - dragTop))
            case .ended:
                guard let dragTop else { return }
                self.dragTop = nil
                let distance = drag.location(in: window).y - dragTop
                let velocity = drag.velocity(in: window).y
                if velocity > 500 || (velocity > -100 && distance > keyboard / 2) {
                    UIApplication.shared.dismissKeyboard()
                } else {
                    hold.restorePanel()
                }
            default:
                guard dragTop != nil else { return }
                dragTop = nil
                hold.restorePanel()
            }
        }

        // Only touches on the history itself: not a sheet, the message menu or anything else over it.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gesture === pull {
                // On the composer and the panel, not the room above the composer.
                guard touch.location(in: view).y >= host.view.frame.maxY - (contentHeight - overflow) else { return false }
                pullTouch = touch.view
                return true
            }
            var responder: UIResponder? = touch.view
            while let next = responder, !(next is UIViewController) { responder = next.next }
            return responder is ChatHistoryViewController
        }

        // Only vertical drags that start above the composer.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let window = view.window, let drag = gesture as? UIPanGestureRecognizer else { return false }
            if drag === pull {
                let velocity = drag.velocity(in: view)
                // Expanded it only goes down, collapsed only up.
                let down = velocity.y > 0
                let onHorizontalStrip = isInsideHorizontalStrip(pullTouch)
                let verticalEnough =
                    onHorizontalStrip ? abs(velocity.y) > abs(velocity.x) * 1.6 : abs(velocity.y) > abs(velocity.x)
                return verticalEnough && down == (lift > 0) && pullAllowed(on: pullTouch, down: down)
            }
            let velocity = drag.velocity(in: window)
            guard abs(velocity.y) > abs(velocity.x) else { return false }
            let top = view.convert(CGPoint(x: 0, y: host.view.frame.maxY - (contentHeight - overflow)), to: window).y
            return gesture.location(in: window).y < top
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer)
            -> Bool
        { true }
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
        controller.overflow = overflow
        controller.hold = hold
        controller.setLift = setLift
        controller.onPull = onPull
        controller.keyboard = keyboard
        if controller.below != below {
            controller.below = below
            controller.view.setNeedsLayout()
        }
        if controller.sink != sink {
            if context.transaction.keyboardRoom { context.animate { controller.sink = sink } } else { controller.sink = sink }
        }
        let from = context.coordinator.lift
        context.coordinator.lift = lift
        controller.lift = lift
        if from != lift { controller.slide(from: from, to: lift, animated: context.transaction.panelSlide) }
        controller.updateDrag()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: Coordinator) {
        controller.below = 0
        controller.updateDrag()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: Controller, context: Context) -> CGSize? {
        let width = proposal.width ?? .infinity
        let fitting = uiViewController.host.sizeThatFits(in: CGSize(width: width, height: .infinity))
        if let proposedWidth = proposal.width, fitting.height > 0 {
            return CGSize(width: proposedWidth, height: fitting.height + below)
        }
        if let height, let proposedWidth = proposal.width { return CGSize(width: proposedWidth, height: height + below) }
        return CGSize(width: fitting.width, height: fitting.height + below)
    }

    private func hosted(_ context: Context, controller: Controller) -> AnyView {
        AnyView(
            content
                // Its own height at once, from the bottom: the chat's layout learns a new height a pass later.
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { [weak controller] in
                    controller?.contentHeight = $0
                    let animation = controller?.dock.consumeNextHeightAnimation()
                    controller?.onHeight($0, animation)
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
                .environment(\.composerPanelDock, controller.dock)
                .environment(\.diguesTheme, context.environment.diguesTheme)
                .environment(\.modernFontFamily, context.environment.modernFontFamily))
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
