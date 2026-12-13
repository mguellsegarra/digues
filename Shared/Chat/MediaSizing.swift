import Chatmail
import Foundation

/// Photo, video, sticker and album sizing.
enum MediaSizing {
    static let maxSize = CGSize(width: 300, height: 380)
    static let minSize = CGSize(width: 170, height: 74)
    static let videoMaxHorizontalHeight: CGFloat = 250
    static let videoMaxVerticalHeight: CGFloat = 360
    static let stickerMaxSide: CGFloat = 184

    static func albumTiles(for messages: [ChatMessage], maxWidth: CGFloat) -> [MosaicLayout.Tile] {
        let side = min(maxSize.width, maxWidth)
        return MosaicLayout.tiles(for: messages.map(dimensions), maxSize: CGSize(width: side, height: side), spacing: 2)
    }

    /// The picture's pixel size, read the way a single media bubble reads it; unknown reads square.
    private static func dimensions(_ message: ChatMessage) -> CGSize {
        let dims = CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight)
        if dims.width > 0, dims.height > 0 { return dims }
        if message.viewType != "Video", let file = message.file, let pixels = BubbleImageCache.pixelSize(file) {
            return pixels
        }
        return CGSize(width: 1, height: 1)
    }

    /// Aspect-fits `dimensions` into the caps (limiting portrait and square height to `maxWidth`),
    /// then grows to the minimum size (the picture is cropped to fill).
    static func size(for dimensions: CGSize, isVideo: Bool, maxWidth: CGFloat) -> CGSize {
        let dims = dimensions.width > 0 && dimensions.height > 0 ? dimensions : CGSize(width: 300, height: 200)
        let aspect = dims.width / dims.height
        let maxW = min(maxSize.width, maxWidth)
        let maxH = isVideo ? (aspect > 1 ? videoMaxHorizontalHeight : videoMaxVerticalHeight) : maxSize.height
        // Cap the initial portrait/square fit height at maxWidth; narrow portraits still grow to minSize.width.
        let fitH = aspect > 1 ? maxH : min(maxH, maxWidth)
        let width = min(maxW, max(minSize.width, (fitH * aspect).rounded()))
        let height = min(maxH, max(minSize.height, width / aspect))
        return CGSize(width: width, height: height.rounded())
    }

    static func stickerSize(for dimensions: CGSize) -> CGSize {
        guard dimensions.width > 0, dimensions.height > 0 else { return CGSize(width: stickerMaxSide, height: stickerMaxSide) }
        let scale = min(stickerMaxSide / dimensions.width, stickerMaxSide / dimensions.height)
        return CGSize(width: (dimensions.width * scale).rounded(), height: (dimensions.height * scale).rounded())
    }
}

enum BubbleFormat {
    static func fileSize(_ bytes: Int64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Duration string: m:ss, h:mm:ss past an hour.
    /// "m:ss", or "h:mm:ss" from an hour; negative or non-finite input reads "0:00".
    static func duration(seconds: Double) -> String {
        duration(seconds: Int(exactly: min(max(0, seconds.isFinite ? seconds.rounded(.down) : 0), 1e9)) ?? 0)
    }

    static func duration(seconds: Int) -> String {
        let h = seconds / 3600, m = seconds / 60 % 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Reaction count in the locale's compact notation: 1234 -> "1.2K" ("1,2 k" in Catalan). Truncates, so the count never reads higher than it is.
    static func compactCount(_ count: Int, locale: Locale = .current) -> String {
        count.formatted(
            .number.notation(.compactName).precision(.fractionLength(0...1)).rounded(rule: .down).locale(locale))
    }
}
