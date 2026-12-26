// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE

import UIKit

/// Tinted fade under the navigation header: solid down to the last `edgeLength` points, then the reference ease-out
/// curve to clear, so rows scrolling under the bar and the folder tabs dim instead of showing through crisp.
final class HeaderEdgeEffectView: UIView {
    static let tintAlpha: CGFloat = 0.85
    static let edgeLength: CGFloat = 54
    /// How far the effect reaches below the lowest header control.
    static let overhang: CGFloat = 14

    /// Height from the screen top: `overhang` below the header controls, 16pt shorter (the 60pt search row minus its
    /// 44pt field) while the search field shows, so at rest the fade ends above the first row.
    static func height(controlsBottom: CGFloat, searchShown: CGFloat) -> CGFloat {
        max(0, controlsBottom + overhang - 16 * min(max(searchShown, 0), 1))
    }

    static func searchShown(scrollOffset: CGFloat, showsSearchBand: Bool) -> CGFloat {
        showsSearchBand ? 1 - scrollOffset / SearchPill.bandHeight : 0
    }

    private static let stops: [(location: CGFloat, alpha: CGFloat)] = [
        (0, 1), (0.16, 0.958), (0.233, 0.917), (0.275, 0.875), (0.314, 0.829), (0.348, 0.778), (0.376, 0.736),
        (0.397, 0.694), (0.418, 0.653), (0.439, 0.611), (0.463, 0.56), (0.488, 0.509), (0.512, 0.458),
        (0.533, 0.417), (0.554, 0.375), (0.575, 0.333), (0.599, 0.287), (0.627, 0.236), (0.659, 0.19),
        (0.697, 0.139), (0.791, 0.056), (1, 0),
    ]

    /// Length of the ease-out gradient tail at the bottom of the view.
    var edgeLength: CGFloat = HeaderEdgeEffectView.edgeLength {
        didSet {
            guard edgeLength != oldValue else { return }
            setNeedsLayout()
        }
    }

    private let fillLayer = CALayer()
    private let gradientLayer = CAGradientLayer()
    private let maskLayer = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alpha = Self.tintAlpha
        fillLayer.backgroundColor = UIColor.black.cgColor
        gradientLayer.colors = Self.stops.map { UIColor(white: 0, alpha: $0.alpha).cgColor }
        gradientLayer.locations = Self.stops.map { NSNumber(value: Double($0.location)) }
        maskLayer.addSublayer(fillLayer)
        maskLayer.addSublayer(gradientLayer)
        layer.mask = maskLayer
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let edge = min(edgeLength, bounds.height)
        maskLayer.frame = bounds
        fillLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - edge)
        gradientLayer.frame = CGRect(x: 0, y: bounds.height - edge, width: bounds.width, height: edge)
        CATransaction.commit()
    }
}
