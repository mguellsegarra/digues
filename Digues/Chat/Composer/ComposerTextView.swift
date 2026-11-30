import SwiftUI
import UIKit

/// UIKit text view for the composer: SwiftUI's TextField can't switch to the emoji keyboard or cap growth
/// at a fixed line count with a 0.1 s height transition.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    /// Show the system emoji keyboard instead of the user's current one (the smiley toggle).
    @Binding var emoji: Bool
    var textColor: UIColor
    var tint: UIColor

    /// At most 12 lines, then the field scrolls.
    static let maxLines = 12
    static let font = UIFont.systemFont(ofSize: DiguesTypography.defaultBaseSize)
    /// 40pt minimum field height around one line of 17pt text.
    static let insets = UIEdgeInsets(top: 9.5, left: 12, bottom: 9.5, right: 4)
    /// Lines are a fixed 20pt with 1pt between them (a 21pt pitch).
    static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 20
        style.maximumLineHeight = 20
        style.lineSpacing = 1
        style.paragraphSpacing = 1
        return style
    }()

    func makeUIView(context: Context) -> InputView {
        let view = InputView()
        view.delegate = context.coordinator
        view.font = Self.font
        view.typingAttributes = [.font: Self.font, .paragraphStyle: Self.paragraph]
        view.backgroundColor = .clear
        view.textContainerInset = Self.insets
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        view.accessibilityLabel = "Message"
        return view
    }

    func updateUIView(_ view: InputView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            view.attributedText = NSAttributedString(string: text, attributes: [.font: Self.font, .paragraphStyle: Self.paragraph])
        }
        view.textColor = textColor
        view.tintColor = tint
        if view.wantsEmoji != emoji {
            view.wantsEmoji = emoji
            if view.isFirstResponder { view.reloadInputViews() }
        }
        // Defer: becoming first responder during a SwiftUI update re-enters the keyboard layout.
        if focused != view.isFirstResponder {
            DispatchQueue.main.async {
                if focused, view.window != nil, !view.isFirstResponder { view.becomeFirstResponder() }
                else if !focused, view.isFirstResponder { view.resignFirstResponder() }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: InputView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let maxHeight = 21 * CGFloat(Self.maxLines) + Self.insets.top + Self.insets.bottom
        let scrolls = fitting > maxHeight + 0.5
        if view.isScrollEnabled != scrolls {
            DispatchQueue.main.async { view.isScrollEnabled = scrolls }
        }
        return CGSize(width: width, height: max(DiguesMetrics.Composer.rowHeight, min(ceil(fitting), ceil(maxHeight))))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        init(_ parent: ComposerTextView) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            // Field growth animates with a 0.1 s ease-in-out layout transition.
            withAnimation(.easeInOut(duration: 0.1)) { parent.text = view.text }
        }

        func textViewDidBeginEditing(_ view: UITextView) { if !parent.focused { parent.focused = true } }

        func textViewDidEndEditing(_ view: UITextView) {
            if parent.focused { parent.focused = false }
            if parent.emoji { parent.emoji = false }
        }
    }

    final class InputView: UITextView {
        var wantsEmoji = false {
            didSet {
                guard wantsEmoji != oldValue else { return }
                // The system now treats emoji as the current keyboard; hand back the one the user had.
                if wantsEmoji { previous = super.textInputMode } else { restoring = previous; context += 1 }
            }
        }
        private var previous: UITextInputMode?
        private var restoring: UITextInputMode?
        private var context = 0

        // UIKit keeps showing emoji when asked for the mode it already considers current; a new context rebuilds it.
        override var textInputContextIdentifier: String? { "dev.ondori.Digues.composer.\(context)" }

        override var textInputMode: UITextInputMode? {
            if wantsEmoji, let mode = UITextInputMode.activeInputModes.first(where: { $0.primaryLanguage == "emoji" }) {
                return mode
            }
            return restoring ?? super.textInputMode
        }

        override func resignFirstResponder() -> Bool {
            // The keyboard reads textInputMode lazily, so the hand-back holds until editing ends.
            restoring = nil
            return super.resignFirstResponder()
        }

        // Keep the field's own scroll at the caret once it's capped; it starts at the top when it first overflows.
        override var isScrollEnabled: Bool {
            didSet { if isScrollEnabled, oldValue != isScrollEnabled { scrollRangeToVisible(selectedRange) } }
        }
    }
}
