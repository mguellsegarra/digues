import Foundation
import ImageIO
import Synchronization

typealias ChatThumbnailImage = CGImage

extension BubbleImageCache {
    // Resizing a row still needs its prepared aspect ratio after NSCache releases the pixels.
    private static let sizes = Mutex([String: CGSize]())

    static func pixelSize(_ path: String) -> CGSize? { sizes.withLock { $0[path] } }

    static func wrap(_ pixels: CGImage, for path: String) -> ChatThumbnailImage {
        sizes.withLock { $0[path] = CGSize(width: pixels.width, height: pixels.height) }
        return pixels
    }

    static func still(_ path: String) -> CGImage? {
        // An animated sticker's thumbnail is its first frame.
        if path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") { return LottieSticker.still(path, side: 320) }
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 900,
            ] as CFDictionary)
    }
}

/// The peer inspector consumes pixels directly from the same warm cache as the conversation.
enum ChatThumbnails {
    static func cached(_ path: String) -> CGImage? { BubbleImageCache.cached(path)?.image }
    static func load(_ path: String, video: Bool) async -> CGImage? { await BubbleImageCache.load(path, isVideo: video)?.image }
}
