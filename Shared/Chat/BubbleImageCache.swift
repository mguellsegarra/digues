import AVFoundation
import CoreGraphics
import Foundation
import Synchronization

/// Decoded pictures and video first frames, cached by file path.
enum BubbleImageCache {
    struct Entry: @unchecked Sendable {
        let file: String
        let image: ChatThumbnailImage
        let durationSeconds: Int?
    }

    // NSCache is thread-safe. Cap scales with device memory (128-256 MB) so albums stay warm on iPhone and Mac.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        let cap = min(ProcessInfo.processInfo.physicalMemory / 16, 256 * 1024 * 1024)
        cache.totalCostLimit = Int(max(128 * 1024 * 1024, cap))
        return cache
    }()
    private final class Box { let entry: Entry; init(_ entry: Entry) { self.entry = entry } }
    nonisolated(unsafe) private static let videoSizes = NSCache<NSString, SizeBox>()
    private final class SizeBox { let size: CGSize; init(_ size: CGSize) { self.size = size } }

    /// The cached paths, so files rewritten in place can be dropped; NSCache can't list them.
    // shortcut: paths NSCache evicted stay listed (a few bytes each), prune them if a session ever holds many thousands.
    private static let paths = Mutex<Set<String>>([])

    static func cached(_ path: String) -> Entry? { cache.object(forKey: path as NSString)?.entry }
    static func cachedVideoSize(_ path: String) -> CGSize? { videoSizes.object(forKey: path as NSString)?.size }

    /// Seeds `destinationPath` from `sourcePath`'s cached image so a newly copied sticker blob knows its exact aspect
    /// ratio and image on frame 0.
    static func alias(from sourcePath: String, to destinationPath: String) {
        guard sourcePath != destinationPath, cached(destinationPath) == nil, let source = cached(sourcePath) else { return }
        let aliased = Entry(file: destinationPath, image: source.image, durationSeconds: source.durationSeconds)
        cache.setObject(Box(aliased), forKey: destinationPath as NSString)
        paths.withLock { _ = $0.insert(destinationPath) }
    }

    /// Drops a single cached picture (for example, when a View Once media message is deleted).
    static func remove(_ path: String) {
        paths.withLock { _ = $0.remove(path) }
        cache.removeObject(forKey: path as NSString)
        videoSizes.removeObject(forKey: path as NSString)
    }

    /// Drops pictures of files whose bytes were replaced (a sticker pack update).
    static func forget(pathsStartingWith prefix: String) {
        let dropped = paths.withLock { paths in
            let dropped = paths.filter { $0.hasPrefix(prefix) }
            paths.subtract(dropped)
            return dropped
        }
        for path in dropped { cache.removeObject(forKey: path as NSString) }
    }

    /// `held` while it still shows `file`, else whatever is warm for `file`: never another file's picture.
    static func entry(_ held: Entry?, for file: String?) -> Entry? {
        guard let file else { return nil }
        return held?.file == file ? held : cached(file)
    }

    @concurrent static func load(_ path: String, isVideo: Bool) async -> Entry? {
        if let hit = cached(path) { return hit }
        let pixels: CGImage
        var duration: Int?
        if isVideo {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 900, height: 900)
            guard let frame = try? await generator.image(at: .zero).image else { return nil }
            pixels = frame
            videoSizes.setObject(SizeBox(CGSize(width: frame.width, height: frame.height)), forKey: path as NSString)
            duration = (try? await asset.load(.duration)).flatMap { wholeSeconds($0.seconds) }
        } else {
            guard let frame = still(path) else { return nil }
            pixels = frame
        }
        let entry = Entry(file: path, image: wrap(pixels, for: path), durationSeconds: duration)
        cache.setObject(Box(entry), forKey: path as NSString, cost: pixels.bytesPerRow * pixels.height)
        paths.withLock { _ = $0.insert(path) }
        return entry
    }

    /// nil for a duration a file can report but `Int` can't hold (indefinite, NaN, huge) or that is negative.
    static func wholeSeconds(_ seconds: Double) -> Int? {
        Int(exactly: seconds.rounded()).flatMap { $0 >= 0 ? $0 : nil }
    }
}
