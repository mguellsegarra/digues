import AVFoundation
import Chatmail
import ImageIO
import SwiftUI
import UIKit

/// What a message draws inside (or instead of) its bubble.
enum BubbleContentKind: Equatable {
    /// `emoji`: a text of 1 to 3 emoji, drawn large without a bubble.
    case text, media, sticker, file, voice, emoji, call

    /// The preference is read as rows are built: a chat isn't on screen while Settings changes it.
    init(_ message: ChatMessage, showsLargeEmoji: Bool = MediaPreferences.showsLargeEmoji) {
        switch message.viewType {
        case "Image", "Gif", "Video": self = .media
        case "Sticker": self = message.file == nil ? .text : .sticker
        case "Voice": self = .voice
        case "Call": self = .call
        case "File", "Audio", "Webxdc": self = .file
        default:
            // A reply, forward or reactions keep the bubble, which draws them.
            let plain = message.quote == nil && !(message.isForwarded ?? false) && (message.reactions?.reactions ?? []).isEmpty
            self = showsLargeEmoji && plain && message.file == nil && Self.isLargeEmoji(message.text) ? .emoji : .text
        }
    }

    static func isLargeEmoji(_ text: String) -> Bool {
        let characters = text.filter { !$0.isWhitespace }
        return (1...3).contains(characters.count)
            && characters.allSatisfy { character in
                guard let first = character.unicodeScalars.first else { return false }
                // Digits and # are emoji scalars too; they only count with a presentation selector or keycap.
                return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.count > 1)
            }
    }
}

/// Single photo/video sizing.
enum MediaSizing {
    static let maxSize = CGSize(width: 300, height: 380)
    static let minSize = CGSize(width: 170, height: 74)
    static let videoMaxHorizontalHeight: CGFloat = 250
    static let videoMaxVerticalHeight: CGFloat = 360
    static let stickerMaxSide: CGFloat = 184

    /// Aspect-fits `dimensions` into the caps, then grows to the minimum size (the picture is cropped to fill).
    static func size(for dimensions: CGSize, isVideo: Bool, maxWidth: CGFloat) -> CGSize {
        let dims = dimensions.width > 0 && dimensions.height > 0 ? dimensions : CGSize(width: 300, height: 200)
        var cap = CGSize(width: min(maxSize.width, maxWidth), height: maxSize.height)
        if isVideo { cap.height = dims.width > dims.height ? videoMaxHorizontalHeight : videoMaxVerticalHeight }
        let scale = min(cap.width / dims.width, cap.height / dims.height)
        let fitted = CGSize(width: (dims.width * scale).rounded(), height: (dims.height * scale).rounded())
        return CGSize(width: min(cap.width, max(minSize.width, fitted.width)), height: max(minSize.height, fitted.height))
    }

    static func stickerSize(for dimensions: CGSize) -> CGSize {
        guard dimensions.width > 0, dimensions.height > 0 else { return CGSize(width: stickerMaxSide, height: stickerMaxSide) }
        let scale = min(stickerMaxSide / dimensions.width, stickerMaxSide / dimensions.height)
        return CGSize(width: (dimensions.width * scale).rounded(), height: (dimensions.height * scale).rounded())
    }
}

extension ChatMessage {
    /// A captionless photo, GIF or video draws its reactions under the bubble instead of inside it.
    var reactionsOutsideBubble: Bool {
        BubbleContentKind(self) == .media && text.isEmpty && !(reactions?.reactions.isEmpty ?? true)
    }
}

extension BubbleMergePosition {
    /// Reactions under the bubble take the tail's place: the bottom corner on that side merges.
    var mergedBelow: BubbleMergePosition {
        switch self {
        case .standalone: .first
        case .last: .middle
        default: self
        }
    }
}

/// Reactions under a captionless media bubble: 4pt below it, rows starting 7pt in from the bubble's leading
/// edge (incoming, past the tail) or ending 7pt in from its trailing edge (outgoing, first chip rightmost), wrapped
/// at the bubble width - 5, with 4pt more under the last row. Subviews: the bubble, then the chips.
struct OutsideReactionsLayout: Layout {
    var isOutgoing = false
    static let gap: CGFloat = 4
    static let edgeInset: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let bubble = subviews[0].sizeThatFits(proposal)
        guard subviews.count > 1 else { return bubble }
        let rows = Self.pack(subviews.dropFirst().map { $0.sizeThatFits(.unspecified) }, width: bubble.width - 5).height
        return CGSize(width: bubble.width, height: bubble.height + Self.gap + rows + Self.gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let bubble = subviews[0].sizeThatFits(proposal)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bubble))
        guard subviews.count > 1 else { return }
        let sizes = subviews.dropFirst().map { $0.sizeThatFits(.unspecified) }
        let top = bounds.minY + bubble.height + Self.gap
        for (index, point) in Self.pack(sizes, width: bubble.width - 5).positions.enumerated() {
            let x =
                isOutgoing
                ? bounds.minX + bubble.width - Self.edgeInset - point.x - sizes[index].width
                : bounds.minX + Self.edgeInset + point.x
            subviews[index + 1].place(at: CGPoint(x: x, y: top + point.y), proposal: .unspecified)
        }
    }

    /// Row positions from the leading edge of a span `width` wide, 6pt apart, and the rows' total height.
    static func pack(_ sizes: [CGSize], width: CGFloat) -> (positions: [CGPoint], height: CGFloat) {
        var positions: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + ReactionFooterPacking.spacing
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + ReactionFooterPacking.spacing
            rowHeight = size.height
        }
        return (positions, sizes.isEmpty ? 0 : y + rowHeight)
    }
}

/// Reaction rows plus the date, packed together.
enum ReactionFooterPacking {
    static let spacing: CGFloat = 6
    static let leadingBleed: CGFloat = -1
    static let topInset: CGFloat = 3
    /// Gap the date keeps from the last reaction when they share a row (the date's leading inset).
    static let dateGap: CGFloat = 5

    struct Result: Equatable {
        var chips: [CGPoint]
        var meta: CGPoint
        var size: CGSize
    }

    /// `dateDrop` lowers the date only when it shares the last reaction row.
    static func pack(_ chips: [CGSize], meta: CGSize, width: CGFloat, dateDrop: CGFloat = 0) -> Result {
        var positions: [CGPoint] = []
        var x = leadingBleed, y = topInset
        var widest: CGFloat = 0, rowWidth: CGFloat = 0, rowHeight: CGFloat = 0
        for size in chips {
            if !positions.isEmpty, x + size.width > width {
                widest = max(widest, rowWidth)
                x = leadingBleed
                y += size.height + spacing
                rowWidth = 0
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowWidth += (rowWidth == 0 ? 0 : spacing) + size.width
            rowHeight = size.height
        }
        widest = max(widest, rowWidth)
        let packHeight = positions.isEmpty ? 0 : positions[positions.count - 1].y - topInset + rowHeight
        let metaWidth = meta.width + dateGap
        if rowWidth + metaWidth > width {
            // The date takes its own line under the last row.
            let height = topInset + packHeight + 1 + meta.height
            let w = max(widest, meta.width)
            return Result(
                chips: positions, meta: CGPoint(x: w - meta.width, y: topInset + packHeight + 3),
                size: CGSize(width: w, height: height))
        }
        let w = max(widest, rowWidth + metaWidth)
        return Result(
            chips: positions, meta: CGPoint(x: w - meta.width, y: topInset + packHeight - meta.height + dateDrop),
            size: CGSize(width: w, height: topInset + packHeight + 1))
    }
}

/// Subviews: optional leading text, the reaction chips, then the date view last. The text sits on top and the
/// reaction rows under it; the date is right-aligned to the final width.
struct ReactionFooterLayout: Layout {
    var hasText = false
    var fillsWidth = false
    var dateDrop: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .greatestFiniteMagnitude
        let text = textSize(subviews, width: proposal.width)
        let footer = pack(width: width, subviews: subviews).size
        let columnWidth = fillsWidth && width.isFinite ? proposal.width : nil
        return CGSize(width: columnWidth ?? max(text.width, footer.width), height: text.height + footer.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let text = textSize(subviews, width: bounds.width)
        if hasText { subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: text.height)) }
        let r = pack(width: bounds.width, subviews: subviews)
        let chipStart = hasText ? 1 : 0
        for (index, point) in r.chips.enumerated() {
            subviews[chipStart + index].place(
                at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + text.height + point.y), proposal: .unspecified)
        }
        let meta = subviews[subviews.count - 1]
        let metaSize = meta.sizeThatFits(.unspecified)
        meta.place(at: CGPoint(x: bounds.maxX - metaSize.width, y: bounds.minY + text.height + r.meta.y), proposal: .unspecified)
    }

    private func textSize(_ subviews: Subviews, width: CGFloat?) -> CGSize {
        hasText ? subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)) : .zero
    }

    private func pack(width: CGFloat, subviews: Subviews) -> ReactionFooterPacking.Result {
        guard let last = subviews.last else { return .init(chips: [], meta: .zero, size: .zero) }
        let chips = subviews.dropFirst(hasText ? 1 : 0).dropLast().map { $0.sizeThatFits(.unspecified) }
        return ReactionFooterPacking.pack(chips, meta: last.sizeThatFits(.unspecified), width: width, dateDrop: dateDrop)
    }
}

extension Color {
    /// Core colours come as "#rrggbb".
    init?(coreHex: String?) {
        guard let coreHex, let value = UInt32(coreHex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else {
            return nil
        }
        self.init(hex: value)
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

/// Decoded pictures and video first frames, cached by file path.
enum BubbleImageCache {
    struct Entry: @unchecked Sendable {
        let file: String
        let image: UIImage
        let durationSeconds: Int?
    }

    // NSCache is thread-safe.
    nonisolated(unsafe) private static let cache = NSCache<NSString, Box>()
    private final class Box { let entry: Entry; init(_ entry: Entry) { self.entry = entry } }

    static func cached(_ path: String) -> Entry? { cache.object(forKey: path as NSString)?.entry }

    nonisolated(unsafe) private static let sizes = NSCache<NSString, NSValue>()

    /// Oriented pixel size from the image header, without decoding, so a picture whose dimensions core doesn't
    /// report yet is measured at its final size on the first layout pass (the history caches row heights).
    static func pixelSize(_ path: String) -> CGSize? {
        if let hit = sizes.object(forKey: path as NSString) { return hit.cgSizeValue }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? CGFloat, let h = props[kCGImagePropertyPixelHeight] as? CGFloat
        else { return nil }
        // EXIF orientations 5-8 are rotated by 90 degrees.
        let rotated = ((props[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
        let size = rotated ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        sizes.setObject(NSValue(cgSize: size), forKey: path as NSString)
        return size
    }

    /// `held` while it still shows `file`, else whatever is warm for `file`: never another file's picture.
    static func entry(_ held: Entry?, for file: String?) -> Entry? {
        guard let file else { return nil }
        return held?.file == file ? held : cached(file)
    }

    static func load(_ path: String, isVideo: Bool) async -> Entry? {
        if let hit = cached(path) { return hit }
        let entry: Entry?
        if isVideo {
            entry = await videoFrame(path)
        } else {
            entry = await Task.detached(priority: .userInitiated) {
                UIImage.downsampled(contentsOfFile: path, maxPixelSize: 1280).map {
                    Entry(file: path, image: $0, durationSeconds: nil)
                }
            }.value
        }
        if let entry { cache.setObject(Box(entry), forKey: path as NSString) }
        return entry
    }

    private static func videoFrame(_ path: String) async -> Entry? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 900, height: 900)
        guard let frame = try? await generator.image(at: .zero).image else { return nil }
        let seconds = (try? await asset.load(.duration)).flatMap { wholeSeconds($0.seconds) }
        return Entry(file: path, image: UIImage(cgImage: frame), durationSeconds: seconds)
    }

    /// nil for a duration a file can report but `Int` can't hold (indefinite, NaN, huge) or that is negative.
    static func wholeSeconds(_ seconds: Double) -> Int? {
        Int(exactly: seconds.rounded()).flatMap { $0 >= 0 ? $0 : nil }
    }
}

private struct FillsColumnKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Inside `BubbleColumnLayout`: counts with its natural width, then stretches to the column (a reply block).
    func fillsBubbleColumn(_ fills: Bool = true) -> some View { layoutValue(key: FillsColumnKey.self, value: fills) }
}

/// Leading-aligned VStack whose width comes from its content; `fillsBubbleColumn` children then take that width
/// instead of pushing the bubble to its maximum, so the reply block fills the bubble.
struct BubbleColumnLayout: Layout {
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = measure(proposal.width, subviews)
        let width = sizes.map(\.width).max() ?? 0
        let height = sizes.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for subview in subviews {
            let fills = subview[FillsColumnKey.self]
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subview.place(
                at: CGPoint(x: bounds.minX, y: y),
                proposal: ProposedViewSize(width: fills ? bounds.width : min(size.width, bounds.width), height: size.height))
            y += size.height + spacing
        }
    }

    private func measure(_ width: CGFloat?, _ subviews: Subviews) -> [CGSize] {
        subviews.map { subview in
            guard subview[FillsColumnKey.self] else { return subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            let ideal = subview.sizeThatFits(.unspecified)
            let w = min(ideal.width, width ?? .greatestFiniteMagnitude)
            return CGSize(width: w, height: subview.sizeThatFits(ProposedViewSize(width: w, height: nil)).height)
        }
    }
}
