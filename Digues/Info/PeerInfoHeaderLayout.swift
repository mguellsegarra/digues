import CoreGraphics

/// The portrait, labels and scroll content share one expansion fraction, including when a drag reverses the spring.
struct PeerInfoHeaderLayout {
    var width: CGFloat
    var screenHeight: CGFloat
    var statusBar: CGFloat
    var offset: CGFloat
    var expansion: CGFloat
    var hasSubtitle: Bool
    var titleHeight: CGFloat = 34
    var subtitleHeight: CGFloat = 20
    var actionHeight: CGFloat = 58
    /// The "Set Photo" button between an editable group's avatar and its name; 0 without one.
    var photoButtonHeight: CGFloat = 0

    static let avatarSize: CGFloat = 100
    static let expandOffset: CGFloat = -32
    static let collapseOffset: CGFloat = 1
    static let snapDistance: CGFloat = 140
    static let bottomShade: CGFloat = 188

    private var extraLabels: CGFloat { max(0, titleHeight - 34) + (hasSubtitle ? max(0, subtitleHeight - 20) : 0) }
    private var extraActions: CGFloat { max(0, actionHeight - 58) }
    private var buttonBand: CGFloat { actionHeight + 16 }

    var expandedHeight: CGFloat { min(width, max(0, screenHeight - 61)) + 98 + extraActions + extraLabels }
    var expansionFits: Bool { width <= screenHeight && screenHeight - expandedHeight >= 44 }

    private func between(_ compact: CGFloat, _ expanded: CGFloat) -> CGFloat { compact + (expanded - compact) * expansion }

    private var compactTitleCenter: CGFloat {
        statusBar + 22 + Self.avatarSize + 9 + photoButtonHeight + (hasSubtitle ? 0 : 11) + titleHeight / 2
    }

    private var expandedTitleTop: CGFloat {
        expandedHeight - 141 - extraActions - extraLabels + (hasSubtitle ? 0 : 10)
    }

    /// From the bottom of the status line, or of the name without one, down to the cards in the compact header.
    var labelsToButtons: CGFloat {
        let labelsBottom = compactTitleCenter + titleHeight / 2 + (hasSubtitle ? 1 + subtitleHeight : 0)
        return statusBar + 221 + extraLabels + photoButtonHeight - labelsBottom
    }

    var titleCollapseDistance: CGFloat { compactTitleCenter - statusBar - 16 - (hasSubtitle ? 0 : 8) }
    var collapseFraction: CGFloat { max(0, min(1, offset / max(1, titleCollapseDistance))) }
    private var compactShift: CGFloat { -min(titleCollapseDistance, offset) }

    var titleCenterY: CGFloat {
        between(compactTitleCenter + compactShift + 7 * collapseFraction, expandedTitleTop + titleHeight * 0.4 - offset)
    }

    var subtitleCenterY: CGFloat {
        let compact = compactTitleCenter + titleHeight / 2 + 1 + subtitleHeight / 2
        let lockAdjustment = 1 + extraLabels / 2
        return between(
            compact + compactShift - lockAdjustment * collapseFraction,
            expandedTitleTop + titleHeight * 0.8 + 2 + subtitleHeight / 2 - offset)
    }

    var titleScale: CGFloat { between(1 - (1 - 0.6 * 34 / max(34, titleHeight)) * collapseFraction, 0.8) }
    var subtitleScale: CGFloat { between(1 - (1 - 0.8 * 20 / max(20, subtitleHeight)) * collapseFraction, 1) }

    func labelCenterX(width textWidth: CGFloat, scale: CGFloat) -> CGFloat {
        between(width / 2, 16 + textWidth * scale / 2)
    }

    var avatarScale: CGFloat { 1 - 0.45 * collapseFraction }
    /// Centred in the gap under the avatar, scrolling with the list.
    var photoButtonCenterY: CGFloat { statusBar + 22 + Self.avatarSize + 5 + photoButtonHeight / 2 - offset }

    var compactAvatarCenterY: CGFloat { statusBar + 22 + Self.avatarSize / 2 - offset + 17 * collapseFraction }

    var portraitFrame: CGRect {
        let diameter = Self.avatarSize * avatarScale
        let pull = max(0, -offset)
        let stretchedWidth = width + pull
        let stretchedHeight = expandedHeight * (1 + pull / max(1, width))
        // Zoom the complete photo uniformly and align its bottom with the actions as the finger keeps pulling.
        let expandedTop = expandedHeight + pull - stretchedHeight - max(0, offset) / 2
        let size = CGSize(width: between(diameter, stretchedWidth), height: between(diameter, stretchedHeight))
        return CGRect(
            x: (width - size.width) / 2, y: between(compactAvatarCenterY - diameter / 2, expandedTop), width: size.width,
            height: size.height)
    }

    var portraitRadius: CGFloat { between(Self.avatarSize * avatarScale / 2, 0) }

    /// The scroll view itself supplies the drag offset to all rows after this spacer.
    var buttonsTop: CGFloat {
        between(statusBar + 221 + extraLabels + photoButtonHeight, expandedHeight - buttonBand)
    }

    static func settledOffset(_ target: CGFloat) -> CGFloat {
        guard target > 0, target < snapDistance else { return target }
        return target < snapDistance / 2 ? 0 : snapDistance
    }
}
