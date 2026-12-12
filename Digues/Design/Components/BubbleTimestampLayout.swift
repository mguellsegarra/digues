import CoreText
import SwiftUI
import UIKit

// MARK: - Layout Value Key

private struct BubbleTimestampTextDescriptor: Equatable, Sendable {
    let text: String
    let fontSize: CGFloat
}

/// Formatted text for the inline date: the last paragraph as drawn, and whether blocks sit above it. With `last`
/// nil a quote or code block ends the message and the date goes under it.
public struct BubbleTextMeasure: Equatable, @unchecked Sendable {
    let last: NSAttributedString?
    let blocksAbove: Bool
}

private struct BubbleTimestampTextKey: LayoutValueKey {
    static let defaultValue: BubbleTimestampTextDescriptor? = nil
}

public extension View {
    /// Supplies the plain text and point size to `BubbleTimestampLayout` so multi-line messages
    /// measure the exact last-line width and place time + checkmarks inline when space remains.
    func bubbleTimestampText(
        _ text: String,
        fontSize: CGFloat = DiguesTypography.defaultBaseSize
    ) -> some View {
        layoutValue(
            key: BubbleTimestampTextKey.self,
            value: BubbleTimestampTextDescriptor(text: text, fontSize: fontSize)
        )
    }
}

// MARK: - BubbleTimestampLayout

/// Custom SwiftUI `Layout` that places a bubble's timestamp + checkmarks inline after the last line
/// of message text when space remains, or wraps them onto a tight bottom-right line otherwise.
///
/// Expects two subviews: `[0]` message text content, `[1]` timestamp/status metadata view.
public struct BubbleTimestampLayout: Layout, Sendable {
    public let text: String?
    public let measure: BubbleTextMeasure?
    public let fontSize: CGFloat
    public let inlineGap: CGFloat
    public let wrappedSpacing: CGFloat
    public let baselineOffset: CGFloat
    /// A photo or a wider sibling can establish the width before the footer is placed.
    public let fillsWidth: Bool

    public init(
        text: String? = nil,
        measure: BubbleTextMeasure? = nil,
        fontSize: CGFloat = DiguesTypography.defaultBaseSize,
        inlineGap: CGFloat = DiguesMetrics.Bubble.timestampInlineGap,
        wrappedSpacing: CGFloat = 0,
        baselineOffset: CGFloat = 1,
        fillsWidth: Bool = false
    ) {
        self.text = text
        self.measure = measure
        self.fontSize = fontSize
        self.inlineGap = inlineGap
        self.wrappedSpacing = wrappedSpacing
        self.baselineOffset = baselineOffset
        self.fillsWidth = fillsWidth
    }

    public struct Cache {
        fileprivate var descriptor: BubbleTimestampTextDescriptor?
        fileprivate var measure: BubbleTextMeasure?
        fileprivate var blocksAbove = false
        fileprivate var endsWithBlock = false
        fileprivate var framesetter: CTFramesetter?
        fileprivate var singleLineHeight: CGFloat = 0
        fileprivate var endsWithNewline: Bool = false
    }

    public func makeCache(subviews: Subviews) -> Cache {
        var cache = Cache()
        updateCache(&cache, subviews: subviews)
        return cache
    }

    public func updateCache(_ cache: inout Cache, subviews: Subviews) {
        if let measure {
            guard cache.measure != measure else { return }
            cache.measure = measure
            cache.descriptor = nil
            cache.blocksAbove = measure.blocksAbove
            cache.endsWithBlock = measure.last == nil
            cache.singleLineHeight = UIFont.systemFont(ofSize: fontSize).lineHeight
            cache.endsWithNewline = measure.last?.string.hasSuffix("\n") ?? false
            cache.framesetter = measure.last.map { CTFramesetterCreateWithAttributedString($0) }
            return
        }
        cache.measure = nil
        cache.blocksAbove = false
        cache.endsWithBlock = false

        let resolvedDescriptor: BubbleTimestampTextDescriptor?
        if let text {
            resolvedDescriptor = BubbleTimestampTextDescriptor(text: text, fontSize: fontSize)
        } else if let first = subviews.first {
            resolvedDescriptor = first[BubbleTimestampTextKey.self]
        } else {
            resolvedDescriptor = nil
        }

        guard cache.descriptor != resolvedDescriptor else { return }
        cache.descriptor = resolvedDescriptor

        if let descriptor = resolvedDescriptor, !descriptor.text.isEmpty {
            let trimmed = descriptor.text.replacingOccurrences(of: "\r\n", with: "\n")
            let uiFont = UIFont.systemFont(ofSize: descriptor.fontSize, weight: .regular)
            cache.endsWithNewline = trimmed.hasSuffix("\n")
            cache.singleLineHeight = uiFont.lineHeight
            let attributes: [NSAttributedString.Key: Any] = [.font: uiFont]
            let attributed = NSAttributedString(string: trimmed, attributes: attributes)
            cache.framesetter = CTFramesetterCreateWithAttributedString(attributed)
        } else {
            cache.endsWithNewline = false
            cache.singleLineHeight = 0
            cache.framesetter = nil
        }
    }

    public func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        if subviews.count == 1 {
            return subviews[0].sizeThatFits(proposal)
        }

        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let textSize = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let metaSize = subviews[1].sizeThatFits(.unspecified)
        let decision = resolvePlacement(
            textSize: textSize,
            metaSize: metaSize,
            maxWidth: maxWidth,
            cache: cache
        )

        let columnWidth = fillsWidth && maxWidth.isFinite ? proposal.width : nil
        if decision.fitsInline {
            let width: CGFloat
            if decision.isMultiLine {
                width = min(maxWidth, max(textSize.width, decision.lastLineWidth + inlineGap + metaSize.width))
            } else {
                width = min(maxWidth, textSize.width + inlineGap + metaSize.width)
            }
            let height = max(textSize.height, metaSize.height)
            return CGSize(width: columnWidth ?? width, height: height)
        } else {
            let width = min(maxWidth, max(textSize.width, metaSize.width))
            let height = textSize.height + wrappedSpacing + metaSize.height
            return CGSize(width: columnWidth ?? width, height: height)
        }
    }

    public func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) {
        guard !subviews.isEmpty else { return }
        if subviews.count == 1 {
            subviews[0].place(
                at: bounds.origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
            )
            return
        }

        let textSize = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        let metaSize = subviews[1].sizeThatFits(.unspecified)

        subviews[0].place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: textSize.height)
        )

        let metaX = bounds.maxX - metaSize.width
        // Inline, the date ends `baselineOffset` under the text; wrapped, it starts that far under it and runs
        // into the bubble's bottom inset by the same amount.
        let metaY = bounds.maxY - metaSize.height + baselineOffset

        subviews[1].place(
            at: CGPoint(x: metaX, y: metaY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: metaSize.width, height: metaSize.height)
        )
    }

    private struct PlacementDecision {
        let fitsInline: Bool
        let isMultiLine: Bool
        let lastLineWidth: CGFloat
    }

    private func resolvePlacement(
        textSize: CGSize,
        metaSize: CGSize,
        maxWidth: CGFloat,
        cache: Cache
    ) -> PlacementDecision {
        guard maxWidth.isFinite, maxWidth > 0 else {
            return PlacementDecision(fitsInline: true, isMultiLine: false, lastLineWidth: textSize.width)
        }
        // Subtracting the bubble insets can put the placement width a fraction of a pixel below
        // the very same width we returned during measurement.
        let available = maxWidth + 0.0001

        if cache.endsWithBlock {
            return PlacementDecision(fitsInline: false, isMultiLine: true, lastLineWidth: 0)
        }

        if let framesetter = cache.framesetter,
            cache.singleLineHeight > 0,
            cache.blocksAbove || textSize.height >= cache.singleLineHeight * 1.4
        {
            if cache.endsWithNewline {
                return PlacementDecision(
                    fitsInline: metaSize.width <= available,
                    isMultiLine: true,
                    lastLineWidth: 0
                )
            }

            let measureWidth = max(1, max(maxWidth, ceil(textSize.width) + 1))
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: measureWidth, height: 100_000), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
            let lines = CTFrameGetLines(frame) as? [CTLine] ?? []

            if lines.count > 1 || cache.blocksAbove, let lastLine = lines.last {
                let rawWidth = CGFloat(CTLineGetTypographicBounds(lastLine, nil, nil, nil))
                let trailingWhitespace = CGFloat(CTLineGetTrailingWhitespaceWidth(lastLine))
                let lastWidth = min(textSize.width, max(0, rawWidth - trailingWhitespace))
                let fits = lastWidth + inlineGap + metaSize.width <= available
                return PlacementDecision(fitsInline: fits, isMultiLine: true, lastLineWidth: lastWidth)
            }
        }

        let fits = textSize.width + inlineGap + metaSize.width <= available
        return PlacementDecision(fitsInline: fits, isMultiLine: false, lastLineWidth: textSize.width)
    }
}

// MARK: - BubbleTimestampView

/// Standard bottom-right metadata cluster (`edited`, time, optional unencrypted icon, outgoing checkmarks).
public struct BubbleTimestampView: View {
    @Environment(\.diguesTheme) private var theme

    private let timeText: String
    private let isOutgoing: Bool
    private let isEdited: Bool
    private let status: MessageDeliveryStatus?
    private let isUnencrypted: Bool
    private let isCleaned: Bool
    private let isSaved: Bool
    private let baseFontSize: CGFloat

    public init(
        timeText: String,
        isOutgoing: Bool,
        isEdited: Bool = false,
        status: MessageDeliveryStatus? = nil,
        isUnencrypted: Bool = false,
        isCleaned: Bool = false,
        isSaved: Bool = false,
        baseFontSize: CGFloat = DiguesTypography.defaultBaseSize
    ) {
        self.timeText = timeText
        self.isOutgoing = isOutgoing
        self.isEdited = isEdited
        self.status = status
        self.isUnencrypted = isUnencrypted
        self.isCleaned = isCleaned
        self.isSaved = isSaved
        self.baseFontSize = baseFontSize
    }

    public init(
        date: Date,
        isOutgoing: Bool,
        isEdited: Bool = false,
        status: MessageDeliveryStatus? = nil,
        isUnencrypted: Bool = false,
        isCleaned: Bool = false,
        isSaved: Bool = false,
        baseFontSize: CGFloat = DiguesTypography.defaultBaseSize
    ) {
        self.init(
            timeText: Self.formatTime(date),
            isOutgoing: isOutgoing,
            isEdited: isEdited,
            status: status,
            isUnencrypted: isUnencrypted,
            isCleaned: isCleaned,
            isSaved: isSaved,
            baseFontSize: baseFontSize
        )
    }

    public var body: some View {
        HStack(spacing: DiguesMetrics.Bubble.timestampItemSpacing) {
            if isUnencrypted {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.bubbles.unencryptedWarning)
                    .accessibilityLabel("Unencrypted")
            }

            if isEdited {
                Text("edited")
                    .font(DiguesTypography.bubbleTimestamp(base: baseFontSize))
                    .foregroundStyle(secondaryColor)
            }

            if isCleaned {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                    .accessibilityLabel("Tracking removed")
            }

            if isSaved {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                    .accessibilityLabel("Saved message")
            }

            Text(timeText)
                .font(DiguesTypography.bubbleTimestamp(base: baseFontSize))
                .foregroundStyle(secondaryColor)

            if isOutgoing, let status {
                CheckmarksView(status: status, context: .bubble, size: DiguesTypography.bubbleTimestampSize(base: baseFontSize))
            }
        }
        .fixedSize()
    }

    private var secondaryColor: Color {
        isOutgoing ? theme.bubbles.outgoingSecondaryText : theme.bubbles.incomingSecondaryText
    }

    public static func formatTime(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - MediaTimestampPill

/// Translucent dark capsule timestamp overlay for photos, videos, albums, and stickers (spec §3.4).
public struct MediaTimestampPill: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    private let timeText: String
    private let isEdited: Bool
    private let status: MessageDeliveryStatus?
    private let isUnencrypted: Bool
    private let isSaved: Bool
    private let isBlurred: Bool

    public init(
        timeText: String,
        isEdited: Bool = false,
        status: MessageDeliveryStatus? = nil,
        isUnencrypted: Bool = false,
        isSaved: Bool = false,
        isBlurred: Bool = false
    ) {
        self.timeText = timeText
        self.isEdited = isEdited
        self.status = status
        self.isUnencrypted = isUnencrypted
        self.isSaved = isSaved
        self.isBlurred = isBlurred
    }

    public init(
        date: Date,
        isEdited: Bool = false,
        status: MessageDeliveryStatus? = nil,
        isUnencrypted: Bool = false,
        isSaved: Bool = false,
        isBlurred: Bool = false
    ) {
        self.init(
            timeText: BubbleTimestampView.formatTime(date),
            isEdited: isEdited,
            status: status,
            isUnencrypted: isUnencrypted,
            isSaved: isSaved,
            isBlurred: isBlurred
        )
    }

    public var body: some View {
        HStack(spacing: DiguesMetrics.Bubble.timestampItemSpacing) {
            if isUnencrypted {
                Image(systemName: "lock.open.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.bubbles.unencryptedWarning)
            }

            if isEdited {
                Text("edited")
                    .font(DiguesTypography.bubbleTimestamp())
                    .foregroundStyle(theme.bubbles.mediaOverlayPillText)
            }

            if isSaved {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.bubbles.mediaOverlayPillText)
                    .accessibilityLabel("Saved message")
            }

            Text(timeText)
                .font(DiguesTypography.bubbleTimestamp())
                .foregroundStyle(theme.bubbles.mediaOverlayPillText)

            if let status {
                CheckmarksView(status: status, context: .mediaOverlay)
            }
        }
        // The pill has a fixed height over the media, so its text keeps the default size.
        .dynamicTypeSize(.large)
        .padding(.horizontal, DiguesMetrics.Bubble.mediaOverlayPillHorizontalInset)
        // The text sits 3pt minus a pixel from the top rather than centred.
        .padding(.top, 3 - hairline)
        .frame(height: DiguesMetrics.Bubble.mediaOverlayPillHeight, alignment: .top)
        .background {
            if isBlurred {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(theme.bubbles.mediaOverlayPillBackground))
            } else {
                Capsule()
                    .fill(theme.bubbles.mediaOverlayPillBackground)
            }
        }
        .fixedSize()
    }
}

public extension View {
    /// Overlays a `MediaTimestampPill` inset `6pt` from the bottom-trailing corner of media content.
    func mediaTimestampOverlay(
        timeText: String,
        isEdited: Bool = false,
        status: MessageDeliveryStatus? = nil,
        isUnencrypted: Bool = false,
        isSaved: Bool = false,
        isBlurred: Bool = false
    ) -> some View {
        overlay(alignment: .bottomTrailing) {
            MediaTimestampPill(
                timeText: timeText,
                isEdited: isEdited,
                status: status,
                isUnencrypted: isUnencrypted,
                isSaved: isSaved,
                isBlurred: isBlurred
            )
            .padding(DiguesMetrics.Bubble.mediaOverlayPillInset)
        }
    }

    /// Overlays a `MediaTimestampPill` formatted from a `Date`, inset `6pt` from bottom-trailing.
    func mediaTimestampOverlay(
        date: Date,
        isEdited: Bool = false,
        status: MessageDeliveryStatus? = nil,
        isUnencrypted: Bool = false,
        isSaved: Bool = false,
        isBlurred: Bool = false
    ) -> some View {
        mediaTimestampOverlay(
            timeText: BubbleTimestampView.formatTime(date),
            isEdited: isEdited,
            status: status,
            isUnencrypted: isUnencrypted,
            isSaved: isSaved,
            isBlurred: isBlurred
        )
    }
}

// MARK: - Previews

private struct BubbleTimestampPreviewContent: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    var body: some View {
        ZStack {
            ChatWallpaperView()

            VStack(alignment: .trailing, spacing: 10) {
                sampleMessage(
                    "Short inline!",
                    direction: .outgoing,
                    time: "18:40",
                    status: .read
                )

                sampleMessage(
                    "This multi-line message has a short last line so the timestamp stays inline.",
                    direction: .incoming,
                    time: "18:41",
                    status: nil
                )

                sampleMessage(
                    "When the final line fills nearly all available horizontal width it wraps cleanly",
                    direction: .outgoing,
                    time: "18:42",
                    isEdited: true,
                    status: .delivered
                )

                RoundedRectangle(cornerRadius: DiguesMetrics.Bubble.mediaOuterRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x3C7A89), Color(hex: 0x16262E)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 220, height: 130)
                    .mediaTimestampOverlay(timeText: "18:45", status: .read, isBlurred: true)
            }
            .frame(maxWidth: 280, alignment: .trailing)
            .padding(16)
        }
    }

    private func sampleMessage(
        _ text: String,
        direction: BubbleDirection,
        time: String,
        isEdited: Bool = false,
        status: MessageDeliveryStatus?
    ) -> some View {
        BubbleTimestampLayout(text: text) {
            Text(text)
                .font(DiguesTypography.messageBody())
                .foregroundStyle(direction == .outgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)

            BubbleTimestampView(
                timeText: time,
                isOutgoing: direction == .outgoing,
                isEdited: isEdited,
                status: status
            )
        }
        .padding(direction.textContentInsets(hairline: hairline))
        .background(BubbleBackground(direction: direction, position: .standalone))
    }
}

#Preview("Light") {
    BubbleTimestampPreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    BubbleTimestampPreviewContent()
        .preferredColorScheme(.dark)
}
