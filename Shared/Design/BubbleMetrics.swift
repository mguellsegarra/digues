import Foundation

public enum DiguesMetrics {
    public enum Bubble {
        public static let mainRadius: CGFloat = 16
        public static let auxiliaryRadius: CGFloat = 8
        public static let mergeCornerThreshold: CGFloat = 10
        public static let tailProtrusion: CGFloat = 6
        public static let edgeInset: CGFloat = 3
        public static let backgroundInset: CGFloat = 1
        public static let compactWidthBreakpoint: CGFloat = 500
        public static let compactMaxWidthReduction: CGFloat = 36
        public static let compactWideWidthRatio: CGFloat = 0.85
        public static let regularMaxWidthRatio: CGFloat = 0.65
        public static let minWidth: CGFloat = 40
        public static let minHeight: CGFloat = 35
        /// Extra space at each end of a cluster, in addition to one display pixel.
        public static let clusterEndInset: CGFloat = 2
        public static let mergeTimeWindow: TimeInterval = 600
        public static let textTopInset: CGFloat = 6
        public static let textBottomInset: CGFloat = 6
        public static let textHorizontalInset: CGFloat = 12
        public static let regularTextHorizontalInset: CGFloat = 10
        public static let timestampInlineGap: CGFloat = 5
        public static let timestampItemSpacing: CGFloat = 3
        public static let groupAvatarSize: CGFloat = 28
        public static let groupAvatarLeadingInset: CGFloat = 0
        public static let groupAvatarTrailingGap: CGFloat = 8
        public static let groupAvatarColumnWidth = groupAvatarLeadingInset + groupAvatarSize + groupAvatarTrailingGap
        public static let mediaInset: CGFloat = 1
        public static let mediaOuterRadius: CGFloat = 15
        public static let mediaOverlayPillHeight: CGFloat = 17
        public static let mediaOverlayPillHorizontalInset: CGFloat = 7
        public static let mediaOverlayPillInset: CGFloat = 6
        public static let strokeExtraWidth: CGFloat = 0.25

        /// Maximum bubble width for a given chat container width.
        public static func maxWidth(for containerWidth: CGFloat, isRegular: Bool = false) -> CGFloat {
            let clampedWidth = max(containerWidth, minWidth)
            let available: CGFloat
            if clampedWidth <= compactWidthBreakpoint {
                available = clampedWidth - compactMaxWidthReduction
            } else {
                available = (clampedWidth * (isRegular ? regularMaxWidthRatio : compactWideWidthRatio)).rounded(.down)
            }
            return max(minWidth, available - 3 * edgeInset)
        }
    }
}
