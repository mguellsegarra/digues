import CoreGraphics

/// Where the peer info header's avatar, title and subtitle sit for a scroll offset, in screen points.
///
/// Collapsed, a 100pt round avatar sits 22pt under the status bar with the title and status centred under it. Scrolling
/// up moves them with the list while the avatar shrinks to 0.55 and the title to 0.6, until the title locks at the
/// navigation bar's centre and stays there as the bar title. Expanded, the photo fills the width (plus the 98pt band
/// the action buttons sit on) and the title and status move to its lower left, the title at 0.8.
struct PeerInfoHeaderLayout {
    var width: CGFloat
    var screenHeight: CGFloat
    /// The status bar band the header lays out under (54pt on Dynamic Island iPhones).
    var statusBar: CGFloat
    /// The list's offset from rest: negative while pulled down past the top.
    var offset: CGFloat
    var isExpanded: Bool
    var hasSubtitle: Bool

    static let avatarSize: CGFloat = 100
    static let titleHeight: CGFloat = 34
    static let subtitleHeight: CGFloat = 20
    /// A pull past this distance expands the photo; a scroll of `collapseOffset` or more collapses it again.
    static let expandOffset: CGFloat = -32
    static let collapseOffset: CGFloat = 1
    /// A drag released inside this distance from the top settles at the top or at it (the title is in the bar then).
    static let snapDistance: CGFloat = 140
    /// The buttons' card height plus the 16pt under it.
    static let buttonsBand: CGFloat = 74

    /// The expanded photo: square, but never taller than the screen less 61pt, plus the 98pt band under it.
    var expandedHeight: CGFloat { min(width, screenHeight - 61) + 98 }

    var avatarCenterRest: CGPoint { CGPoint(x: width / 2, y: statusBar + 22 + Self.avatarSize / 2) }

    private var titleRestMidY: CGFloat {
        if isExpanded {
            return expandedHeight - 141 + (hasSubtitle ? 0 : 10) + Self.titleHeight * 0.8 / 2
        }
        return statusBar + 22 + Self.avatarSize + 9 + (hasSubtitle ? 0 : 11) + Self.titleHeight / 2
    }

    /// How far the list scrolls before the title locks in the bar.
    var titleCollapseDistance: CGFloat { titleRestMidY - statusBar - 16 - (hasSubtitle ? 0 : 8) }

    /// 0 at rest, 1 once the title has locked in the bar.
    var collapseFraction: CGFloat { max(0, min(1, offset / titleCollapseDistance)) }

    private var titleOffset: CGFloat { -min(titleCollapseDistance, offset) }

    var titleCenterY: CGFloat { titleRestMidY + titleOffset + 7 * collapseFraction }
    var titleScale: CGFloat { isExpanded ? 0.8 : 1 - 0.4 * collapseFraction }

    var subtitleCenterY: CGFloat {
        if isExpanded {
            return expandedHeight - 141 + Self.titleHeight * 0.8 + 2 + Self.subtitleHeight / 2 + titleOffset
        }
        return titleRestMidY + Self.titleHeight / 2 + 1 + Self.subtitleHeight / 2 + titleOffset - collapseFraction
    }

    var subtitleScale: CGFloat { isExpanded ? 1 : 1 - 0.2 * collapseFraction }

    /// The round avatar follows the list and shrinks as the title collapses.
    var avatarCenterY: CGFloat { avatarCenterRest.y - offset + 17 * collapseFraction }
    var avatarScale: CGFloat { 1 - 0.45 * collapseFraction }

    /// The expanded photo stretches down with an overscroll, keeping its top at the screen's top.
    var photoHeight: CGFloat { expandedHeight + max(0, -offset) }

    /// Space from the top of the screen to the action buttons' top, at rest.
    var buttonsTop: CGFloat {
        isExpanded ? expandedHeight - Self.buttonsBand : statusBar + 44 + 35 + Self.avatarSize + 99 + 17 - Self.buttonsBand
    }

    /// Where a drag released at `target` settles: inside the snap distance it goes to the top or to the collapsed title.
    static func settledOffset(_ target: CGFloat) -> CGFloat {
        guard target > 0, target < snapDistance else { return target }
        return target < snapDistance / 2 ? 0 : snapDistance
    }
}
