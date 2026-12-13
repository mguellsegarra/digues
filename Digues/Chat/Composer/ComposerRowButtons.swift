import SwiftUI
import UIKit

/// A composer button drawn by UIKit, so its icon changes run on Core Animation. Dims while pressed and fades back on
/// release, like `.pressDim`.
class ComposerRowControl: UIControl {
    var onTap: () -> Void = {}
    /// Holds the icons; the press dims it, or `dims` when set.
    let content = UIView()
    weak var dims: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        content.frame = bounds
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.isUserInteractionEnabled = false
        addSubview(content)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in self?.onTap() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let dimmed = dims ?? content
            if isHighlighted {
                dimmed.layer.removeAllAnimations()
                dimmed.alpha = 0.4
            } else {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    dimmed.alpha = 1
                }
            }
        }
    }

    /// Where the icons are centred; the whole control when nil.
    var iconArea: CGRect?

    // Centred at their image size and snapped to the nearest pixel, where SwiftUI draws the same symbols.
    override func layoutSubviews() {
        super.layoutSubviews()
        let area = iconArea ?? bounds, scale = max(traitCollection.displayScale, 1)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        for case let icon as UIImageView in content.subviews {
            let size = icon.image?.size ?? .zero
            icon.frame = CGRect(
                origin: CGPoint(x: snap(area.midX - size.width / 2), y: snap(area.midY - size.height / 2)), size: size)
        }
    }
}

/// The icon inside the field that swaps the keyboard for the sticker panel and back, crossfading the two icons.
struct ComposerStickerToggle: UIViewRepresentable {
    let showsKeyboard: Bool
    let color: Color
    let reduceMotion: Bool
    let action: () -> Void

    /// 32pt wide, 4pt from the edge: the icon keeps its centre 20pt in.
    static let size = CGSize(width: 36, height: 40)

    final class Control: ComposerRowControl {
        let keyboard = UIImageView(
            image: UIImage(systemName: "keyboard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)))
        let sticker = UIImageView(image: Control.stickerImage)
        var showsKeyboard = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            iconArea = CGRect(x: 0, y: 0, width: 32, height: 40)
            for icon in [keyboard, sticker] { content.addSubview(icon) }
            keyboard.alpha = 0
        }

        /// `StickerGlyph` on its 24pt grid, tinted like the keyboard symbol.
        static let stickerImage: UIImage = {
            let rect = CGRect(x: 0, y: 0, width: 24, height: 24)
            return UIGraphicsImageRenderer(bounds: rect).image { context in
                context.cgContext.addPath(StickerGlyph().path(in: rect).cgPath)
                context.cgContext.fillPath()
            }.withRenderingMode(.alwaysTemplate)
        }()
    }

    func makeUIView(context: Context) -> Control {
        let control = Control(frame: CGRect(origin: .zero, size: Self.size))
        control.showsKeyboard = showsKeyboard
        control.keyboard.alpha = showsKeyboard ? 1 : 0
        control.sticker.alpha = showsKeyboard ? 0 : 1
        return control
    }

    func updateUIView(_ control: Control, context: Context) {
        control.onTap = action
        control.tintColor = UIColor(color)
        control.accessibilityLabel =
            showsKeyboard ? String(localized: "Show keyboard") : String(localized: "Show stickers and emoji")
        guard control.showsKeyboard != showsKeyboard else { return }
        control.showsKeyboard = showsKeyboard
        let fade = {
            control.keyboard.alpha = showsKeyboard ? 1 : 0
            control.sticker.alpha = showsKeyboard ? 0 : 1
        }
        if reduceMotion {
            fade()
        } else {
            UIView.animate(withDuration: 0.15, delay: 0, options: .curveEaseInOut, animations: fade)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? { Self.size }
}

/// Takes the microphone's place while the sticker panel shows: lifts the panel to the status bar and back.
struct ComposerExpandButton: UIViewRepresentable {
    let expanded: Bool
    let color: Color
    let glassTint: Color?
    let reduceMotion: Bool
    let action: () -> Void

    static let size = CGSize(width: 40, height: 40)

    /// The control sits inside the glass, so the interactive glass sees its touches; the press dims both.
    final class Box: UIView {
        let glass = UIVisualEffectView()
        let control = ComposerRowControl(frame: CGRect(origin: .zero, size: ComposerExpandButton.size))
        let chevron = UIImageView()
        var expanded: Bool?
        /// The tint the glass was built with; rebuilding it on every update would cut its press.
        var tint: Color??

        override init(frame: CGRect) {
            super.init(frame: frame)
            glass.frame = bounds
            glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            glass.cornerConfiguration = .capsule()
            addSubview(glass)
            control.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            control.dims = self
            glass.contentView.addSubview(control)
            control.content.addSubview(chevron)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    }

    func makeUIView(context: Context) -> Box { Box(frame: CGRect(origin: .zero, size: Self.size)) }

    func updateUIView(_ box: Box, context: Context) {
        box.control.onTap = action
        box.chevron.tintColor = UIColor(color)
        if box.tint != .some(glassTint) {
            box.tint = .some(glassTint)
            let effect = UIGlassEffect(style: .regular)
            effect.tintColor = glassTint.map(UIColor.init)
            effect.isInteractive = true
            box.glass.effect = effect
        }
        box.control.accessibilityLabel = expanded ? String(localized: "Collapse") : String(localized: "Expand")
        guard box.expanded != expanded,
            let image = UIImage(
                systemName: expanded ? "chevron.down" : "chevron.up",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium))
        else {
            return
        }
        if box.expanded == nil || reduceMotion {
            box.chevron.image = image
        } else {
            box.chevron.setSymbolImage(image, contentTransition: .replace)
        }
        box.expanded = expanded
        box.control.setNeedsLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Box, context: Context) -> CGSize? { Self.size }
}
