import AVFoundation
import Chatmail
import ImageIO
import SwiftUI
import UIKit

/// Reactions outside a bubble: overlapping 5pt onto the bottom inner corner with 4pt bottom breathing room.
/// Subviews: the bubble, then the chips.
struct OutsideReactionsLayout: Layout {
    var isOutgoing = false
    static let modernTopOverlap: CGFloat = -5
    static let modernBottomGap: CGFloat = 4
    static let modernEdgeInset: CGFloat = 8
    static let modernChipSpacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let bubble = subviews[0].sizeThatFits(proposal)
        guard subviews.count > 1 else { return bubble }
        let sizes = subviews.dropFirst().map { $0.sizeThatFits(.unspecified) }
        let packWidth = max(44, bubble.width - Self.modernEdgeInset * 2)
        let rows = Self.pack(sizes, width: packWidth).height
        let widestChip = sizes.map(\.width).max() ?? 0
        let totalWidth = max(bubble.width, widestChip + 2)
        let totalHeight = max(bubble.height, bubble.height + Self.modernTopOverlap + rows) + Self.modernBottomGap
        return CGSize(width: totalWidth, height: totalHeight)
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard guide == .bottom, subviews.count > 1 else { return nil }
        let bubble = subviews[0].sizeThatFits(proposal)
        return bounds.minY + bubble.height
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let bubble = subviews[0].sizeThatFits(proposal)
        let bubbleX = isOutgoing ? bounds.maxX - bubble.width : bounds.minX
        subviews[0].place(at: CGPoint(x: bubbleX, y: bounds.minY), proposal: ProposedViewSize(bubble))
        guard subviews.count > 1 else { return }
        let sizes = subviews.dropFirst().map { $0.sizeThatFits(.unspecified) }
        let packWidth = max(44, bubble.width - Self.modernEdgeInset * 2)
        let top = bounds.minY + bubble.height + Self.modernTopOverlap
        for (index, point) in Self.pack(sizes, width: packWidth).positions.enumerated() {
            let chipWidth = sizes[index].width
            // Bottom inner corner: leading edge for outgoing, trailing edge for incoming.
            let x: CGFloat =
                if isOutgoing {
                    min(bubbleX + bubble.width - chipWidth - 2, bubbleX + Self.modernEdgeInset + point.x)
                } else {
                    max(bubbleX + 2, bubbleX + bubble.width - Self.modernEdgeInset - point.x - chipWidth)
                }
            subviews[index + 1].place(at: CGPoint(x: x, y: top + point.y), proposal: .unspecified)
        }
    }

    /// Row positions from the leading edge of a span `width` wide, 2pt apart, and the rows' total height.
    static func pack(_ sizes: [CGSize], width: CGFloat) -> (positions: [CGPoint], height: CGFloat) {
        var positions: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + Self.modernChipSpacing
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + Self.modernChipSpacing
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
    /// Width rounding between measuring and placing must not push the date off a row it was measured on.
    static let fitSlack: CGFloat = 0.5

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
        if rowWidth + metaWidth > width + fitSlack {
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

typealias ChatThumbnailImage = UIImage

extension BubbleImageCache {
    static func wrap(_ pixels: CGImage, for path: String) -> ChatThumbnailImage { UIImage(cgImage: pixels) }

    static func still(_ path: String) -> CGImage? {
        UIImage.downsampled(contentsOfFile: path, maxPixelSize: 1280)?.cgImage
    }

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
}

private struct FillsColumnKey: LayoutValueKey {
    static let defaultValue = false
}

private struct StretchesColumnKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Inside `BubbleColumnLayout`: counts with its natural width, then stretches to the column (a reply block).
    func fillsBubbleColumn(_ fills: Bool = true) -> some View { layoutValue(key: FillsColumnKey.self, value: fills) }

    /// Inside `BubbleColumnLayout`: measured at the constrained width so wrapped text hugs its real lines,
    /// then placed at the full column width so inline timestamps right-align under wider headers.
    func stretchesBubbleColumn(_ stretches: Bool = true) -> some View {
        layoutValue(key: StretchesColumnKey.self, value: stretches)
    }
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
            let fills = subview[FillsColumnKey.self] || subview[StretchesColumnKey.self]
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
