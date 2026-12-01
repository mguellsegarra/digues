import SwiftUI
import UIKit

enum ProfileSourceKind { case title, avatar }
enum ProfileElement: Int { case avatar, name, status }

@MainActor @Observable final class ProfileSources {
    @ObservationIgnored weak var title: UIView?
    @ObservationIgnored weak var avatar: UIView?
    var inFlight = false

    func snapshotInitials() -> UIImage? {
        guard let avatar else { return nil }
        var ancestor: UIView? = avatar
        while let view = ancestor, !(view is UINavigationBar) { ancestor = view.superview }
        guard let bar = ancestor as? UINavigationBar else { return nil }
        let rect = avatar.convert(avatar.bounds.insetBy(dx: 3, dy: 3), to: bar)
        guard !rect.isEmpty else { return nil }
        return UIGraphicsImageRenderer(size: rect.size).image { context in
            context.cgContext.translateBy(x: -rect.minX, y: -rect.minY)
            bar.drawHierarchy(in: bar.bounds, afterScreenUpdates: false)
        }
    }
}

struct ProfileZoomSource: UIViewRepresentable {
    let router: TabRouter?
    let kind: ProfileSourceKind

    func makeUIView(context: Context) -> UIView {
        let marker = UIView()
        marker.isUserInteractionEnabled = false
        return marker
    }

    func updateUIView(_ view: UIView, context: Context) {
        switch kind {
        case .title: router?.profileSources.title = view
        case .avatar: router?.profileSources.avatar = view
        }
    }
}

@MainActor @Observable final class ProfileArrival {
    weak var source: UIViewController?
    let sources: ProfileSources
    let kind: ProfileSourceKind
    let titleRect: CGRect?
    let avatarRect: CGRect?
    let initials: UIImage?
    @ObservationIgnored weak var portraitCanvas: UIView?
    private(set) var borrowed = Set<ProfileElement>()
    @ObservationIgnored private let markers = NSMapTable<NSNumber, ProfileMarker>.strongToWeakObjects()

    init(source: UIViewController, sources: ProfileSources, kind: ProfileSourceKind, needsInitials: Bool = false) {
        self.source = source
        self.sources = sources
        self.kind = kind
        initials = needsInitials ? sources.snapshotInitials() : nil
        // Search can replace the chat toolbar before the return transition starts.
        titleRect = sources.title.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) }
        avatarRect = sources.avatar.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil).insetBy(dx: 3, dy: 3) }
    }

    func register(_ view: ProfileMarker, for element: ProfileElement) {
        markers.setObject(view, forKey: NSNumber(value: element.rawValue))
    }

    func marker(_ element: ProfileElement) -> ProfileMarker? { markers.object(forKey: NSNumber(value: element.rawValue)) }

    func lend(_ elements: Set<ProfileElement>) { borrowed = elements }

}

extension EnvironmentValues {
    @Entry var profileArrival: ProfileArrival?
}

final class ProfileMarker: UIView {
    var image: UIImage?
    var landingImage: UIImage?
    var text: String?
}

private struct ArrivalMarker: UIViewRepresentable {
    let arrival: ProfileArrival
    let element: ProfileElement
    let image: UIImage?
    let landingImage: UIImage?
    let text: String?

    func makeUIView(context: Context) -> ProfileMarker {
        let marker = ProfileMarker()
        marker.isUserInteractionEnabled = false
        return marker
    }

    func updateUIView(_ view: ProfileMarker, context: Context) {
        view.image = image
        view.landingImage = landingImage
        view.text = text
        arrival.register(view, for: element)
    }
}

private struct ArrivalElement: ViewModifier {
    let element: ProfileElement
    let image: UIImage?
    let landingImage: UIImage?
    let text: String?
    @Environment(\.profileArrival) private var arrival

    func body(content: Content) -> some View {
        content.opacity(arrival?.borrowed.contains(element) == true ? 0 : 1)
            .background {
                if let arrival {
                    ArrivalMarker(arrival: arrival, element: element, image: image, landingImage: landingImage, text: text)
                }
            }
    }
}

extension View {
    func profileArrivalElement(
        _ element: ProfileElement, image: UIImage? = nil, landingImage: UIImage? = nil, text: String? = nil
    ) -> some View {
        modifier(ArrivalElement(element: element, image: image, landingImage: landingImage, text: text))
    }
}

struct ProfileArrivalCanvas: UIViewRepresentable {
    @Environment(\.profileArrival) private var arrival

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { arrival?.portraitCanvas = view }
}

/// The enlarged portrait stays below the action buttons as it opens out of the trailing avatar.
private final class LandingPortrait: UIImageView {
    private let shade = CAGradientLayer()

    init(image: UIImage, height: CGFloat, topShade: CGFloat) {
        super.init(image: image)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        shade.colors = [
            UIColor.black.withAlphaComponent(0.4).cgColor, UIColor.clear.cgColor,
            UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.32).cgColor,
        ]
        shade.locations = [
            0, NSNumber(value: min(0.4, topShade / max(1, height))),
            NSNumber(value: max(0.4, 1 - PeerInfoHeaderLayout.bottomShade / max(1, height))), 1,
        ]
        layer.addSublayer(shade)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        CATransaction.commit()
    }
}

extension CGRect {
    fileprivate func travel(to end: CGRect, horizontal: CGFloat, top: CGFloat, bottom: CGFloat) -> CGRect {
        let left = minX + (end.minX - minX) * horizontal
        let right = maxX + (end.maxX - maxX) * horizontal
        let upper = minY + (end.minY - minY) * top
        let lower = maxY + (end.maxY - maxY) * bottom
        return CGRect(x: left, y: upper, width: max(1, right - left), height: max(1, lower - upper))
    }
}

/// 0…1 inside a window of the clock; closing has its own windows, it is not the opening played backwards.
private func profilePhase(_ time: CGFloat, opening: Bool, _ open: (CGFloat, CGFloat), _ close: (CGFloat, CGFloat)) -> CGFloat {
    func smooth(_ x: CGFloat) -> CGFloat {
        let r = min(1, max(0, x))
        return r * r * (3 - 2 * r)
    }
    return opening ? smooth((time - open.0) / (open.1 - open.0)) : 1 - smooth((1 - time - close.0) / (close.1 - close.0))
}

/// The profile as a card under a back swipe: it shrinks around the touch point, which stays under the finger.
struct ProfileCardPose: Equatable {
    var offset = CGSize.zero
    var anchor = CGPoint.zero
    /// How far the finger went toward the trailing swipe.
    var travel: CGFloat = 0

    func scale(width: CGFloat, weight: CGFloat) -> CGFloat {
        1 - (1 - max(1 - 0.7 * travel / max(1, width), 0.45)) * weight
    }

    /// How far the page has gone into the card, 0…1.
    func fade(width: CGFloat) -> CGFloat { min(travel / (max(1, width) * 0.35), 1) }

    /// The pose for a view centred at `center`, both in the container's coordinates.
    func transform(center: CGPoint, width: CGFloat, weight: CGFloat) -> CGAffineTransform {
        let s = scale(width: width, weight: weight)
        return CGAffineTransform(
            a: s, b: 0, c: 0, d: s,
            tx: (anchor.x - center.x) * (1 - s) + offset.width * weight,
            ty: (anchor.y - center.y) * (1 - s) + offset.height * weight)
    }

    /// A release closes past 0.3 of the width, or when flung: projected past half of it at over 300 pt/s.
    static func commits(travel: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        let projected = travel + velocity * 0.998 / (1 - 0.998) / 1000
        return travel > width * 0.3 || (projected > width * 0.5 && velocity > 300)
    }
}

/// Reveal the live profile from the chat title while the portrait travels from the trailing button.
@MainActor
final class ProfileArrivalAnimator: NSObject, UIViewControllerAnimatedTransitioning,
    UIViewControllerInteractiveTransitioning
{
    private let arrival: ProfileArrival
    private let opening: Bool
    private var running: UIViewPropertyAnimator?
    private var pose = ProfileCardPose()
    /// A back swipe holds the card: the close runs once the finger lets go.
    private var held: (any UIViewControllerContextTransitioning)?
    private var redraw: (() -> Void)?
    private var launch: (() -> Void)?
    private var finish: (() -> Void)?
    private var pendingRelease: Bool?

    init(arrival: ProfileArrival, opening: Bool) {
        self.arrival = arrival
        self.opening = opening
    }

    private var response: Double { opening ? (arrival.kind == .avatar ? 0.48 : 0.44) : 0.4 }
    func transitionDuration(using context: (any UIViewControllerContextTransitioning)?) -> TimeInterval { response * 1.35 }

    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        interruptibleAnimator(using: context).startAnimation()
    }

    func startInteractiveTransition(_ context: any UIViewControllerContextTransitioning) {
        held = context
        _ = interruptibleAnimator(using: context)
        if let pendingRelease { release(commit: pendingRelease) }
    }

    func drag(_ pose: ProfileCardPose) {
        self.pose = pose
        redraw?()
    }

    func release(commit: Bool) {
        guard let context = held else {
            pendingRelease = commit
            return
        }
        held = nil
        pendingRelease = nil
        if commit {
            context.finishInteractiveTransition()
            launch?()
            running?.startAnimation()
        } else {
            context.cancelInteractiveTransition()
            let back = UIViewPropertyAnimator(duration: 0.4, dampingRatio: 0.85) { [self] in
                pose = ProfileCardPose()
                redraw?()
            }
            back.addCompletion { [self] _ in finish?() }
            back.startAnimation()
        }
    }

    func interruptibleAnimator(using context: any UIViewControllerContextTransitioning) -> any UIViewImplicitlyAnimating {
        if let running { return running }
        let container = context.containerView
        let duration = transitionDuration(using: context)
        let animation = UIViewPropertyAnimator(duration: duration, curve: .linear)
        running = animation
        guard let from = context.view(forKey: .from), let to = context.view(forKey: .to),
            let destination = context.viewController(forKey: .to)
        else {
            animation.addCompletion { _ in context.completeTransition(false) }
            return animation
        }
        to.frame = context.finalFrame(for: destination)
        if opening { container.addSubview(to) } else { container.insertSubview(to, belowSubview: from) }
        let profile = opening ? to : from
        container.layoutIfNeeded()
        profile.layoutIfNeeded()
        let frame = profile.bounds
        let origin =
            arrival.titleRect.map { profile.convert($0, from: nil) }
            ?? CGRect(x: frame.midX - 89, y: profile.safeAreaInsets.top, width: 178, height: 44)
        let smallPhoto = arrival.avatarRect.map { profile.convert($0, from: nil) }
        let clip = UIView()
        clip.backgroundColor = .black
        clip.layer.cornerCurve = .continuous
        let originalMask = profile.mask
        profile.mask = clip
        // The card's own paint: the page fades out first, then the card thins into the title pill.
        let card = UIView()
        card.isUserInteractionEnabled = false
        card.backgroundColor = profile.backgroundColor ?? .systemBackground
        card.layer.cornerCurve = .continuous
        container.insertSubview(card, belowSubview: profile)
        // Under the paint the card is glass, like the title pill it lands on.
        let glass = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        glass.isUserInteractionEnabled = false
        glass.clipsToBounds = true
        glass.layer.cornerCurve = .continuous
        container.insertSubview(glass, belowSubview: card)
        let overlay = UIView(frame: profile.convert(frame, to: container))
        overlay.isUserInteractionEnabled = false
        container.addSubview(overlay)
        // The navigation bar is outside the transition container. Keep its back button while the card owns its title.
        let bar = destination.navigationController?.navigationBar
        let trailingMask = UIView()
        // Closing hands the bar back as the flights settle, so the real glass header fades in under them.
        let handoverMask = UIView()
        let previousBarMask = bar?.layer.mask
        let previousMaskView = bar?.mask
        if let bar {
            let mask = UIView(frame: bar.bounds)
            let rtl = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let leadingMask = UIView(
                frame: CGRect(x: rtl ? bar.bounds.width - 68 : 0, y: 0, width: 68, height: bar.bounds.height))
            let trailingWidth = min(136, bar.bounds.width / 3)
            trailingMask.frame = CGRect(
                x: rtl ? 0 : bar.bounds.width - trailingWidth, y: 0, width: trailingWidth, height: bar.bounds.height)
            leadingMask.backgroundColor = .black
            trailingMask.backgroundColor = .black
            trailingMask.alpha = opening ? 0 : 1
            handoverMask.frame = bar.bounds
            handoverMask.backgroundColor = .black
            handoverMask.alpha = 0
            mask.addSubview(leadingMask)
            mask.addSubview(trailingMask)
            mask.addSubview(handoverMask)
            bar.mask = mask
        }
        arrival.sources.inFlight = true
        var flights: [(ProfileElement, UIView, CGRect, CGRect)] = []
        let portrait = arrival.marker(.avatar)
        let portraitRect = portrait.map { $0.convert($0.bounds, to: profile) }
        var landing: LandingPortrait?
        let fullPhoto = (portraitRect?.width ?? 0) > frame.width * 0.85
        if let portrait, let image = portrait.image ?? arrival.initials, let end = portraitRect, !end.isEmpty, let smallPhoto {
            let view = UIImageView(image: image)
            view.contentMode = .scaleAspectFill
            view.clipsToBounds = true
            overlay.addSubview(view)
            if fullPhoto, let canvas = arrival.portraitCanvas {
                let photo = LandingPortrait(
                    image: portrait.landingImage ?? image, height: end.height, topShade: profile.safeAreaInsets.top + 20)
                canvas.addSubview(photo)
                landing = photo
            }
            flights.append((.avatar, view, smallPhoto, end))
        }
        for element in [ProfileElement.name, .status] {
            guard let marker = arrival.marker(element), let text = marker.text, !text.isEmpty else { continue }
            let target = marker.convert(marker.bounds, to: profile)
            guard !target.isEmpty else { continue }
            let name = element == .name
            let label = UILabel()
            label.text = text
            label.textAlignment = .center
            label.textColor = fullPhoto ? .white : (name ? .label : .secondaryLabel)
            let token = name ? DiguesTypography.peerInfoName : DiguesTypography.peerInfoSubtitle
            let points = DiguesTypography.scaled(token.size, compatibleWith: profile.traitCollection)
            label.font = .systemFont(ofSize: points, weight: name ? .medium : .regular)
            label.bounds = CGRect(origin: .zero, size: target.size)
            let finalScale: CGFloat = fullPhoto && name ? 0.8 : 1
            let end = target.insetBy(dx: target.width * (1 - finalScale) / 2, dy: target.height * (1 - finalScale) / 2)
            let scale = min((name ? 17 : 13) / points, (origin.width - 18) / max(1, target.width))
            let size = CGSize(width: target.width * scale, height: target.height * scale)
            let hasStatus = arrival.marker(.status)?.text?.isEmpty == false
            let y = origin.midY + (name ? (hasStatus ? -7 : 0) : 10)
            let start = CGRect(x: origin.midX - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
            overlay.addSubview(label)
            flights.append((element, label, start, end))
        }
        arrival.lend(Set(flights.map(\.0)))

        let pageOrigin = overlay.frame.origin
        var trailingDim: CGFloat = 1
        var handover: CGFloat = 0
        func draw(_ progress: CGFloat) {
            let t = min(1, max(0, progress))
            let lead = t + 0.8 * t * (1 - t)
            clip.frame = origin.travel(to: frame, horizontal: lead, top: lead, bottom: t)
            // A released card lets its pose go as it closes, so it ends in the title, not back at full size.
            let weight = t * (2 - t)
            let lifted = pose.fade(width: frame.width) * weight
            // shortcut: 55 pt stands for the screen's corners, read them when UIKit exposes the radius.
            let rounding = max(lifted, 1 - min(1, max(0, (t - 0.85) / 0.15)))
            clip.layer.cornerRadius = min(min(clip.bounds.width, clip.bounds.height) / 2, 55 * rounding)
            card.bounds.size = clip.bounds.size
            card.center = CGPoint(x: clip.center.x + pageOrigin.x, y: clip.center.y + pageOrigin.y)
            card.layer.cornerRadius = clip.layer.cornerRadius
            glass.bounds.size = card.bounds.size
            glass.center = card.center
            glass.layer.cornerRadius = clip.layer.cornerRadius
            glass.alpha = (1 - profilePhase(t, opening: true, (0.75, 0.97), (0, 1))) * (1 - handover)
            overlay.alpha = 1 - handover
            for view in [profile, card, glass, overlay] {
                view.transform = pose.transform(center: view.center, width: frame.width, weight: weight)
            }
            if held != nil {
                trailingDim = 1 - lifted
                trailingMask.alpha = trailingDim
            }
            card.alpha = profilePhase(t, opening: opening, (0.06, 0.45), (0.3, 0.85)) * (1 - handover)
            // The landing portrait is drawn inside the page, so the page stays whole on that path.
            if landing == nil { profile.alpha = profilePhase(t, opening: opening, (0.45, 0.9), (0, 0.25)) }
            for (element, view, start, end) in flights {
                let rect = start.travel(to: end, horizontal: lead, top: lead, bottom: lead)
                view.center = CGPoint(x: rect.midX, y: rect.midY)
                if element == .avatar {
                    view.bounds.size = rect.size
                    view.layer.cornerRadius = fullPhoto ? start.width * (1 - lead) / 2 : rect.width / 2
                    if let landing, let canvas = landing.superview {
                        landing.frame = canvas.convert(rect, from: profile)
                        landing.layer.cornerRadius = view.layer.cornerRadius
                        view.alpha = max(0, min(1, (0.65 - t) / 0.25))
                    } else if fullPhoto {
                        view.alpha = max(0, min(1, (1 - t) / 0.2))
                    }
                } else {
                    view.transform = CGAffineTransform(
                        scaleX: rect.width / view.bounds.width, y: rect.height / view.bounds.height)
                }
            }
        }
        draw(opening ? 0 : 1)
        if fullPhoto, landing == nil { arrival.lend(Set(flights.map(\.0)).subtracting([.avatar])) }

        let spring = Spring(duration: response, bounce: opening ? (arrival.kind == .avatar ? 0.2 : 0.28) : 0.22)
        redraw = { draw(1) }
        launch = { [opening, arrival] in
            if !opening {
                // The real header shows behind the bar mask once the trailing button is faded out (time 0.42).
                Task {
                    do { try await Task.sleep(for: .seconds(duration * 0.6)) } catch { return }
                    arrival.sources.inFlight = false
                }
            }
            animation.addAnimations {
                UIView.animateKeyframes(withDuration: duration, delay: 0) {
                    for sample in 1...24 {
                        let end = Double(sample) / 24
                        let value = sample == 24 ? end : spring.value(target: 1.0, time: end * duration)
                        UIView.addKeyframe(withRelativeStartTime: end - 1.0 / 24, relativeDuration: 1.0 / 24) {
                            handover = opening ? 0 : min(1, max(0, (end - 0.7) / 0.25))
                            handoverMask.alpha = handover
                            draw(opening ? value : 1 - value)
                            let time = opening ? end : 1 - end
                            trailingMask.alpha = min(trailingDim, max(0, (time - 0.42) / 0.4))
                        }
                    }
                }
            }
        }
        finish = { [self] in
            arrival.lend([])
            arrival.sources.inFlight = false
            bar?.mask = previousMaskView
            if previousMaskView == nil { bar?.layer.mask = previousBarMask }
            profile.mask = originalMask
            profile.alpha = 1
            profile.transform = .identity
            card.removeFromSuperview()
            glass.removeFromSuperview()
            landing?.removeFromSuperview()
            overlay.removeFromSuperview()
            running = nil
            redraw = nil
            launch = nil
            finish = nil
            context.completeTransition(!context.transitionWasCancelled)
        }
        animation.addCompletion { [self] _ in finish?() }
        if held == nil { launch?() } else { draw(1) }
        return animation
    }
}

/// UIKit's standard back gesture drives its slide. A profile pop holds the page as a card under the finger.
@MainActor final class ProfileBackSwipe: NSObject, UIGestureRecognizerDelegate {
    private weak var navigation: UINavigationController?
    private let swipe = UIPanGestureRecognizer()
    private var tracking = false
    private var arriving = false
    /// A swipe that began while the profile was still landing; it pops once the profile is shown.
    private var waiting = false
    private var waitingRelease: Bool?
    private var anchor = CGPoint.zero
    private weak var animator: ProfileArrivalAnimator?
    private var previousEdge = true
    private var previousContent = true

    init(navigation: UINavigationController) {
        self.navigation = navigation
        super.init()
        swipe.maximumNumberOfTouches = 1
        swipe.isEnabled = false
        swipe.delegate = self
        swipe.addTarget(self, action: #selector(pan(_:)))
        navigation.view.addGestureRecognizer(swipe)
    }

    /// The pop this swipe started is interactive; a tap on the back button is not.
    func interaction(for animator: ProfileArrivalAnimator) -> ProfileArrivalAnimator? {
        guard tracking else { return nil }
        self.animator = animator
        return animator
    }

    /// The swipe listens from the start of the push, so one made while the profile lands is not lost.
    func arrive() {
        update(enabled: true)
        arriving = true
    }

    func update(enabled: Bool) {
        tracking = false
        animator = nil
        arriving = false
        defer { if enabled { resumeWaitingSwipe() } else { waiting = false } }
        guard let navigation, swipe.isEnabled != enabled else { return }
        if enabled {
            previousEdge = navigation.interactivePopGestureRecognizer?.isEnabled ?? true
            previousContent = navigation.interactiveContentPopGestureRecognizer?.isEnabled ?? true
        }
        navigation.interactivePopGestureRecognizer?.isEnabled = enabled ? false : previousEdge
        navigation.interactiveContentPopGestureRecognizer?.isEnabled = enabled ? false : previousContent
        swipe.isEnabled = enabled
    }

    private var direction: CGFloat { navigation?.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1 }

    /// Anywhere on the page, like the system back swipe, except over a row that can still scroll back itself.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== navigation?.view {
            if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 {
                let inset = scroll.adjustedContentInset
                let canScrollBack =
                    direction > 0
                    ? scroll.contentOffset.x > -inset.left + 0.5
                    : scroll.contentOffset.x < scroll.contentSize.width - scroll.bounds.width + inset.right - 0.5
                if canScrollBack { return false }
            }
            view = current.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation, arriving || navigation.transitionCoordinator == nil, navigation.viewControllers.count > 1
        else { return false }
        let velocity = swipe.velocity(in: navigation.view)
        return direction * velocity.x > abs(velocity.y)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { other is UIPanGestureRecognizer && other.view is UIScrollView }

    private func resumeWaitingSwipe() {
        guard waiting, let navigation else { return }
        waiting = false
        let release = waitingRelease
        waitingRelease = nil
        switch release {
        case true?: navigation.popViewController(animated: true)
        case false?: break
        case nil:
            tracking = true
            navigation.popViewController(animated: true)
            drag()
        }
    }

    private func drag() {
        guard let view = navigation?.view else { return }
        let moved = swipe.translation(in: view)
        animator?.drag(
            ProfileCardPose(offset: CGSize(width: moved.x, height: moved.y), anchor: anchor, travel: max(0, direction * moved.x)))
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        guard let navigation else { return }
        switch gesture.state {
        case .began:
            anchor = gesture.location(in: navigation.view)
            if arriving {
                waiting = true
                waitingRelease = nil
                return
            }
            tracking = true
            navigation.popViewController(animated: true)
        case .changed:
            drag()
        case .ended:
            let view: UIView = navigation.view
            let commit = ProfileCardPose.commits(
                travel: max(0, direction * gesture.translation(in: view).x),
                velocity: direction * gesture.velocity(in: view).x, width: view.bounds.width)
            if waiting { waitingRelease = commit } else { animator?.release(commit: commit) }
            tracking = false
        case .cancelled, .failed:
            if waiting { waitingRelease = false } else { animator?.release(commit: false) }
            tracking = false
        default: break
        }
    }
}
