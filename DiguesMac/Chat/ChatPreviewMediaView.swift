import AVKit
import AppKit
import ImageIO

/// The zoom is relative to aspect fit. Pan only along axes where the picture overflows the viewport.
struct ChatPreviewZoom {
    private(set) var scale: CGFloat = 1
    private var offset = CGPoint.zero
    static func maximum(fitting fit: CGSize, in area: CGRect) -> CGFloat {
        guard fit.width > 0, fit.height > 0 else { return 3 }
        return min(64, max(3, area.width / fit.width, area.height / fit.height))
    }

    func frame(fitting fit: CGSize, in area: CGRect) -> CGRect {
        let size = CGSize(width: fit.width * scale, height: fit.height * scale)
        func center(_ shift: CGFloat, _ length: CGFloat, _ available: CGFloat) -> CGFloat {
            let limit = max(0, (length - available) / 2)
            return min(limit, max(-limit, shift))
        }
        return CGRect(
            x: area.midX - size.width / 2 + center(offset.x, size.width, area.width),
            y: area.midY - size.height / 2 + center(offset.y, size.height, area.height),
            width: size.width, height: size.height)
    }

    mutating func set(_ value: CGFloat, at point: CGPoint, fitting fit: CGSize, in area: CGRect) {
        guard value.isFinite else { return }
        let old = frame(fitting: fit, in: area)
        let next = min(Self.maximum(fitting: fit, in: area), max(1, value))
        let factor = next / scale
        scale = next
        offset = CGPoint(
            x: point.x + (old.midX - point.x) * factor - area.midX,
            y: point.y + (old.midY - point.y) * factor - area.midY)
    }

    mutating func pan(by delta: CGPoint, fitting fit: CGSize, in area: CGRect) {
        let old = frame(fitting: fit, in: area)
        offset = CGPoint(x: old.midX - area.midX + delta.x, y: old.midY - area.midY + delta.y)
    }
}

@MainActor
final class ChatPreviewMediaView: NSView, NSGestureRecognizerDelegate {
    private let still = NSImageView()
    private let movie = AVPlayerView()
    private let unavailable = NSTextField(labelWithString: String(localized: "Photo unavailable"))
    private var dimensions = CGSize.zero
    private var load: Task<Void, Never>?
    private var ready: NSKeyValueObservation?
    private(set) var zoom = ChatPreviewZoom()
    private(set) var item: ChatPreviewItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = true
        still.imageScaling = .scaleAxesIndependently
        unavailable.textColor = .secondaryLabelColor
        unavailable.alignment = .center
        unavailable.isHidden = true
        movie.controlsStyle = .floating
        movie.showsFullScreenToggleButton = false
        movie.allowsVideoFrameAnalysis = false
        addSubview(movie)
        addSubview(still)
        addSubview(unavailable)
        let pinch = NSMagnificationGestureRecognizer(target: self, action: #selector(magnifyMedia(_:)))
        addGestureRecognizer(pinch)
        let twice = NSClickGestureRecognizer(target: self, action: #selector(doubleClick(_:)))
        twice.numberOfClicksRequired = 2
        addGestureRecognizer(twice)
        let drag = NSPanGestureRecognizer(target: self, action: #selector(dragImage(_:)))
        drag.delegate = self
        addGestureRecognizer(drag)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    var poster: NSImage? { still.image }
    private var fit: CGSize {
        guard dimensions.width > 0, dimensions.height > 0 else { return bounds.size }
        let factor = min(bounds.width / dimensions.width, bounds.height / dimensions.height)
        return CGSize(width: dimensions.width * factor, height: dimensions.height * factor)
    }

    var pictureFrame: CGRect { zoom.frame(fitting: fit, in: bounds) }

    override func layout() {
        super.layout()
        still.frame = pictureFrame
        unavailable.frame = CGRect(x: 0, y: bounds.midY - 10, width: bounds.width, height: 20)
        movie.frame = ChatPreviewZoom().frame(fitting: fit, in: bounds)
    }

    func show(_ item: ChatPreviewItem) {
        stop()
        self.item = item
        zoom = ChatPreviewZoom()
        movie.magnification = 1
        let path = item.url.path
        let cached = ChatThumbnails.cached(path)
        unavailable.isHidden = true
        still.animates = item.isAnimated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        dimensions = item.size
        still.image = nil
        if let cached { setPoster(NSImage(cgImage: cached, size: .zero)) }
        still.isHidden = false
        movie.isHidden = !item.isVideo
        needsLayout = true
        if item.isVideo {
            movie.player = AVPlayer(url: item.url)
            let messageId = item.messageId
            ready = movie.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, self.item?.messageId == messageId, self.movie.isReadyForDisplay else { return }
                    self.still.isHidden = true
                    if self.dimensions == .zero, let size = self.movie.player?.currentItem?.presentationSize, size.width > 0 {
                        self.dimensions = size
                        self.needsLayout = true
                    }
                }
            }
        }
        load = Task { [weak self] in
            let image: NSImage?
            if item.isVideo {
                guard cached == nil else { return }
                image = await ChatThumbnails.load(path, video: true).map { NSImage(cgImage: $0, size: .zero) }
            } else {
                image = await Self.readImage(item.url, animated: item.isAnimated)
            }
            guard !Task.isCancelled, let self, self.item === item else { return }
            if let image { self.setPoster(image) }
            self.unavailable.isHidden = item.isVideo || self.still.image != nil
        }
    }

    private func setPoster(_ image: NSImage) {
        still.image = image
        if dimensions.width <= 0 || dimensions.height <= 0 { dimensions = image.size }
        needsLayout = true
    }

    @concurrent private static func readImage(_ url: URL, animated: Bool) async -> NSImage? {
        if animated { return NSImage(contentsOf: url) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let pixels = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 8192,
                ] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: pixels, size: .zero)
    }

    func setZoom(_ scale: CGFloat, at point: CGPoint? = nil) {
        let anchor = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        zoom.set(scale, at: anchor, fitting: fit, in: bounds)
        if item?.isVideo == true { movie.setMagnification(zoom.scale, centeredAt: movie.convert(anchor, from: self)) }
        needsLayout = true
    }

    @objc private func magnifyMedia(_ sender: NSMagnificationGestureRecognizer) {
        setZoom(zoom.scale * (1 + sender.magnification), at: sender.location(in: self))
        sender.magnification = 0
    }

    @objc private func doubleClick(_ sender: NSClickGestureRecognizer) {
        let point = sender.location(in: self)
        guard pictureFrame.contains(point) else { return }
        setZoom(zoom.scale > 1 ? 1 : ChatPreviewZoom.maximum(fitting: fit, in: bounds), at: point)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        zoom.scale > 1 && item?.isVideo == false
    }

    @objc private func dragImage(_ sender: NSPanGestureRecognizer) {
        let delta = sender.translation(in: self)
        sender.setTranslation(.zero, in: self)
        zoom.pan(by: delta, fitting: fit, in: bounds)
        needsLayout = true
    }

    func togglePlayback() {
        guard let player = movie.player else { return }
        if player.timeControlStatus == .paused {
            if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
            player.play()
        } else {
            player.pause()
        }
    }

    func stop() {
        load?.cancel()
        load = nil
        ready = nil
        movie.player?.pause()
        movie.player = nil
        item = nil
    }

    isolated deinit { load?.cancel() }
}
