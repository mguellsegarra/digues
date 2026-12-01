import Testing
import UIKit

@testable import Digues

@MainActor struct PeerInfoTransitionTests {
    @Test(arguments: [true, false])
    func interactiveReturnReleasesThePortraitAndRestoresTheProfileMask(cancelled: Bool) throws {
        let context = ProfilePopContext(cancelled: cancelled)
        let sources = ProfileSources()
        let arrival = ProfileArrival(source: context.chat, sources: sources, kind: .title)
        let originalMask = UIView()
        context.profile.view.mask = originalMask
        let label = ProfileMarker(frame: CGRect(x: 125, y: 200, width: 140, height: 34))
        label.text = "Alex"
        context.profile.view.addSubview(label)
        arrival.register(label, for: .name)

        let transition = ProfileArrivalAnimator(arrival: arrival, opening: false)
        let animation = try #require(transition.interruptibleAnimator(using: context) as? UIViewPropertyAnimator)
        #expect(sources.inFlight)
        #expect(arrival.borrowed.contains(.name))
        animation.startAnimation()
        animation.pauseAnimation()
        animation.fractionComplete = 0.3
        animation.stopAnimation(false)
        animation.finishAnimation(at: cancelled ? .start : .end)

        #expect(context.completed == !cancelled)
        #expect(!sources.inFlight)
        #expect(arrival.borrowed.isEmpty)
        #expect(context.profile.view.mask === originalMask)
        #expect(context.profile.view.alpha == 1)
        #expect(context.containerView.subviews.count == 2)
    }
}

@MainActor private final class ProfilePopContext: NSObject, UIViewControllerContextTransitioning {
    let chat = UIViewController()
    let profile = UIViewController()
    let containerView = UIView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
    let isAnimated = true
    let isInteractive = true
    let transitionWasCancelled: Bool
    let presentationStyle = UIModalPresentationStyle.none
    let targetTransform = CGAffineTransform.identity
    var completed: Bool?

    init(cancelled: Bool) {
        transitionWasCancelled = cancelled
        super.init()
        profile.view.frame = containerView.bounds
        containerView.addSubview(profile.view)
    }

    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { key == .from ? profile : chat }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { key == .from ? profile.view : chat.view }
    func initialFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
    func finalFrame(for vc: UIViewController) -> CGRect { containerView.bounds }
    func completeTransition(_ didComplete: Bool) { completed = didComplete }
    func updateInteractiveTransition(_ percentComplete: CGFloat) {}
    func finishInteractiveTransition() {}
    func cancelInteractiveTransition() {}
    func pauseInteractiveTransition() {}
}
