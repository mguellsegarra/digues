import AVFoundation
import Chatmail
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How a media message is concealed on the wire and in the UI.
enum MediaConcealment: Equatable, Hashable, Sendable {
    /// Normal visible photo, GIF or video.
    case none
    /// Tap to reveal inline with particle dust; no Face ID or auto-delete (`SPOILER_` prefix).
    case spoiler
    /// Requires Face ID + View Once alert, opens in a single-item viewer, and deletes locally on close (`VIEWONCE_` prefix).
    case viewOnce

    nonisolated var isHidden: Bool { self != .none }
}

extension ChatMessage {
    /// Concealment mode inferred from the message's viewType and filename prefix.
    nonisolated var mediaConcealment: MediaConcealment {
        MediaSpoiler.concealment(viewType: viewType, fileName: fileName)
    }

    /// True for any hidden media (either Spoiler or View Once).
    nonisolated var isSpoiler: Bool { mediaConcealment.isHidden }

    /// True only for View Once media (`VIEWONCE_` prefix).
    nonisolated var isViewOnce: Bool { mediaConcealment == .viewOnce }
}

/// Wire convention and send preparation for hidden media (Spoiler and View Once: images, GIFs and videos).
/// Core replaces the filename when viewtype is Image/Gif/Video, so hidden media is submitted as `"File"` with a
/// `SPOILER_` or `VIEWONCE_` filename; core infers the media type from the file bytes and keeps the filename intact.
enum MediaSpoiler {
    nonisolated static let spoilerPrefix = "SPOILER_"
    nonisolated static let viewOncePrefix = "VIEWONCE_"
    nonisolated static let supportedViewTypes: Set<String> = ["Image", "Gif", "Video"]

    nonisolated static func concealment(viewType: String, fileName: String?) -> MediaConcealment {
        guard supportedViewTypes.contains(viewType), let fileName else { return .none }
        if fileName.hasPrefix(viewOncePrefix) { return .viewOnce }
        if fileName.hasPrefix(spoilerPrefix) { return .spoiler }
        return .none
    }

    nonisolated static func isSpoiler(viewType: String, fileName: String?) -> Bool {
        concealment(viewType: viewType, fileName: fileName).isHidden
    }

    nonisolated static func wireViewtype(for item: OutgoingAttachment) -> String {
        item.concealment.isHidden && supportedViewTypes.contains(item.viewtype) ? "File" : item.viewtype
    }

    /// Fixed wire name so library filenames never leak and forwarding can never double-prefix.
    nonisolated static func wireFilename(
        for viewtype: String, sourceFilename: String, concealment: MediaConcealment = .spoiler, recodedToJPEG: Bool = false
    ) -> String {
        let prefix: String
        switch concealment {
        case .none: return sourceFilename
        case .spoiler: prefix = spoilerPrefix
        case .viewOnce: prefix = viewOncePrefix
        }
        switch viewtype {
        case "Gif":
            return "\(prefix)animation.gif"
        case "Video":
            return "\(prefix)video.mp4"
        case "Image":
            let ext = URL(fileURLWithPath: sourceFilename).pathExtension.lowercased()
            return !recodedToJPEG && ext == "png" ? "\(prefix)image.png" : "\(prefix)image.jpg"
        default:
            return sourceFilename
        }
    }

    /// Core's `media_quality` limits: 0 balanced (940 KB / 1760 px), 1 worse (130 KB / 640 px).
    nonisolated static func limits(for mediaQuality: Int) -> (maxBytes: Int, maxGeoMean: Double) {
        mediaQuality == 1 ? (130_000, 640) : (940_000, 1760)
    }

    /// Downscales a hidden image sent through the `"File"` route when it exceeds core's byte limit,
    /// because core skips its own image recoding for `"File"`. Returns nil when no resize is needed.
    @concurrent static func prepareForSend(of url: URL, viewtype: String, mediaQuality: Int) async throws -> URL? {
        guard viewtype == "Image" else { return nil }
        let limit = limits(for: mediaQuality)
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize > limit.maxBytes else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Double,
            let height = props[kCGImagePropertyPixelHeight] as? Double,
            width > 0, height > 0
        else { return nil }
        let geoMean = (width * height).squareRoot()
        let scale = min(1.0, limit.maxGeoMean / geoMean)
        let maxPixel = max(1, Int((max(width, height) * scale).rounded()))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "clean/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: "hidden_image.jpg")
        do {
            guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(
                destination, scaled,
                [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            return target
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}

/// Pre-rendered opaque blurred covers for hidden media, cached separately from `BubbleImageCache`.
enum SpoilerCoverCache {
    private static let maxPixelSize: CGFloat = 64
    private static let blurSigma: CGFloat = 6

    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private final class Box {
        let image: ChatThumbnailImage
        init(_ image: ChatThumbnailImage) { self.image = image }
    }
    private nonisolated static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func cached(_ path: String) -> ChatThumbnailImage? {
        cache.object(forKey: path as NSString)?.image
    }

    static func remove(_ path: String) {
        cache.removeObject(forKey: path as NSString)
    }

    @concurrent static func load(_ path: String, isVideo: Bool) async -> ChatThumbnailImage? {
        if let hit = cached(path) { return hit }
        let raw: CGImage?
        if isVideo {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            raw = try? await generator.image(at: .zero).image
        } else {
            raw = thumbnail(path)
        }
        guard let raw, let blurred = blur(raw) else { return nil }
        let wrapped = BubbleImageCache.wrap(blurred, for: path)
        cache.setObject(Box(wrapped), forKey: path as NSString, cost: blurred.bytesPerRow * blurred.height)
        return wrapped
    }

    /// Downscales to at most 64 px if needed, clamps edges so corners stay opaque, and applies a sigma-6 Gaussian blur.
    nonisolated static func blur(_ cgImage: CGImage) -> CGImage? {
        var input = CIImage(cgImage: cgImage)
        let longest = max(input.extent.width, input.extent.height)
        if longest > maxPixelSize, longest > 0 {
            let scale = maxPixelSize / longest
            input = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let extent = input.extent.integral
        guard !extent.isEmpty else { return nil }
        let blurred =
            input
            .clampedToExtent()
            .applyingGaussianBlur(sigma: blurSigma)
            .cropped(to: extent)
        return ciContext.createCGImage(blurred, from: extent)
    }

    private static func thumbnail(_ path: String) -> CGImage? {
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
                kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
            ] as CFDictionary)
    }
}
