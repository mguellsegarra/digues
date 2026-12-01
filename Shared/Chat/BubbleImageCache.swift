import AVFoundation
import CoreGraphics
import Foundation

/// Decoded pictures and video first frames, cached by file path.
enum BubbleImageCache {
    struct Entry: @unchecked Sendable {
        let file: String
        let image: ChatThumbnailImage
        let durationSeconds: Int?
    }

    // NSCache is thread-safe.
    nonisolated(unsafe) private static let cache = NSCache<NSString, Box>()
    private final class Box { let entry: Entry; init(_ entry: Entry) { self.entry = entry } }

    static func cached(_ path: String) -> Entry? { cache.object(forKey: path as NSString)?.entry }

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
            duration = (try? await asset.load(.duration)).flatMap { wholeSeconds($0.seconds) }
        } else {
            guard let frame = still(path) else { return nil }
            pixels = frame
        }
        let entry = Entry(file: path, image: wrap(pixels, for: path), durationSeconds: duration)
        cache.setObject(Box(entry), forKey: path as NSString, cost: pixels.bytesPerRow * pixels.height)
        return entry
    }

    /// nil for a duration a file can report but `Int` can't hold (indefinite, NaN, huge) or that is negative.
    static func wholeSeconds(_ seconds: Double) -> Int? {
        Int(exactly: seconds.rounded()).flatMap { $0 >= 0 ? $0 : nil }
    }
}
