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
    let action: () -> Void

    static let size = CGSize(width: 40, height: 40)

    /// The dot and the bin play in an overlay above the glass; inside the glass's content view they didn't animate.
    final class Box: ComposerGlassCircle {
        static let symbol = UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        let paperclip = UIImageView(image: UIImage(systemName: "paperclip", withConfiguration: Box.symbol))
        let overlay = ComposerRowControl(frame: CGRect(origin: .zero, size: ComposerAttachButton.size))
        let dot = UIView(frame: CGRect(x: 15, y: 15, width: 10, height: 10))
        let trash = UIImageView(image: UIImage(systemName: "trash", withConfiguration: Box.symbol))
        let fadingClip = UIImageView(image: UIImage(systemName: "paperclip", withConfiguration: Box.symbol))
        var discardedAt: Date?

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
        box.paperclip.tintColor = UIColor(color)
        box.fadingClip.tintColor = UIColor(color)
        box.setGlass(tint: glassTint)
        let enabled = enabled && context.environment.isEnabled
        box.control.isEnabled = enabled
        box.isUserInteractionEnabled = enabled
        box.control.accessibilityLabel = String(localized: "Attach")
        box.control.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        let activeDiscard = reduceMotion ? nil : discardedAt
        guard box.discardedAt != activeDiscard else { return }
        box.discardedAt = activeDiscard
        box.stopDiscard()
        if let activeDiscard { box.playDiscard(since: activeDiscard) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Box, context: Context) -> CGSize? { Self.size }
}

/// The microphone's resting glass; `MicrophoneTouch` above it takes the touches. Swaps between voice note and dictation
/// icons with a scale-and-fade spring without rebuilding the glass effect.
struct ComposerMicrophoneGlyph: UIViewRepresentable {
    let mode: TranscriptionSettings.ComposerVoiceMode
    let color: Color
    let glassTint: Color?
    let reduceMotion: Bool

    final class Box: ComposerGlassCircle {
        let mic = UIImageView(
            image: UIImage(systemName: "mic", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)))
        let dictation = UIImageView(
            image: UIImage(
                systemName: "waveform", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)))
        var renderedMode: TranscriptionSettings.ComposerVoiceMode?

        init() {
            let control = ComposerRowControl(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
            control.isAccessibilityElement = false
            control.content.addSubview(mic)
            control.content.addSubview(dictation)
            super.init(control: control)
            isUserInteractionEnabled = false
        }

        func apply(mode: TranscriptionSettings.ComposerVoiceMode, animated: Bool) {
            let showDictation = mode == .dictation
            let incoming = showDictation ? dictation : mic
            let outgoing = showDictation ? mic : dictation
            if !animated {
                mic.layer.removeAllAnimations()
                dictation.layer.removeAllAnimations()
                mic.alpha = showDictation ? 0 : 1
                mic.transform = .identity
                dictation.alpha = showDictation ? 1 : 0
                dictation.transform = .identity
                return
            }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
                outgoing.alpha = 0
                outgoing.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
            }
            incoming.layer.removeAllAnimations()
            incoming.alpha = 0
            incoming.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
            UIView.animate(withDuration: 0.2, delay: 0.03, options: [.curveEaseOut, .beginFromCurrentState]) {
                incoming.alpha = 1
            }
            UIView.animate(
                withDuration: 0.42, delay: 0.03, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.4,
                options: [.beginFromCurrentState]
            ) {
                incoming.transform = .identity
            }
        }
    }

    func makeUIView(context: Context) -> Box {
        let box = Box()
        box.renderedMode = mode
        box.apply(mode: mode, animated: false)
        return box
    }

    func updateUIView(_ box: Box, context: Context) {
        let tint = UIColor(color)
        box.mic.tintColor = tint
        box.dictation.tintColor = tint
        box.setGlass(tint: glassTint, interactive: false)
        guard box.renderedMode != mode else { return }
        let animated = box.renderedMode != nil && box.window != nil && !reduceMotion
        box.renderedMode = mode
        box.apply(mode: mode, animated: animated)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Box, context: Context) -> CGSize? {
        CGSize(width: 40, height: 40)
    }
}

/// Sends the draft or saves the edit: an icon on a filled capsule, 3pt inside its 46pt-wide slot at the card's end.
struct ComposerSendButton: UIViewRepresentable {
    let editing: Bool
    let enabled: Bool
    let label: String
    let color: Color
    let background: Color
    let height: CGFloat
    let action: () -> Void

    private var size: CGSize { CGSize(width: 46, height: height) }

    final class Control: ComposerRowControl {
        let capsule = UIView()
        let icon = UIImageView()
        var editing: Bool?

        override init(frame: CGRect) {
            super.init(frame: frame)
            // Measured from the plain button style this replaces, which fades the icon and the capsule each on its own.
            pressedAlpha = 0.75
            disabledAlpha = 0.5
            content.layer.allowsGroupOpacity = false
            for view in [capsule, icon] { content.addSubview(view) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            capsule.frame = bounds.insetBy(dx: 3, dy: 3)
            capsule.layer.cornerRadius = min(capsule.bounds.width, capsule.bounds.height) / 2
        }
    }

    func makeUIView(context: Context) -> Control { Control(frame: CGRect(origin: .zero, size: size)) }

    func updateUIView(_ control: Control, context: Context) {
        control.onTap = action
        control.icon.tintColor = UIColor(color)
        control.capsule.backgroundColor = UIColor(background)
        let enabled = enabled && context.environment.isEnabled
        control.isEnabled = enabled
        control.accessibilityLabel = label
        control.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        guard control.editing != editing,
            let image = UIImage(
                systemName: editing ? "checkmark" : "paperplane.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: editing ? 19 : 18, weight: editing ? .bold : .regular))
        else {
            return
        }
        // Swapped at once, as the SwiftUI image did.
        control.icon.image = image
        control.editing = editing
        control.setNeedsLayout()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? { size }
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

/// Sends the dictation once it is transcribed: the paper plane on a filled circle in the microphone's slot, a spinner
/// while the transcription it started runs.
struct ComposerDictationSendButton: UIViewRepresentable {
    let phase: VoiceDictation.Phase
    let sending: Bool
    let color: Color
    let background: Color
    let action: () -> Void

    static let size = CGSize(width: 40, height: 40)

    final class Control: ComposerRowControl {
        let circle = UIView(frame: CGRect(origin: .zero, size: ComposerDictationSendButton.size))
        let icon = UIImageView(
            image: UIImage(systemName: "paperplane.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)))
        let spinner = UIActivityIndicatorView(style: .medium)

        override init(frame: CGRect) {
            super.init(frame: frame)
            disabledAlpha = 0.4
            circle.layer.cornerRadius = 20
            spinner.center = CGPoint(x: 20, y: 20)
            spinner.hidesWhenStopped = true
            for view in [circle, icon, spinner] { content.addSubview(view) }
        }
    }

    func makeUIView(context: Context) -> Control { Control(frame: CGRect(origin: .zero, size: Self.size)) }

    func updateUIView(_ control: Control, context: Context) {
        control.onTap = action
        control.icon.tintColor = UIColor(color)
        control.spinner.color = UIColor(color)
        control.circle.backgroundColor = UIColor(background)
        control.icon.isHidden = sending
        if sending { control.spinner.startAnimating() } else { control.spinner.stopAnimating() }
        // Disabled until it records. While sending it only stops taking touches, so the press fades back over the spinner.
        control.isEnabled = phase == .recording || sending
        control.isUserInteractionEnabled = phase == .recording
        control.accessibilityLabel =
            sending ? String(localized: "Sending dictated message") : String(localized: "Send dictated message")
        control.accessibilityTraits = phase == .recording ? .button : [.button, .notEnabled]
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? { Self.size }
}
