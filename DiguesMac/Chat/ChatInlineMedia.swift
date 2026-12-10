import AVFoundation
import AppKit
import ImageIO

/// Only one frame is decoded ahead. Scrolling the row away cancels the reading task.
enum ChatAnimatedImage {
    @concurrent static func play(_ file: String, display: @escaping @MainActor @Sendable (CGImage) -> Void) async {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, options as CFDictionary) else {
            return
        }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return }
        let thumbnail: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 600,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
        ]
        var index = 0
        while !Task.isCancelled {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnail as CFDictionary) else { return }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let timing =
                properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                ?? properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
                ?? properties?[kCGImagePropertyWebPDictionary] as? [CFString: Any]
            let seconds =
                (timing?[kCGImagePropertyGIFUnclampedDelayTime] ?? timing?[kCGImagePropertyGIFDelayTime]) as? Double ?? 0.1
            guard !Task.isCancelled else { return }
            await display(image)
            do { try await Task.sleep(for: .seconds(seconds.isFinite ? min(60, max(0.025, seconds)) : 0.1)) } catch { return }
            index = (index + 1) % count
        }
    }
}

@MainActor
final class ChatInlineMovie: NSView {
    let file: String
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(file: String) {
        self.file = file
        super.init(frame: .zero)
        wantsLayer = true
        player.isMuted = true
        player.allowsExternalPlayback = false
        let video = layer as? AVPlayerLayer
        video?.videoGravity = .resizeAspectFill
        video?.masksToBounds = true
        video?.player = player
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: URL(fileURLWithPath: file)))
        player.play()
        setAccessibilityElement(false)
    }

    func applyMask(_ path: CGPath) {
        let mask = layer?.mask as? CAShapeLayer ?? CAShapeLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = bounds
        mask.path = path
        layer?.mask = mask
        CATransaction.commit()
    }

    override func makeBackingLayer() -> CALayer { AVPlayerLayer() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    required init?(coder: NSCoder) { nil }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        removeFromSuperview()
    }
}
