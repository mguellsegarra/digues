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
        // A presented alert doesn't grey the icons, as it doesn't SwiftUI's.
        tintAdjustmentMode = .normal
        addAction(UIAction { [weak self] _ in self?.onTap() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The opacity while pressed, and while disabled (1: drawn as when enabled).
    var pressedAlpha: CGFloat = 0.4
    var disabledAlpha: CGFloat = 1

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let dimmed = dims ?? content
            if isHighlighted {
                dimmed.layer.removeAllAnimations()
                dimmed.alpha = pressedAlpha
            } else {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    dimmed.alpha = self.isEnabled ? 1 : self.disabledAlpha
                }
            }
        }
    }

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            // Disabled under a finger: the press ends, and its fade back must not cover the disabled look.
            if !isEnabled, isHighlighted { cancelTracking(with: nil) }
            let dimmed = dims ?? content
            dimmed.layer.removeAllAnimations()
            if !isEnabled || !isHighlighted { dimmed.alpha = isEnabled ? 1 : disabledAlpha }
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
            let x = snap(area.midX - size.width / 2), y = snap(area.midY - size.height / 2)
            icon.bounds.size = size
            icon.center = CGPoint(x: x + size.width * icon.layer.anchorPoint.x, y: y + size.height * icon.layer.anchorPoint.y)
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

/// Round glass around a composer control. The control sits inside the glass, so the interactive glass sees its touches;
/// the press dims both.
class ComposerGlassCircle: UIView {
    let glass = UIVisualEffectView()
    let control: ComposerRowControl
    /// The tint the glass was built with; rebuilding it on every update would cut its press.
    private var tint: Color??

    init(control: ComposerRowControl) {
        self.control = control
        super.init(frame: control.frame)
        glass.frame = bounds
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
        control.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        control.dims = self
        glass.contentView.addSubview(control)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `diguesGlassCircle(.panel, interactive:)`.
    func setGlass(tint: Color?, interactive: Bool = true) {
        guard self.tint != .some(tint) else { return }
        self.tint = .some(tint)
        let effect = UIGlassEffect(style: .regular)
        effect.tintColor = tint.map(UIColor.init)
        effect.isInteractive = interactive
        glass.effect = effect
    }

    func setGlassVisible(_ visible: Bool, tint: Color?, interactive: Bool = true) {
        guard visible else {
            if self.tint != nil || glass.effect != nil {
                self.tint = nil
                glass.effect = nil
            }
            return
        }
        setGlass(tint: tint, interactive: interactive)
    }
}

/// Takes the microphone's place while the sticker panel shows: lifts the panel to the status bar and back.
struct ComposerExpandButton: UIViewRepresentable {
    let expanded: Bool
    let color: Color
    let glassTint: Color?
    let reduceMotion: Bool
    let action: () -> Void

    static let size = CGSize(width: 40, height: 40)

    /// Wide 20.5 x 9.2pt chevron at 1.8pt stroke, shared across the chat's 40pt glass circle arrows.
    static func chevronImage(down: Bool = false) -> UIImage {
        down ? chevronDownImage : chevronUpImage
    }

    private static let chevronUpImage: UIImage = renderChevron(down: false)
    private static let chevronDownImage: UIImage = renderChevron(down: true)

    private static func renderChevron(down: Bool) -> UIImage {
        let size = CGSize(width: 22, height: 11)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let path = UIBezierPath()
            let midX = size.width / 2, midY = size.height / 2
            let dy: CGFloat = down ? -3.7 : 3.7
            path.move(to: CGPoint(x: midX - 9.35, y: midY + dy))
            path.addLine(to: CGPoint(x: midX, y: midY - dy))
            path.addLine(to: CGPoint(x: midX + 9.35, y: midY + dy))
            path.lineWidth = 1.8
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            UIColor.black.setStroke()
            path.stroke()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    final class Box: ComposerGlassCircle {
        let chevron = UIImageView(image: ComposerExpandButton.chevronImage())
        var expanded: Bool?

        init() {
            super.init(control: ComposerRowControl(frame: CGRect(origin: .zero, size: ComposerExpandButton.size)))
            control.content.addSubview(chevron)
        }
    }

    func makeUIView(context: Context) -> Box { Box() }

    func updateUIView(_ box: Box, context: Context) {
        box.control.onTap = action
        box.chevron.tintColor = UIColor(color)
        box.setGlass(tint: glassTint)
        box.control.accessibilityLabel = expanded ? String(localized: "Collapse") : String(localized: "Expand")
        guard box.expanded != expanded else { return }
        let target = expanded ? CGAffineTransform(scaleX: 1, y: -1) : .identity
        if box.expanded == nil || reduceMotion {
            box.chevron.transform = target
        } else {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
                box.chevron.transform = target
            }
        }
        box.expanded = expanded
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Box, context: Context) -> CGSize? { Self.size }
}

/// The paperclip beside the card. After a discarded recording the red dot drops into a bin that turns back into the
/// paperclip.
struct ComposerAttachButton: UIViewRepresentable {
    let enabled: Bool
    let color: Color
    let glassTint: Color?
    /// When a recording was discarded; nil shows the paperclip.
    let discardedAt: Date?
    let reduceMotion: Bool
    /// The modern `+` turns into an `×` while the attachment keyboard is open.
    var isAttachmentsOpen = false
    let action: () -> Void

    static let size = CGSize(width: 40, height: 40)

    /// The dot and the bin play in an overlay above the glass; inside the glass's content view they didn't animate.
    final class Box: ComposerGlassCircle {
        static let symbol = UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        static let modernSymbol = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        let paperclip = UIImageView(image: UIImage(systemName: "paperclip", withConfiguration: Box.symbol))
        let overlay = ComposerRowControl(frame: CGRect(origin: .zero, size: ComposerAttachButton.size))
        let dot = UIView(frame: CGRect(x: 15, y: 15, width: 10, height: 10))
        let trash = UIImageView(image: UIImage(systemName: "trash", withConfiguration: Box.symbol))
        let fadingClip = UIImageView(image: UIImage(systemName: "paperclip", withConfiguration: Box.symbol))
        var discardedAt: Date?
        var isModern: Bool?
        var isAttachmentsOpen = false

        init() {
            super.init(control: ComposerRowControl(frame: CGRect(origin: .zero, size: ComposerAttachButton.size)))
            control.content.addSubview(paperclip)
            // Only lays out and draws the icons; the control under it takes the touches.
            overlay.isUserInteractionEnabled = false
            overlay.isAccessibilityElement = false
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            dot.backgroundColor = .systemRed
            dot.layer.cornerRadius = 5
            trash.tintColor = .systemRed
            trash.layer.anchorPoint = CGPoint(x: 0.5, y: 1)
            for view in [dot, trash, fadingClip] { overlay.content.addSubview(view) }
        }

        /// The dot lifts out of the bar and drops into the bin over one second, joined at the time it started.
        func playDiscard(since started: Date) {
            let elapsed = Date.now.timeIntervalSince(started)
            guard elapsed < 1 else { return }
            // Sized from the box, which SwiftUI may still be growing from zero.
            overlay.frame = bounds
            addSubview(overlay)
            overlay.layoutIfNeeded()
            let begin = CACurrentMediaTime() - max(0, elapsed)
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                guard let self, self.discardedAt == started else { return }
                self.stopDiscard()
            }
            defer { CATransaction.commit() }
            func add(_ layer: CALayer, _ keyPath: String, _ frames: [(time: Double, value: Double)]) {
                let animation = CAKeyframeAnimation(keyPath: keyPath)
                animation.keyTimes = frames.map { NSNumber(value: $0.time) }
                animation.values = frames.map(\.value)
                animation.duration = 1
                animation.beginTime = begin
                animation.fillMode = .forwards
                animation.isRemovedOnCompletion = false
                layer.add(animation, forKey: keyPath)
            }
            let drop = (0...15).map { step in
                let progress = Double(step) / 15
                return (time: 0.45 * progress, value: -12 * sin(.pi * progress) + 7 * progress * progress)
            }
            add(dot.layer, "transform.translation.y", drop + [(1, 7)])
            add(dot.layer, "transform.scale.x", [(0, 1), (0.4, 1), (0.58, 0), (1, 0)])
            add(dot.layer, "transform.scale.y", [(0, 1), (0.4, 1), (0.58, 0.1), (1, 0.1)])
            add(dot.layer, "opacity", [(0, 1), (0.58, 1), (0.58, 0), (1, 0)])
            add(trash.layer, "transform.scale.y", [(0, 0.01), (0.4, 0.01), (0.58, 1), (1, 1)])
            add(trash.layer, "opacity", [(0, 0), (0.4, 0), (0.58, 1), (0.8, 1), (1, 0)])
            add(fadingClip.layer, "opacity", [(0, 0), (0.8, 0), (1, 1)])
            add(paperclip.layer, "opacity", [(0, 0), (1, 0)])
        }

        func stopDiscard() {
            for view in [dot, trash, fadingClip, paperclip] { view.layer.removeAllAnimations() }
            overlay.removeFromSuperview()
        }
    }

    func makeUIView(context: Context) -> Box { Box() }

    func updateUIView(_ box: Box, context: Context) {
        box.control.onTap = action
        let isModern = context.environment.modernChat
        if box.isModern != isModern {
            box.isModern = isModern
            let image = UIImage(
                systemName: isModern ? "plus" : "paperclip",
                withConfiguration: isModern ? Box.modernSymbol : Box.symbol)
            box.paperclip.image = image
            box.fadingClip.image = image
            box.control.setNeedsLayout()
            box.overlay.setNeedsLayout()
        }
        box.paperclip.tintColor = UIColor(color)
        box.fadingClip.tintColor = UIColor(color)
        box.setGlass(tint: glassTint)
        let enabled = enabled && context.environment.isEnabled
        box.control.isEnabled = enabled
        box.isUserInteractionEnabled = enabled
        box.control.accessibilityLabel =
            isModern && isAttachmentsOpen ? String(localized: "Close attachments") : String(localized: "Attach")
        box.control.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        turn(box, open: isModern && isAttachmentsOpen)
        let activeDiscard = reduceMotion ? nil : discardedAt
        guard box.discardedAt != activeDiscard else { return }
        box.discardedAt = activeDiscard
        box.stopDiscard()
        if let activeDiscard { box.playDiscard(since: activeDiscard) }
    }

    /// A 135 degree spring turn of the `+` (the icon's layout uses bounds and centre, so the transform is safe).
    private func turn(_ box: Box, open: Bool) {
        guard box.isAttachmentsOpen != open else { return }
        box.isAttachmentsOpen = open
        let target = open ? CGAffineTransform(rotationAngle: 1.5 * (.pi / 2)) : .identity
        guard !reduceMotion, box.window != nil else {
            box.paperclip.transform = target
            return
        }
        let animator = UIViewPropertyAnimator.springAnimator(duration: 0.25, dampingRatio: 0.645, response: 0.25)
        animator.addAnimations { box.paperclip.transform = target }
        animator.startAnimation()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Box, context: Context) -> CGSize? { Self.size }
}

/// Opens the camera/media attachment picker from inside the modern composer pill.
struct ComposerCameraButton: UIViewRepresentable {
    let enabled: Bool
    let color: Color
    let action: () -> Void

    static let size = CGSize(width: 36, height: 40)

    func makeUIView(context: Context) -> ComposerRowControl {
        let control = ComposerRowControl(frame: CGRect(origin: .zero, size: Self.size))
        let image = UIImage(
            systemName: "camera",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular))
        control.content.addSubview(UIImageView(image: image))
        control.accessibilityLabel = String(localized: "Camera")
        return control
    }

    func updateUIView(_ control: ComposerRowControl, context: Context) {
        control.onTap = action
        control.tintColor = UIColor(color)
        let enabled = enabled && context.environment.isEnabled
        control.isEnabled = enabled
        control.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerRowControl, context: Context) -> CGSize? { Self.size }
}

/// The microphone's resting glass; `MicrophoneTouch` above it takes the touches.
struct ComposerMicrophoneGlyph: UIViewRepresentable {
    let color: Color
    let glassTint: Color?

    func makeUIView(context: Context) -> ComposerGlassCircle {
        let control = ComposerRowControl(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        control.content.addSubview(
            UIImageView(
                image: UIImage(systemName: "mic", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)))
        )
        control.isAccessibilityElement = false
        let box = ComposerGlassCircle(control: control)
        box.isUserInteractionEnabled = false
        return box
    }

    func updateUIView(_ box: ComposerGlassCircle, context: Context) {
        box.control.tintColor = UIColor(color)
        box.setGlassVisible(!context.environment.modernChat, tint: glassTint, interactive: false)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerGlassCircle, context: Context) -> CGSize? {
        CGSize(width: 40, height: 40)
    }
}

/// Sends the draft or saves the edit: an icon on a filled capsule, 3pt inside its 46pt-wide slot at the card's end,
/// or a 40pt circular prominent-glass button outside the pill in modern mode.
struct ComposerSendButton: UIViewRepresentable {
    let editing: Bool
    let enabled: Bool
    let label: String
    let color: Color
    let background: Color
    let height: CGFloat
    let animateEntrance: Bool
    let action: () -> Void

    private func preferredSize(isModern: Bool) -> CGSize {
        isModern ? CGSize(width: 40, height: 40) : CGSize(width: 46, height: height)
    }

    final class Control: ComposerRowControl {
        let capsule = UIView()
        let glass = UIVisualEffectView()
        let icon = UIImageView()
        var editing: Bool?
        var isModern: Bool?
        var glassTint: Color?
        var animateEntrance = false
        private var didAnimateEntrance = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            // Measured from the plain button style this replaces, which fades the icon and the capsule each on its own.
            pressedAlpha = 0.75
            disabledAlpha = 0.5
            content.layer.allowsGroupOpacity = false
            glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            glass.cornerConfiguration = .capsule()
            glass.isUserInteractionEnabled = false
            for view in [capsule, glass, icon] { content.addSubview(view) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !didAnimateEntrance else { return }
            didAnimateEntrance = true
            if animateEntrance { ComposerSendEntrance.animateIconEntrance(on: icon.layer) }
        }

        override func layoutSubviews() {
            let modern = isModern ?? false
            glass.frame = bounds
            if modern {
                capsule.frame = bounds
                capsule.layer.cornerRadius = min(bounds.width, bounds.height) / 2
                iconArea = bounds
            } else {
                capsule.frame = bounds.insetBy(dx: 3, dy: 3)
                capsule.layer.cornerRadius = min(capsule.bounds.width, capsule.bounds.height) / 2
                iconArea = nil
            }
            super.layoutSubviews()
        }
    }

    func makeUIView(context: Context) -> Control {
        let size = preferredSize(isModern: context.environment.modernChat)
        let control = Control(frame: CGRect(origin: .zero, size: size))
        control.animateEntrance = animateEntrance
        return control
    }

    func updateUIView(_ control: Control, context: Context) {
        control.onTap = action
        control.animateEntrance = animateEntrance
        control.icon.tintColor = UIColor(color)
        control.capsule.backgroundColor = UIColor(background)
        let isModern = context.environment.modernChat
        control.capsule.isHidden = isModern
        control.glass.isHidden = !isModern
        if isModern {
            if control.glassTint != background || control.isModern != true {
                control.glassTint = background
                let effect = UIGlassEffect(style: .regular)
                effect.tintColor = UIColor(background)
                control.glass.effect = effect
            }
        } else if control.glass.effect != nil {
            control.glassTint = nil
            control.glass.effect = nil
        }
        let enabled = enabled && context.environment.isEnabled
        control.isEnabled = enabled
        control.accessibilityLabel = label
        control.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        guard control.editing != editing || control.isModern != isModern else { return }
        let symbolName: String
        let configuration: UIImage.SymbolConfiguration
        if isModern {
            symbolName = editing ? "checkmark" : "arrow.up"
            configuration = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        } else {
            symbolName = editing ? "checkmark" : "paperplane.fill"
            configuration = UIImage.SymbolConfiguration(pointSize: editing ? 19 : 18, weight: editing ? .bold : .regular)
        }
        guard let image = UIImage(systemName: symbolName, withConfiguration: configuration) else { return }
        // Swapped at once, as the SwiftUI image did.
        control.icon.image = image
        control.editing = editing
        control.isModern = isModern
        control.setNeedsLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? {
        preferredSize(isModern: context.environment.modernChat)
    }
}

/// A plain icon button: the clear button of an `@gif` query.
struct ComposerIconButton: UIViewRepresentable {
    let systemName: String
    let pointSize: CGFloat
    let color: Color
    let label: String
    let action: () -> Void

    static let size = CGSize(width: 46, height: 40)

    func makeUIView(context: Context) -> ComposerRowControl {
        let control = ComposerRowControl(frame: CGRect(origin: .zero, size: Self.size))
        // Its origin falls on half a pixel, which SwiftUI rounded up the screen.
        control.iconArea = CGRect(origin: .zero, size: Self.size).offsetBy(dx: 0, dy: -0.05)
        control.content.addSubview(UIImageView())
        return control
    }

    func updateUIView(_ control: ComposerRowControl, context: Context) {
        let image = UIImage(systemName: systemName, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize))
        if let icon = control.content.subviews.first as? UIImageView, icon.image != image {
            icon.image = image
            control.setNeedsLayout()
        }
        control.onTap = action
        control.tintColor = UIColor(color)
        control.accessibilityLabel = label
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerRowControl, context: Context) -> CGSize? { Self.size }
}

/// Starts a dictation: the waveform on a tinted 28pt circle, inside the field next to the sticker toggle.
struct ComposerDictationToggle: UIViewRepresentable {
    let color: Color
    let action: () -> Void

    static let size = CGSize(width: 32, height: 40)

    final class Control: ComposerRowControl {
        let circle = UIView(frame: CGRect(x: 2, y: 6, width: 28, height: 28))

        override init(frame: CGRect) {
            super.init(frame: frame)
            circle.layer.cornerRadius = 14
            circle.layer.cornerCurve = .continuous
            content.addSubview(circle)
            content.addSubview(
                UIImageView(
                    image: UIImage(
                        systemName: "waveform", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)))
            )
            accessibilityLabel = String(localized: "Dictate message")
        }
    }

    func makeUIView(context: Context) -> Control { Control(frame: CGRect(origin: .zero, size: Self.size)) }

    func updateUIView(_ control: Control, context: Context) {
        control.onTap = action
        control.tintColor = UIColor(color)
        control.circle.backgroundColor = UIColor(color.opacity(0.14))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? { Self.size }
}

/// The glass follows the single-line radius even when the draft wraps.
struct ComposerCardGlass: UIViewRepresentable {
    let tint: Color?
    let radius: CGFloat

    final class Glass: UIVisualEffectView {
        /// The tint the glass was built with; a new effect on every update would restart its material.
        var tint: Color??
        var radius: CGFloat = 0
    }

    func makeUIView(context: Context) -> Glass {
        let glass = Glass(effect: nil)
        glass.isUserInteractionEnabled = false
        return glass
    }

    func updateUIView(_ glass: Glass, context: Context) {
        if glass.radius != radius {
            glass.radius = radius
            glass.cornerConfiguration = .corners(radius: .fixed(radius))
        }
        guard glass.tint != .some(tint) else { return }
        glass.tint = .some(tint)
        let effect = UIGlassEffect(style: .regular)
        effect.tintColor = tint.map(UIColor.init)
        glass.effect = effect
    }
}
