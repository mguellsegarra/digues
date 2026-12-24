import AVFoundation
import Chatmail
import CoreGraphics
import Foundation
import ImageIO
import Synchronization

/// Miniature media thumbnail shown before a chat list row's preview text (photo, video, GIF, or image file).
struct ChatListMediaPreview: Equatable, Sendable {
    let file: String
    let isVideo: Bool
    /// True for real videos (shows a centered mini play icon); false for photos, GIFs, and image files.
    let showsPlayIcon: Bool
}

/// Small dedicated cache of 96px chat list thumbnails so chat list previews never evict full-size bubble images.
enum ChatListThumbnailCache {
    struct Entry: @unchecked Sendable {
        let file: String
        let image: CGImage
    }

    private static let maxPixelSize = 96

    // NSCache is thread-safe. 16 MB holds ~400+ 96px thumbnails without touching BubbleImageCache.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private final class Box {
        let entry: Entry
        init(_ entry: Entry) { self.entry = entry }
    }
    /// Paths that failed to decode or don't exist, so repeated list reloads don't retry them.
    private static let failedPaths = Mutex<Set<String>>([])

    static func cached(_ path: String) -> Entry? { cache.object(forKey: path as NSString)?.entry }
    static func hasFailed(_ path: String) -> Bool { failedPaths.withLock { $0.contains(path) } }

    /// `held` while it still shows `file`, else whatever is warm for `file`: never another file's picture.
    static func entry(_ held: Entry?, for file: String?) -> Entry? {
        guard let file else { return nil }
        return held?.file == file ? held : cached(file)
    }

    @concurrent static func load(_ path: String, isVideo: Bool) async -> Entry? {
        if let hit = cached(path) { return hit }
        if hasFailed(path) { return nil }
        guard FileManager.default.fileExists(atPath: path) else {
            failedPaths.withLock { _ = $0.insert(path) }
            return nil
        }
        let pixels: CGImage?
        if isVideo {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            pixels = try? await generator.image(at: .zero).image
        } else {
            pixels = still(path)
        }
        guard let pixels else {
            failedPaths.withLock { _ = $0.insert(path) }
            return nil
        }
        let entry = Entry(file: path, image: pixels)
        cache.setObject(Box(entry), forKey: path as NSString, cost: pixels.bytesPerRow * pixels.height)
        return entry
    }

    private static func still(_ path: String) -> CGImage? {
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
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ] as CFDictionary)
    }
}

/// Decides which chat list rows get a miniature media thumbnail and strips core's redundant media emoji/prefix.
enum ChatListMediaSummary {
    /// Core's visual media types that always carry a chat list thumbnail lookup.
    private static let visualTypes: Set<String> = ["Image", "Video", "Gif"]
    private static let rasterImageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp", "tif", "tiff",
    ]

    /// Whether core's list entry might need a `getMessages` lookup for a media thumbnail.
    nonisolated static func isCandidate(_ summaryText: String, lastMessageType: String? = nil) -> Bool {
        if let lastMessageType {
            if visualTypes.contains(lastMessageType) { return true }
            if lastMessageType == "File" { return summaryMentionsRasterImage(summaryText) }
            return false
        }
        return summaryText.contains("📷 ") || summaryText.contains("🎥 ")
            || summaryText.hasPrefix("GIF") || summaryText.contains(": GIF")
    }

    nonisolated private static func summaryMentionsRasterImage(_ summaryText: String) -> Bool {
        guard let marker = summaryText.range(of: "📎 ") else { return false }
        let afterMarker = summaryText[marker.upperBound...]
        let namePart = afterMarker.range(of: " \u{2013} ").map { afterMarker[..<$0.lowerBound] } ?? afterMarker
        let ext = URL(fileURLWithPath: String(namePart).trimmingCharacters(in: .whitespacesAndNewlines))
            .pathExtension.lowercased()
        return rasterImageExtensions.contains(ext)
    }

    /// True when the message is a media/file attachment whose bytes aren't on disk yet, so callers shouldn't cache nil.
    nonisolated static func isPendingDownload(_ message: ChatMessage) -> Bool {
        let isAttachment = ["Image", "Video", "Gif", "Sticker", "File"].contains(message.viewType)
        return isAttachment && (message.file == nil || (message.downloadState ?? "Done") != "Done")
    }

    /// Returns the cleaned preview text and thumbnail metadata, or nil when this row should stay text-only
    /// (stickers, audio/voice, plain files, undownloaded attachments, or reaction overlays).
    nonisolated static func preview(
        for message: ChatMessage, coreSummary: String, bundle: Bundle = .main
    ) -> (text: String, media: ChatListMediaPreview)? {
        guard !message.isSpoiler, let file = message.file, !file.isEmpty, (message.downloadState ?? "Done") == "Done" else {
            return nil
        }

        let media: ChatListMediaPreview
        let fallbackLabel: String
        switch message.viewType {
        case "Image":
            media = ChatListMediaPreview(file: file, isVideo: false, showsPlayIcon: false)
            fallbackLabel = String(localized: "Photo", bundle: bundle)
        case "Video":
            media = ChatListMediaPreview(file: file, isVideo: true, showsPlayIcon: true)
            fallbackLabel = String(localized: "Video", bundle: bundle)
        case "Gif":
            media = ChatListMediaPreview(file: file, isVideo: false, showsPlayIcon: false)
            fallbackLabel = String(localized: "GIF", bundle: bundle)
        case "File":
            guard !StickerSummary.isLottieFile(fileName: message.fileName, file: file, mime: message.fileMime),
                isPreviewableImageFile(fileMime: message.fileMime, fileName: message.fileName, file: file)
            else { return nil }
            media = ChatListMediaPreview(file: file, isVideo: false, showsPlayIcon: false)
            let name = message.fileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            fallbackLabel = name.isEmpty ? String(localized: "File", bundle: bundle) : name
        default:
            return nil
        }

        // Reaction overlays ("Alice reacted 👍 to …") reuse the last message's id; leave them untouched.
        let forwardedPrefix: String
        if message.isForwarded ?? false {
            guard let prefix = Self.forwardedPrefix(in: coreSummary, viewType: message.viewType) else { return nil }
            forwardedPrefix = prefix
        } else {
            guard matchesDirectSummary(coreSummary, viewType: message.viewType) else { return nil }
            forwardedPrefix = ""
        }

        let caption = message.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let body = caption.isEmpty ? fallbackLabel : caption
        return (forwardedPrefix + body, media)
    }

    /// True for raster image files sent as documents (excludes SVGs and non-image files).
    nonisolated static func isPreviewableImageFile(fileMime: String?, fileName: String?, file: String) -> Bool {
        if let mime = fileMime?.lowercased() {
            if mime == "image/svg+xml" { return false }
            if mime.hasPrefix("image/") { return true }
        }
        let ext = URL(fileURLWithPath: fileName ?? file).pathExtension.lowercased()
        return rasterImageExtensions.contains(ext)
    }

    nonisolated private static func matchesDirectSummary(_ summary: String, viewType: String) -> Bool {
        switch viewType {
        case "Image": summary.hasPrefix("📷 ")
        case "Video": summary.hasPrefix("🎥 ")
        case "Gif": summary == "GIF" || summary.hasPrefix("GIF ") || summary.hasPrefix("GIF\u{2013}")
        case "File": summary.hasPrefix("📎 ")
        default: false
        }
    }

    nonisolated private static func forwardedPrefix(in summary: String, viewType: String) -> String? {
        guard let separator = summary.range(of: ": ") else { return nil }
        let prefix = summary[..<separator.lowerBound]
        guard !prefix.isEmpty, !prefix.contains("\"") else { return nil }
        let remainder = String(summary[separator.upperBound...])
        guard matchesDirectSummary(remainder, viewType: viewType) else { return nil }
        return String(summary[..<separator.upperBound])
    }
}
