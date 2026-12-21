import UIKit

/// Tracks live interaction state on the root Chats screen without forcing SwiftUI updates,
/// so `SettingsEdgeSwipe` and navigation transitions can query and reset chat rows synchronously.
@MainActor final class ChatListInteractionBridge {
    weak var collection: ChatListCollectionController?
    weak var pager: ChatFolderPagerController?
    var isEditing = false
    var isSearching = false

    var hasSwipedRow: Bool {
        pager?.activeHasSwipedRow ?? collection?.hasSwipedRow ?? false
    }

    var hasActivePeekMenu: Bool {
        pager?.activeHasPeekMenu ?? collection?.hasActivePeekMenu ?? false
    }

    var isPulledDown: Bool {
        pager?.activeIsPulledDown ?? collection?.isPulledDown ?? false
    }

    var isBlockedForSettingsSwipe: Bool {
        isEditing || isSearching || hasSwipedRow || hasActivePeekMenu || isPulledDown
    }

    func resetSwipeActions() {
        pager?.resetSwipeActions()
        collection?.resetSwipeActions()
    }
}

/// Interactive horizontal push transition used when opening Settings from the trailing edge of Chats.
@MainActor final class SettingsEdgePushAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    func transitionDuration(using context: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.35 }

    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        guard let fromView = context.view(forKey: .from),
            let toView = context.view(forKey: .to),
            let toController = context.viewController(forKey: .to)
        else {
            context.completeTransition(false)
            return
        }
        let container = context.containerView
        let isRTL = container.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let finalFrame = context.finalFrame(for: toController)
        let width = finalFrame.width
        let offsetSign: CGFloat = isRTL ? -1 : 1

        let dimming = UIView(frame: fromView.bounds)
        dimming.backgroundColor = .black
        dimming.alpha = 0
        dimming.isUserInteractionEnabled = false
        container.addSubview(dimming)

        toView.frame = finalFrame.offsetBy(dx: offsetSign * width, dy: 0)
        toView.layer.shadowColor = UIColor.black.cgColor
        toView.layer.shadowOpacity = 0.14
        toView.layer.shadowRadius = 16
        toView.layer.shadowOffset = CGSize(width: -offsetSign * 4, height: 0)
        toView.layer.shadowPath = UIBezierPath(rect: CGRect(origin: .zero, size: finalFrame.size)).cgPath
        container.addSubview(toView)

        let fromTarget = fromView.frame.offsetBy(dx: -offsetSign * width * 0.3, dy: 0)
        let fromOriginal = fromView.frame
        let options: UIView.AnimationOptions = context.isInteractive ? .curveLinear : .curveEaseOut

        UIView.animate(withDuration: transitionDuration(using: context), delay: 0, options: options) {
            toView.frame = finalFrame
            fromView.frame = fromTarget
            dimming.alpha = 0.12
        } completion: { _ in
            let cancelled = context.transitionWasCancelled
            dimming.removeFromSuperview()
            toView.layer.shadowOpacity = 0
            toView.layer.shadowPath = nil
            fromView.frame = fromOriginal
            if cancelled {
                toView.removeFromSuperview()
            }
            context.completeTransition(!cancelled)
        }
    }
}

/// Trailing-edge pan recognizer that pushes Settings from Chats without competing with
/// interior chat row swipe actions or folder paging.
@MainActor final class SettingsEdgeSwipe: NSObject, UIGestureRecognizerDelegate {
    nonisolated static let edgeWidth: CGFloat = 24

    private weak var navigation: TabNavigationController?
    private let edgePan = TrailingEdgePanGestureRecognizer()
    private var interactiveTransition: UIPercentDrivenInteractiveTransition?
    private var crossedThreshold = false
    private let makeSettings: () -> UIViewController
    private let canBegin: () -> Bool
    private let chatsContainer: () -> UIView?
    private let tabBar: () -> UITabBar?
    private let onWillStart: () -> Void
    private let onTransitionEnded: () -> Void

    nonisolated static func isInTrailingEdge(startX: CGFloat, width: CGFloat, isRTL: Bool) -> Bool {
        guard width > 0 else { return false }
        return isRTL ? startX <= edgeWidth : startX >= width - edgeWidth
    }

    init(
        navigation: TabNavigationController,
        makeSettings: @escaping () -> UIViewController,
        canBegin: @escaping () -> Bool,
        chatsContainer: @escaping () -> UIView?,
        tabBar: @escaping () -> UITabBar? = { nil },
        onWillStart: @escaping () -> Void,
        onTransitionEnded: @escaping () -> Void
    ) {
        self.navigation = navigation
        self.makeSettings = makeSettings
        self.canBegin = canBegin
        self.chatsContainer = chatsContainer
        self.tabBar = tabBar
        self.onWillStart = onWillStart
        self.onTransitionEnded = onTransitionEnded
        super.init()
        edgePan.delegate = self
        edgePan.isEnabled = false
        edgePan.delaysTouchesBegan = false
        edgePan.cancelsTouchesInView = true
        edgePan.isAllowedToBegin = { [weak self] in
            self?.canBegin() == true
        }
        edgePan.addTarget(self, action: #selector(handlePan(_:)))
        navigation.view.addGestureRecognizer(edgePan)
    }

    func update(enabled: Bool) {
        edgePan.isEnabled = enabled
    }

    func interactionController() -> UIPercentDrivenInteractiveTransition? {
        interactiveTransition
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === edgePan else { return true }
        if let bar = tabBar(), !bar.isHidden, bar.bounds.contains(touch.location(in: bar)) {
            return false
        }
        var current = touch.view
        while let view = current, view !== navigation?.view {
            if view is UIControl {
                return false
            }
            current = view.superview
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === edgePan,
            otherGestureRecognizer is UIPanGestureRecognizer,
            let container = chatsContainer(),
            let otherView = otherGestureRecognizer.view
        else { return false }
        return otherView.isDescendant(of: container)
    }

    // MARK: Pan Handling

    @objc private func handlePan(_ gesture: TrailingEdgePanGestureRecognizer) {
        guard let navigation else { return }
        let width = max(1, navigation.view.bounds.width)
        let isRTL = navigation.view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let inwardSign: CGFloat = isRTL ? 1 : -1
        let translation = inwardSign * gesture.translation(in: navigation.view).x
        let velocity = inwardSign * gesture.velocity(in: navigation.view).x
        let progress = min(max(translation / width, 0), 1)

        switch gesture.state {
        case .began:
            crossedThreshold = false
            if UIAccessibility.isReduceMotionEnabled {
                return
            }
            onWillStart()
            let interaction = UIPercentDrivenInteractiveTransition()
            interaction.completionCurve = .easeOut
            interactiveTransition = interaction
            navigation.setSettingsSwipeTransitionActive(true)
            navigation.pushViewController(makeSettings(), animated: true)
            if let coordinator = navigation.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak navigation, weak self] _ in
                    navigation?.setSettingsSwipeTransitionActive(false)
                    self?.onTransitionEnded()
                }
            } else {
                navigation.setSettingsSwipeTransitionActive(false)
                onTransitionEnded()
            }
        case .changed:
            guard let interaction = interactiveTransition else { return }
            if !crossedThreshold, progress > 0.28 {
                crossedThreshold = true
                DiguesHaptics.tap()
            } else if crossedThreshold, progress < 0.24 {
                crossedThreshold = false
            }
            interaction.update(progress)
        case .ended:
            let shouldFinish = progress > 0.30 || (velocity > 350 && progress > 0.08)
            if UIAccessibility.isReduceMotionEnabled {
                if shouldFinish {
                    onWillStart()
                    navigation.pushViewController(makeSettings(), animated: true)
                }
                return
            }
            guard let interaction = interactiveTransition else { return }
            interactiveTransition = nil
            if shouldFinish {
                interaction.finish()
            } else {
                interaction.cancel()
            }
        case .cancelled, .failed:
            guard let interaction = interactiveTransition else { return }
            interactiveTransition = nil
            interaction.cancel()
        default:
            break
        }
    }
}

/// Custom pan recognizer matching `FolderPagerPanGestureRecognizer`: fails immediately at `touchesBegan`
/// outside the trailing edge zone so interior row swipe actions open with zero lag, and validates inward
/// drags at 2pt so trailing-edge Settings swipes preempt row Archive swipes cleanly.
private final class TrailingEdgePanGestureRecognizer: UIPanGestureRecognizer {
    var isAllowedToBegin: (() -> Bool)?
    private var firstLocation: CGPoint = .zero
    private var isRTL = false
    private var validated = false

    override func reset() {
        super.reset()
        validated = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let view, let touch = touches.first, isAllowedToBegin?() == true else {
            state = .failed
            return
        }
        firstLocation = touch.location(in: view)
        isRTL = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        guard SettingsEdgeSwipe.isInTrailingEdge(startX: firstLocation.x, width: view.bounds.width, isRTL: isRTL) else {
            state = .failed
            return
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view, let touch = touches.first else { return }
        let location = touch.location(in: view)
        let dx = location.x - firstLocation.x
        let dy = location.y - firstLocation.y
        let absX = abs(dx)
        let absY = abs(dy)
        let inward = (isRTL ? 1 : -1) * dx

        var fireBegan = false
        if !validated {
            if absX > 4, inward < 0 {
                state = .failed
                return
            }
            let total = hypot(absX, absY)
            if total > 10 {
                if inward > 0, absX >= absY {
                    validated = true
                    fireBegan = true
                } else {
                    state = .failed
                    return
                }
            } else if absY > 4, absY > absX * 2 {
                state = .failed
                return
            } else if inward >= 7, absX > absY * 2 {
                validated = true
                fireBegan = true
            }
        }

        if validated {
            super.touchesMoved(touches, with: event)
            if fireBegan, state == .possible {
                state = .began
            }
        }
    }
}
