import SwiftUI

/// Design-system spatial constants derived from the UI spec.
extension DiguesMetrics {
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
        public static let trailingInset: CGFloat = 16
        public static let separatorLeadingInset: CGFloat = 86
        public static let separatorTrailingInset: CGFloat = 16
        public static let unreadBadgeHeight: CGFloat = 20
        public static let unreadBadgeHorizontalPadding: CGFloat = 5
        public static let trailingFirstBadgeGap: CGFloat = 5
        public static let trailingBadgeGap: CGFloat = 4
        public static let onlineDotOuterSize: CGFloat = 14
        public static let onlineDotRingWidth: CGFloat = 2
    }

    public enum Pills {
        public static let dateRowHeight: CGFloat = 44
        public static let datePillHeight: CGFloat = 24
        public static let datePillHorizontalPadding: CGFloat = 12
        public static let servicePillHorizontalPadding: CGFloat = 7
        /// Each service line is 22pt tall, its 13pt text centred.
        public static let servicePillVerticalPadding = (22 - DiguesSystemFont.uiFont(size: 13).lineHeight) / 2
        public static let unreadBannerHeight: CGFloat = 25
        /// Above and below the unread strip, on screen.
        public static let unreadBannerTopMargin: CGFloat = 5
        public static let unreadBannerBottomMargin: CGFloat = 6
    }

    public enum Composer {
        public static let rowHeight: CGFloat = 40
        public static let buttonSize: CGFloat = 40
        public static let pillCornerRadius: CGFloat = 20
        public static let horizontalEdgeInset: CGFloat = 12
        /// Concentric with the bottom display corners when the keyboard is closed on rounded-corner iPhones.
        static let restingHorizontalEdgeInset: CGFloat = 28
        public static let elementGap: CGFloat = 12
        public static let actionBarSideInset: CGFloat = 16
        public static let actionBarButtonHeight: CGFloat = 44
        public static let readOnlyBarHeight: CGFloat = 40

        static func insets(keyboardPresented: Bool, safeBottom: CGFloat) -> (horizontal: CGFloat, bottom: CGFloat) {
            let concentric = !keyboardPresented && safeBottom >= 24
            let horizontal = concentric ? restingHorizontalEdgeInset : horizontalEdgeInset
            let bottom: CGFloat = keyboardPresented ? 8 : max(-6, 8 - safeBottom)
            return (horizontal, bottom)
        }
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
