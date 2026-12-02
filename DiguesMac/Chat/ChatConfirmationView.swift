import AppKit

/// An in-pane confirmation keeps the conversation accessible while the user decides.
@MainActor
final class ChatConfirmationView: NSView {
    private let question = NSTextField(wrappingLabelWithString: "")
    private let cancel = NSButton(title: String(localized: "Cancel"), target: nil, action: nil)
    private let confirm = NSButton()
    private let glass = NSGlassEffectView.chatChrome()
    private var accepted: (() -> Void)?
    var onDismiss: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        question.font = MacTypography.body
        cancel.target = self
        cancel.action = #selector(dismiss)
        cancel.keyEquivalent = "\u{1b}"
        confirm.target = self
        confirm.action = #selector(submit)
        confirm.bezelStyle = .push
        confirm.hasDestructiveAction = true
        confirm.contentTintColor = .systemRed
        glass.cornerRadius = 20
        for child in [glass, question, cancel, confirm] { addSubview(child) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func show(_ title: String, action: String, accepted: @escaping () -> Void) {
        self.accepted = accepted
        question.stringValue = title
        setAccessibilityLabel(title)
        confirm.title = action
        isHidden = false
        needsLayout = true
        superview?.needsLayout = true
        window?.makeFirstResponder(cancel)
    }

    private func textWidth(_ width: CGFloat) -> CGFloat {
        max(30, width - cancel.fittingSize.width - confirm.fittingSize.width - 72)
    }

    func height(at width: CGFloat) -> CGFloat {
        guard !isHidden else { return 0 }
        let text = question.sizeThatFits(NSSize(width: textWidth(width), height: CGFloat.greatestFiniteMagnitude))
        return max(44, ceil(text.height) + 16) + 12
    }

    override func layout() {
        super.layout()
        // A glass card 12 from the sides and the bottom, like the composer it replaces.
        glass.frame = CGRect(x: 12, y: 0, width: bounds.width - 24, height: bounds.height - 12)
        let w = bounds.width - 12, center = glass.frame.midY
        let width = textWidth(bounds.width)
        let text = question.sizeThatFits(NSSize(width: width, height: bounds.height))
        question.frame = CGRect(x: 26, y: floor(center - text.height / 2), width: width, height: ceil(text.height))
        let right = confirm.fittingSize, left = cancel.fittingSize
        confirm.frame = CGRect(
            x: w - 12 - right.width, y: floor(center - right.height / 2), width: right.width, height: right.height)
        cancel.frame = CGRect(
            x: confirm.frame.minX - 8 - left.width, y: floor(center - left.height / 2), width: left.width, height: left.height)
    }

    @objc func dismiss() {
        guard !isHidden else { return }
        accepted = nil
        isHidden = true
        superview?.needsLayout = true
        onDismiss?()
    }

    @objc private func submit() {
        let action = accepted
        dismiss()
        action?()
    }
}
