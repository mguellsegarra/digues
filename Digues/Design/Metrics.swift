import SwiftUI

/// Design-system spatial constants derived from the UI spec.
public enum DiguesMetrics {
    /// Returns the point thickness of one physical display pixel (`1 / displayScale`).
    public static func hairline(for displayScale: CGFloat) -> CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    public enum Navigation {
        public static let barHeight: CGFloat = 44
        public static let horizontalInset: CGFloat = 16
        public static let capsuleHeight: CGFloat = 44
        public static let capsuleCornerRadius: CGFloat = 22
        public static let interCapsuleSpacing: CGFloat = 12
        public static let edgeEffectDepth: CGFloat = 24
        public static let tapDriftMinimum: CGFloat = 10
    }

    public enum TabBar {
        public static let height: CGFloat = 62
        public static let cornerRadius: CGFloat = 31
        public static let itemHeight: CGFloat = 54
        public static let innerVerticalInset: CGFloat = 4
        public static let sideMargin: CGFloat = 21
        public static let bottomMarginMin: CGFloat = 21
        public static let iconCanvasSize: CGFloat = 48
    }

    public enum ChatList {
        public static let rowHeight: CGFloat = 76
        public static let topContentInset: CGFloat = 8
        public static let avatarSize: CGFloat = 60
        public static let avatarLeadingInset: CGFloat = 16
        public static let avatarTextGap: CGFloat = 8
        public static let textLeadingInset: CGFloat = 84
        public static let trailingInset: CGFloat = 16
        public static let separatorLeadingInset: CGFloat = 86
        public static let separatorTrailingInset: CGFloat = 16
        public static let previewLineSpacing: CGFloat = 0.2
        public static let unreadBadgeHeight: CGFloat = 20
        public static let unreadBadgeHorizontalPadding: CGFloat = 5
        public static let trailingFirstBadgeGap: CGFloat = 5
        public static let trailingBadgeGap: CGFloat = 4
        public static let onlineDotOuterSize: CGFloat = 14
        public static let onlineDotRingWidth: CGFloat = 2
    }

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
        public static let textHorizontalInset: CGFloat = 11
        public static let regularTextHorizontalInset: CGFloat = 10
        public static let timestampInlineGap: CGFloat = 5
        public static let timestampItemSpacing: CGFloat = 3
        public static let groupAvatarSize: CGFloat = 34
        public static let groupAvatarLeadingInset: CGFloat = 4
        public static let groupAvatarColumnWidth = groupAvatarLeadingInset + groupAvatarSize
        public static let mediaInset: CGFloat = 2
        public static let mediaOuterRadius: CGFloat = 15
        public static let mediaInnerRadius: CGFloat = 7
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

    public enum Pills {
        public static let dateRowHeight: CGFloat = 34
        public static let datePillHeight: CGFloat = 22
        public static let datePillHorizontalPadding: CGFloat = 6
        public static let servicePillHorizontalPadding: CGFloat = 7
        /// Each service line is 22pt tall, its 13pt text centred.
        public static let servicePillVerticalPadding = (22 - UIFont.systemFont(ofSize: 13).lineHeight) / 2
        public static let unreadBannerHeight: CGFloat = 25
        public static let unreadBannerTopMargin: CGFloat = 6
        public static let unreadBannerBottomMargin: CGFloat = 5
    }

    public enum Composer {
        public static let rowHeight: CGFloat = 40
        public static let buttonSize: CGFloat = 40
        public static let pillCornerRadius: CGFloat = 20
        public static let horizontalEdgeInset: CGFloat = 8
        public static let elementGap: CGFloat = 6
        public static let actionBarSideInset: CGFloat = 16
        public static let actionBarButtonHeight: CGFloat = 44
        public static let readOnlyBarHeight: CGFloat = 40
    }

    public enum List {
        public static let insetGroupedMargin: CGFloat = 16
        public static let insetGroupedCardRadius: CGFloat = 26
        public static let rowMinHeight: CGFloat = 44
        public static let settingsIconSize: CGFloat = 30
        public static let settingsIconRadius: CGFloat = 8
        public static let contactAvatarSize: CGFloat = 40
        public static let contactTextLeadingInset: CGFloat = 65
        public static let verifiedBadgeSize: CGFloat = 16
    }

    public enum Onboarding {
        public static let cardRadius: CGFloat = 26
        public static let primaryButtonHeight: CGFloat = 50
        public static let primaryButtonRadius: CGFloat = 14
        public static let horizontalPadding: CGFloat = 16
    }
}

// MARK: - Hairline Environment & View

public extension EnvironmentValues {
    /// Exact 1-physical-pixel thickness derived from `displayScale`.
    var hairline: CGFloat {
        DiguesMetrics.hairline(for: displayScale)
    }
}

/// A crisp 1-physical-pixel divider aligned to the active `displayScale`.
public struct DiguesHairline: View {
    public enum Axis: Sendable, Hashable {
        case horizontal
        case vertical
    }

    @Environment(\.hairline) private var hairline
    @Environment(\.diguesTheme) private var theme

    private let axis: Axis
    private let color: Color?

    public init(axis: Axis = .horizontal, color: Color? = nil) {
        self.axis = axis
        self.color = color
    }

    public var body: some View {
        let resolvedColor = color ?? theme.list.separator
        switch axis {
        case .horizontal:
            resolvedColor
                .frame(height: hairline)
                .frame(maxWidth: .infinity)
        case .vertical:
            resolvedColor
                .frame(width: hairline)
                .frame(maxHeight: .infinity)
        }
    }
}
