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

    @Test func aHeldProfileShrinksAroundTheFingerAndClosesWhenReleased() throws {
        let context = ProfilePopContext(cancelled: false)
        let arrival = ProfileArrival(source: context.chat, sources: ProfileSources(), kind: .title)
        let transition = ProfileArrivalAnimator(arrival: arrival, opening: false)
        transition.startInteractiveTransition(context)
        let anchor = CGPoint(x: 10, y: 400)
        transition.drag(ProfileCardPose(offset: CGSize(width: 201, height: 30), anchor: anchor, travel: 201))

        let page = context.profile.view.transform
        #expect(abs(page.a - 0.65) < 0.001)
        // The touch point stays under the finger.
        let centre = context.profile.view.center
        let touch = CGPoint(x: anchor.x - centre.x, y: anchor.y - centre.y).applying(page)
        #expect(abs(touch.x + centre.x - 211) < 0.001)
        #expect(abs(touch.y + centre.y - 430) < 0.001)

        transition.release(commit: true)
        let animation = try #require(transition.interruptibleAnimator(using: context) as? UIViewPropertyAnimator)
        animation.pauseAnimation()
        animation.stopAnimation(false)
        animation.finishAnimation(at: .end)
        #expect(context.completed == true)
        #expect(context.profile.view.transform == .identity)
        #expect(context.containerView.subviews.count == 2)
    }

    @Test(arguments: [(130.0, 0.0, true), (100.0, 0.0, false), (40.0, 900.0, true), (40.0, 200.0, false)])
    func aReleaseClosesPastAThirdOrWhenFlung(travel: Double, velocity: Double, closes: Bool) {
        #expect(ProfileCardPose.commits(travel: travel, velocity: velocity, width: 402) == closes)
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
