import AVFoundation
import ImageIO
import SwiftUI
import UIKit

/// One gallery item: pinch and double-tap zoom
/// (1x to max(aspect fill, 3x)), single tap for the chrome or the next page, and a vertical drag that follows the
/// finger to dismiss.
struct ZoomableMediaView: UIViewRepresentable {
    enum Content { case image(UIImage), player(AVPlayer) }

    let content: Content
    /// Natural pixel size, used for aspect fit; zero fills the screen (the player letterboxes itself).
    let naturalSize: CGSize
    /// `step` is -1 or 1 for a tap that turns the page, 0 otherwise.
    var onTap: (_ step: Int) -> Void = { _ in }
    /// Taps near the side edges turn the page.
    var turnsPages = false
    var editorDismissEnabled: Bool?
    var onZoomChange: (Bool) -> Void = { _ in }
    /// Signed vertical distance from rest; `animated` when it springs back.
    var onDrag: (CGFloat, Bool) -> Void = { _, _ in }
    var onDismiss: () -> Void = {}

    func makeUIView(context: Context) -> ZoomContainerView { ZoomContainerView() }

    func updateUIView(_ view: ZoomContainerView, context: Context) {
        view.onTap = onTap
        view.turnsPages = turnsPages
        view.editorDismissEnabled = editorDismissEnabled
        view.onZoomChange = onZoomChange
        view.onDrag = onDrag
        view.onDismiss = onDismiss
        view.set(content, naturalSize: naturalSize)
    }
}

final class ZoomContainerView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var onTap: (Int) -> Void = { _ in }
    var turnsPages = false
    var editorDismissEnabled: Bool? {
        didSet {
            dismissPan.isEnabled = editorDismissEnabled == nil
            editorPan.isEnabled = editorDismissEnabled == true
        }
    }
    private lazy var editorPan = EditorVerticalPan(target: self, action: #selector(editorPanned(_:)))
    var onZoomChange: (Bool) -> Void = { _ in }
    var onDrag: (CGFloat, Bool) -> Void = { _, _ in }
    var onDismiss: () -> Void = {}

    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let imageView = UIImageView()
    private let playerView = PlayerLayerView()
    private var naturalSize = CGSize.zero
    private var isZoomed = false
    private var lastBounds = CGRect.zero
    private lazy var dismissPan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
    private lazy var doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.delegate = self
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .fast
        scrollView.bouncesZoom = true
        // Unzoomed there is nothing to pan; leaving it on would steal the gallery's paging swipes.
        scrollView.isScrollEnabled = false
        addSubview(scrollView)
        scrollView.addSubview(contentView)
        for view in [imageView, playerView] as [UIView] {
            view.frame = contentView.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(view)
        }
        imageView.contentMode = .scaleAspectFit
        imageView.accessibilityIgnoresInvertColors = true

        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        scrollView.addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(tap)
        dismissPan.delegate = self
        addGestureRecognizer(dismissPan)
        editorPan.delegate = self
        editorPan.isEnabled = false
        addGestureRecognizer(editorPan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func set(_ content: ZoomableMediaView.Content, naturalSize: CGSize) {
        switch content {
        case .image(let image):
            if imageView.image !== image { imageView.image = image }
            playerView.playerLayer.player = nil
        case .player(let player):
            if playerView.playerLayer.player !== player { playerView.playerLayer.player = player }
            imageView.image = nil
        }
        if self.naturalSize != naturalSize {
            self.naturalSize = naturalSize
            lastBounds = .zero
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds != lastBounds, bounds.width > 0 else { return }
        lastBounds = bounds
        // bounds/center, not frame, because the dismiss drag moves the scroll view with a transform.
        scrollView.bounds = CGRect(origin: scrollView.bounds.origin, size: bounds.size)
        scrollView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        scrollView.zoomScale = 1
        let source = naturalSize.width > 0 && naturalSize.height > 0 ? naturalSize : bounds.size
        let fit = min(bounds.width / source.width, bounds.height / source.height)
        let fill = max(bounds.width / source.width, bounds.height / source.height)
        let fitted = CGSize(width: floor(source.width * fit), height: floor(source.height * fit))
        contentView.frame = CGRect(origin: .zero, size: fitted)
        scrollView.contentSize = fitted
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = max(fill / fit, 3)
        centerContent()
    }

    private func centerContent() {
        let x = max(0, (scrollView.bounds.width - contentView.frame.width) / 2)
        let y = max(0, (scrollView.bounds.height - contentView.frame.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    // MARK: Zoom

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        let zoomed = scrollView.zoomScale > scrollView.minimumZoomScale + 0.01
        if zoomed != isZoomed {
            isZoomed = zoomed
            scrollView.isScrollEnabled = zoomed
            onZoomChange(zoomed)
        }
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
        } else {
            let point = gesture.location(in: contentView)
            let scale = scrollView.maximumZoomScale
            let size = CGSize(width: scrollView.bounds.width / scale, height: scrollView.bounds.height / scale)
            scrollView.zoom(
                to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size),
                animated: true)
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) { onTap(step(atX: gesture.location(in: self).x)) }

    /// A zoomed picture keeps its taps.
    private func step(atX x: CGFloat) -> Int {
        turnsPages && !isZoomed ? Self.edgeStep(x: x, width: bounds.width) : 0
    }

    /// -1 in the left fifth, 1 in the right fifth, 0 between them.
    nonisolated static func edgeStep(x: CGFloat, width: CGFloat) -> Int {
        x < width / 5 ? -1 : x > width * 4 / 5 ? 1 : 0
    }

    /// Where taps turn the page there is no double tap, so quick taps don't zoom and each counts at once.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        gesture !== doubleTap || step(atX: touch.location(in: self).x) == 0
    }

    // MARK: Swipe to dismiss

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        // UIKit also asks about ancestors' recognizers here (the gallery's paging pan); only judge our own.
        if gesture === editorPan { return !isZoomed }
        guard gesture === dismissPan else { return super.gestureRecognizerShouldBegin(gesture) }
        // The first velocity sample can be noise; the distance moved so far is the steadier signal.
        let translation = dismissPan.translation(in: self)
        let motion = translation == .zero ? dismissPan.velocity(in: self) : translation
        return !isZoomed && abs(motion.y) > abs(motion.x) * 1.2
    }

    /// Lets the gallery's paging pan run alongside; whichever direction wins, the other fails.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { gestureRecognizer === dismissPan || gestureRecognizer === editorPan }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        trackDismiss(state: pan.state, distance: pan.translation(in: self).y, velocity: pan.velocity(in: self).y)
    }

    @objc private func editorPanned(_ pan: EditorVerticalPan) {
        trackDismiss(state: pan.state, distance: pan.distance, velocity: pan.speed)
    }

    private func trackDismiss(state: UIGestureRecognizer.State, distance: CGFloat, velocity: CGFloat) {
        switch state {
        case .changed:
            scrollView.transform = CGAffineTransform(translationX: 0, y: distance)
            onDrag(distance, false)
        case .ended, .cancelled:
            // A quarter of the screen or 1000pt/s commits.
            let commits =
                editorDismissEnabled == nil
                ? abs(distance) > bounds.height / 4 || abs(velocity) > 1000
                : abs(distance) >= 128 || abs(velocity) >= 700
            if state == .ended && commits {
                let direction: CGFloat = (distance == 0 ? velocity : distance) < 0 ? -1 : 1
                onDismiss()
                UIView.animate(withDuration: 0.25, delay: 0, options: .curveLinear) {
                    self.scrollView.transform = CGAffineTransform(translationX: 0, y: direction * self.bounds.height)
                    self.scrollView.alpha = 0
                }
            } else {
                onDrag(0, true)
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0) {
                    self.scrollView.transform = .identity
                }
            }
        default:
            break
        }
    }
}

final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

extension UIImage {
    /// Received files are untrusted: decode downsampled and fall back to the first frame when a GIF is too big.
    static let maxStillSide = 4096
    static let maxFrameSide = 1024
    static let maxFrames = 300
    static let maxAnimatedPixels = 32_000_000

    /// Decodes a still image, or every frame of a GIF as an animated image.
    static func gallery(contentsOfFile path: String, maxFrameSide: Int = maxFrameSide) -> UIImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let count = CGImageSourceGetCount(source)
        let still = { downsampled(source, 0, maxSide: maxStillSide).map { UIImage(cgImage: $0) } }
        guard count > 1, count <= maxFrames else { return still() }
        var frames: [UIImage] = []
        var duration = 0.0
        var pixels = 0
        for index in 0..<count {
            guard let frame = downsampled(source, index, maxSide: maxFrameSide) else { continue }
            // Count what was really decoded: header sizes can lie or be missing.
            pixels += frame.width * frame.height
            guard pixels <= maxAnimatedPixels else { return still() }
            frames.append(UIImage(cgImage: frame))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]) as? Double ?? 0.1
            duration += delay < 0.02 ? 0.1 : delay  // browsers' minimum frame delay
        }
        return UIImage.animatedImage(with: frames, duration: duration)
    }

    /// Any image file from a peer (avatars, quotes, bubbles, link previews) is untrusted: decode it no larger than needed.
    /// Cached, because view bodies call this; a file replaced at the same path has a new date and decodes again.
    /// shortcut: the first decode runs on the caller's (often main) thread, move it to a background load if lists stutter.
    static func downsampled(contentsOfFile path: String, maxPixelSize: Int) -> UIImage? {
        let url = URL(fileURLWithPath: path)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key = "\(maxPixelSize) \(modified?.timeIntervalSinceReferenceDate ?? 0) \(path)" as NSString
        if let hit = downsampledCache.object(forKey: key) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let decoded = downsampled(source, 0, maxSide: maxPixelSize)
        else { return nil }
        let image = UIImage(cgImage: decoded)
        downsampledCache.setObject(image, forKey: key, cost: decoded.bytesPerRow * decoded.height)
        return image
    }

    // NSCache is thread-safe.
    nonisolated(unsafe) private static let downsampledCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 << 20
        return cache
    }()

    private static func downsampled(_ source: CGImageSource, _ index: Int, maxSide: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(
            source, index,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
            ] as CFDictionary)
    }
}

private final class EditorVerticalPan: UIGestureRecognizer {
    private var start: CGPoint?
    private var samples: [(time: TimeInterval, y: CGFloat)] = []
    private(set) var distance: CGFloat = 0
    var speed: CGFloat {
        guard let last = samples.last, let first = samples.first(where: { last.time - $0.time <= 0.1 }),
            last.time - first.time > 0.001
        else { return 0 }
        return (last.y - first.y) / (last.time - first.time)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard start == nil, touches.count == 1, let touch = touches.first else {
            state = state == .possible ? .failed : .cancelled
            return
        }
        let point = touch.location(in: view?.window)
        start = point
        samples = [(touch.timestamp, point.y)]
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let start, let touch = touches.first else { return }
        let point = touch.location(in: view?.window)
        distance = point.y - start.y
        samples.append((touch.timestamp, point.y))
        if samples.count > 8 { samples.removeFirst() }
        if state == .possible {
            if abs(point.x - start.x) >= 10 { state = .failed } else if abs(distance) >= 12 { state = .began }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }
    override func reset() {
        super.reset()
        start = nil
        samples.removeAll(keepingCapacity: true)
        distance = 0
    }
}
