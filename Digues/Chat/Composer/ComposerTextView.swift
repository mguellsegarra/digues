import SwiftUI
import UIKit

/// What takes the keyboard's place: the user's keyboard, the GIF, sticker and emoji panel, or the attachment keyboard.
enum ComposerKeyboard { case text, panel, attachments }

struct MentionInsert: Equatable {
    let id = UUID()
    let range: NSRange
    let text: String
}

/// UIKit text view for the composer: SwiftUI's TextField can't swap the keyboard for the panel, or cap growth
/// at a fixed line count with a 0.1 s height transition.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var keyboard: ComposerKeyboard
    @Binding var hasSelection: Bool
    /// The `@name` being typed at the caret.
    @Binding var mention: MentionRoster.Query?
    /// Replaces a typed `@query` with a picked member; each new value is applied once.
    var mentionInsert: MentionInsert?
    var textColor: UIColor
    var tint: UIColor
    /// Whether `@gif ` / `@pic ` starts an inline search here (not while editing or recording).
    var inlineSearch = false
    /// Members whose `@name` is drawn in the accent colour while typed.
    var mentions = MentionRoster()
    var inputPaused = false
    /// Drawn under the composer by `ComposerLift` while `keyboard` is `.panel`.
    var stickerPanel: StickerPanel
    /// Drawn under the composer by `ComposerLift` while `keyboard` is `.attachments`.
    var attachmentKeyboard: AttachmentKeyboardConfig?
    /// Images pasted into the field; nil leaves the paste to the text view (an edit can't gain an attachment).
    var onPasteMedia: (([NSItemProvider]) -> Void)?
    /// Width of the buttons the field runs under on its right, so its scroll bar sits at the bar's edge, above them.
    var trailingOverlap: CGFloat = 0

    /// At most 12 lines, then the field scrolls.
    static let maxLines = 12
    /// Curve used when typing wraps or unwraps a line, shared with `ComposerLift` and `ChatHistoryView`.
    static let heightCurve: HistoryInsetCurve = .easeInOut(duration: 0.1)
    /// The placeholder's font (`DiguesTypography.composerInput`) at the current text size.
    static func font(_ dynamicTypeSize: DynamicTypeSize, family: ModernFontFamily? = nil) -> UIFont {
        let size = DiguesTypography.composerInput().pointSize(for: dynamicTypeSize)
        if let family {
            return ModernFont.uiFont(size: size, family: family)
        }
        return .systemFont(ofSize: size)
    }
    /// 40pt minimum field height around one line of 17pt text.
    static let insets = UIEdgeInsets(top: 9.5, left: 12, bottom: 9.5, right: 4)
    /// Lines are a fixed 20pt with 1pt between them (a 21pt pitch) at the default text size.
    static func lineHeight(_ font: UIFont) -> CGFloat {
        (20 * font.pointSize / DiguesTypography.defaultBaseSize).rounded()
    }

    /// The empty field's height: one line and its insets, never under the 40pt row.
    static func singleLineHeight(_ font: UIFont) -> CGFloat {
        max(DiguesMetrics.Composer.rowHeight, lineHeight(font) + insets.top + insets.bottom)
    }

    /// The field's height at `maxLines`; longer text scrolls inside it.
    static func maxHeight(_ font: UIFont) -> CGFloat {
        (lineHeight(font) + 1) * CGFloat(maxLines) + insets.top + insets.bottom
    }

    static func paragraph(_ font: UIFont) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight(font)
        style.maximumLineHeight = lineHeight(font)
        style.lineSpacing = 1
        style.paragraphSpacing = 1
        return style
    }

    static func attributes(_ font: UIFont) -> [NSAttributedString.Key: Any] {
        [.font: font, .paragraphStyle: paragraph(font)]
    }

    func makeUIView(context: Context) -> InputView {
        let view = InputView()
        view.delegate = context.coordinator
        let family = context.environment.modernFontFamily
        let font = Self.font(context.environment.dynamicTypeSize, family: family)
        view.font = font
        view.baseFont = font
        view.fontFamily = family
        view.typingAttributes = Self.attributes(font)
        view.backgroundColor = .clear
        view.textContainerInset = Self.insets
        view.textContainer.lineFragmentPadding = 0
        // Under the status bar with the panel expanded, the bar's edge blur would fog the field's own text.
        view.topEdgeEffect.isHidden = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        view.accessibilityLabel = String(localized: "Message")
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: InputView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.dock = context.environment.composerPanelDock
        view.onPasteMedia = onPasteMedia
        view.inputPaused = inputPaused
        let family = context.environment.modernFontFamily
        let font = Self.font(context.environment.dynamicTypeSize, family: family)
        view.tintColor = tint
        var inset = Self.insets
        inset.right += trailingOverlap
        if view.textContainerInset != inset { view.textContainerInset = inset }
        view.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: 10, left: 0, bottom: Self.singleLineHeight(font), right: 4)
        if view.text != text || view.markupColor != textColor || view.baseFont != font || view.fontFamily != family
            || view.inlineSearch != inlineSearch || view.accentColor != tint || view.mentions != mentions
        {
            context.coordinator.isUpdating = true
            defer { context.coordinator.isUpdating = false }
            if view.text != text || view.baseFont != font || view.fontFamily != family {
                view.baseFont = font
                view.fontFamily = family
                view.font = font
                view.typingAttributes = Self.attributes(font)
                view.attributedText = NSAttributedString(string: text, attributes: Self.attributes(font))
            }
            view.markupColor = textColor
            view.inlineSearch = inlineSearch
            view.mentions = mentions
            view.accentColor = tint
            view.restyle()
        }
        if let dock = context.environment.composerPanelDock {
            if keyboard == .panel {
                var panel = stickerPanel
                panel.onInsert = { [weak view] in view?.insertText($0) }
                panel.onDelete = { [weak view] in view?.deleteBackward() }
                dock.update(.stickers(panel), paused: inputPaused)
            } else if keyboard == .attachments, let attachmentKeyboard {
                dock.update(.attachments(attachmentKeyboard), paused: inputPaused)
            }
        }
        // The panels are drawn under the composer; an empty input view only sends the keyboard away and keeps the caret.
        let input = keyboard != .text ? context.coordinator.noKeyboard : nil
        if view.inputView !== input {
            view.inputView = input
            if view.isFirstResponder { view.reloadInputViews() }
        }
        if let insert = mentionInsert, insert.id != context.coordinator.appliedInsert {
            context.coordinator.appliedInsert = insert.id
            // Deferred like focus: the edit writes the text binding back.
            DispatchQueue.main.async { view.replace(insert) }
        }
        // Defer: becoming first responder during a SwiftUI update re-enters the keyboard layout.
        if focused != view.isFirstResponder {
            DispatchQueue.main.async {
                if focused, view.window != nil, !view.isFirstResponder {
                    view.becomeFirstResponder()
                } else if !focused, view.isFirstResponder {
                    _ = view.resignFirstResponder()
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: InputView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let font = Self.font(context.environment.dynamicTypeSize, family: context.environment.modernFontFamily)
        let maxHeight = Self.maxHeight(font)
        let height = max(Self.singleLineHeight(font), min(ceil(fitting), ceil(maxHeight)))
        context.coordinator.lastMeasuredHeight = height
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: ComposerTextView
        weak var dock: ComposerPanelDock?
        let noKeyboard = UIView()
        var appliedInsert: UUID?
        var lastMeasuredHeight: CGFloat = 0
        var isUpdating = false
        /// Set on touch-down while a panel shows: that tap only brings the keyboard back, without the caret's menu.
        private var tapLeavesPanel = false

        init(_ parent: ComposerTextView) { self.parent = parent }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            !parent.inputPaused
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard !isUpdating else { return }
            let selected = view.selectedRange.length > 0
            if parent.hasSelection != selected { parent.hasSelection = selected }
            updateMention(view)
        }

        private func updateMention(_ view: UITextView) {
            let query =
                parent.inlineSearch && view.markedTextRange == nil && view.selectedRange.length == 0
                ? MentionRoster.query(in: view.text, caret: view.selectedRange.location) : nil
            if parent.mention != query { parent.mention = query }
        }

        func textViewDidChange(_ view: UITextView) {
            (view as? InputView)?.restyle()
            // Only animate layout when the field's line count changes, so ordinary keystrokes don't leak transactions.
            let width = view.bounds.width
            let newHeight: CGFloat
            if width > 0, let input = view as? InputView {
                let fitting = input.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
                let font = input.baseFont
                newHeight = max(
                    ComposerTextView.singleLineHeight(font), min(ceil(fitting), ceil(ComposerTextView.maxHeight(font))))
            } else {
                newHeight = lastMeasuredHeight
            }
            let heightChanged = lastMeasuredHeight > 0 && abs(newHeight - lastMeasuredHeight) > 0.5
            lastMeasuredHeight = newHeight
            let animates =
                heightChanged && !UIAccessibility.isReduceMotionEnabled && PowerSaving.shared.allows(.interfaceEffects)
            if animates {
                dock?.animateNextHeight(ComposerTextView.heightCurve)
                withAnimation(ComposerTextView.heightCurve.animation) { parent.text = view.text }
            } else {
                parent.text = view.text
            }
            updateMention(view)
        }

        /// A Format submenu next to the system edit actions while text is selected.
        func textView(_ view: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            // An empty menu isn't shown; a selection over the panel keeps its menu.
            if tapLeavesPanel, range.length == 0 {
                tapLeavesPanel = false
                return UIMenu(children: [])
            }
            guard range.length > 0, let view = view as? InputView else { return nil }
            func item(_ title: String.LocalizationValue, _ apply: @escaping (InputView) -> Void) -> UIAction {
                UIAction(title: String(localized: title)) { [weak view] _ in if let view { apply(view) } }
            }
            let format = UIMenu(
                title: String(localized: "Format"),
                children: [
                    item("Quote") { $0.toggleQuote() },
                    item("Spoiler") { $0.toggle("||") },
                    item("Bold") { $0.toggle("**") },
                    item("Italic") { $0.toggle("_") },
                    item("Monospace") { $0.toggle("`") },
                    item("Link") { $0.askForLink() },
                    item("Strikethrough") { $0.toggle("~~") },
                    item("Code") { $0.toggleCodeBlock() },
                ])
            var actions = suggestedActions
            actions.insert(format, at: min(1, actions.count))
            return UIMenu(children: actions)
        }

        /// A tap on the field over a panel brings the keyboard back, as it would over any other input view.
        @objc func tapped() { if parent.focused, parent.keyboard != .text { parent.keyboard = .text } }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            tapLeavesPanel = parent.focused && parent.keyboard != .text
            return true
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer)
            -> Bool
        { true }

        func textViewDidBeginEditing(_ view: UITextView) { if !parent.focused { parent.focused = true } }

        func textViewDidEndEditing(_ view: UITextView) {
            tapLeavesPanel = false
            if parent.focused { parent.focused = false }
            if parent.keyboard != .text { parent.keyboard = .text }
        }
    }

    final class InputView: UITextView {
        var markupColor: UIColor = .label
        var accentColor: UIColor = .tintColor
        var inlineSearch = false
        var inputPaused = false
        var mentions = MentionRoster()
        /// The plain text font at the current text size; `font` reads back whatever the markup left at the start.
        var baseFont = UIFont.systemFont(ofSize: DiguesTypography.defaultBaseSize)
        var fontFamily: ModernFontFamily?

        /// Keeps first responder (and the keyboard) while the recording bar covers the field, unlike `isUserInteractionEnabled = false`.
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            !inputPaused && super.point(inside: point, with: event)
        }

        /// Restyles the markup; skipped while the keyboard is composing (marked text), which a restyle would break.
        func restyle() {
            guard markedTextRange == nil else { return }
            let font = baseFont
            // The scaled composer font set by updateUIView carries the current text size.
            MessageMarkup.style(
                textStorage, base: font.pointSize, textColor: markupColor,
                paragraph: ComposerTextView.paragraph(font), family: fontFamily)
            if inlineSearch, let query = InlineQuery.parse(text) {
                textStorage.addAttribute(
                    .foregroundColor, value: accentColor, range: NSRange(location: 0, length: query.kind.rawValue.utf16.count + 1)
                )
            }
            for mention in mentions.spans(in: text) {
                textStorage.addAttribute(.foregroundColor, value: accentColor, range: mention.range)
            }
            var attributes = ComposerTextView.attributes(font)
            attributes[.foregroundColor] = markupColor
            typingAttributes = attributes
        }

        var onPasteMedia: (([NSItemProvider]) -> Void)?

        // `hasImages` checks the types only; reading the contents here would raise the paste prompt on every menu.
        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(paste(_:)), onPasteMedia != nil, UIPasteboard.general.hasImages { return true }
            return super.canPerformAction(action, withSender: sender)
        }

        override func paste(_ sender: Any?) {
            if let onPasteMedia, UIPasteboard.general.hasImages { return onPasteMedia(UIPasteboard.general.itemProviders) }
            let markup = MessageMarkup.pastedMarkup()
            let enabled = UserDefaults.standard.bool(forKey: PastedLinkCleaner.preferenceKey)
            guard
                let source = markup ?? (enabled ? UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString : nil),
                let range = selectedTextRange
            else { return super.paste(sender) }
            let pasted = enabled ? PastedLinkCleaner.clean(source, filter: TrackingFilterStore.shared.filter) : source
            if markup == nil && pasted == source { return super.paste(sender) }
            replace(range, withText: pasted)
            delegate?.textViewDidChange?(self)
        }

        // MARK: Format menu

        private var text16: NSString { text as NSString }

        /// Wraps the selection in `marker`, or unwraps it when the markers are already there.
        func toggle(_ marker: String) {
            guard let change = ComposerMarkup.toggle(marker, in: text16, selection: selectedRange) else { return }
            edit(change.range, change.replacement, select: change.selection)
        }

        /// `> ` in front of every selected line, or off again when they all have it.
        func toggleQuote() {
            let lines = text16.lineRange(for: selectedRange)
            var body = text16.substring(with: lines)
            let newline = body.hasSuffix("\n")
            if newline { body.removeLast() }
            let rows = body.components(separatedBy: "\n")
            let quoted = rows.allSatisfy { $0.hasPrefix(">") }
            let result = rows.map { row in
                quoted ? String(row.dropFirst(row.hasPrefix("> ") ? 2 : 1)) : "> " + row
            }.joined(separator: "\n")
            edit(
                lines, result + (newline ? "\n" : ""),
                select: NSRange(location: lines.location, length: (result as NSString).length))
        }

        /// A fenced block on lines of its own around the selection.
        func toggleCodeBlock() {
            guard let change = ComposerMarkup.code(in: text16, selection: selectedRange) else { return }
            edit(change.range, change.replacement, select: change.selection)
        }

        func askForLink() {
            let range = ComposerMarkup.trimmed(selectedRange, in: text16)
            guard range.length > 0, let presenter = window?.rootViewController?.topPresented else { return }
            let label = text16.substring(with: range)
            let alert = UIAlertController(title: String(localized: "Add Link"), message: label, preferredStyle: .alert)
            alert.addTextField { field in
                field.placeholder = "https://"
                field.keyboardType = .URL
                field.autocapitalizationType = .none
                field.autocorrectionType = .no
            }
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            alert.addAction(
                UIAlertAction(title: String(localized: "Add"), style: .default) { [weak self, weak alert] _ in
                    guard let self, var address = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespaces),
                        !address.isEmpty
                    else { return }
                    if !address.contains(":") { address = "https://" + address }
                    guard let url = URL(string: address), MessageLinks.isAllowedExternal(url) else { return }
                    let link = "[" + label + "](" + url.absoluteString + ")"
                    self.edit(range, link, select: NSRange(location: range.location + (link as NSString).length, length: 0))
                })
            presenter.present(alert, animated: true)
        }

        /// The `@query` the user typed becomes the member's `@name `, with the caret after it.
        func replace(_ insert: MentionInsert) {
            guard NSMaxRange(insert.range) <= text16.length, text16.character(at: insert.range.location) == 0x40 else { return }
            edit(
                insert.range, insert.text,
                select: NSRange(location: insert.range.location + (insert.text as NSString).length, length: 0))
        }

        /// One undoable replacement, then the new selection.
        private func edit(_ range: NSRange, _ replacement: String, select: NSRange) {
            guard let start = position(from: beginningOfDocument, offset: range.location),
                let end = position(from: start, offset: range.length),
                let textRange = textRange(from: start, to: end)
            else { return }
            replace(textRange, withText: replacement)
            selectedRange = select
            delegate?.textViewDidChange?(self)
        }

        /// True while the text fits inside the max-line cap, so the field grows instead of scrolling.
        var fitsWithoutScrolling: Bool {
            contentSize.height <= ceil(ComposerTextView.maxHeight(baseFont)) + 0.5
        }
        private var wasFitting = true

        // Prevent UITextView from scrolling the first line out of view before SwiftUI animates the new height in.
        override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
            guard !fitsWithoutScrolling else { return }
            super.scrollRectToVisible(rect, animated: animated)
        }

        override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
            if !isTracking, !isDragging, !isDecelerating, fitsWithoutScrolling, contentOffset.y != 0 {
                super.setContentOffset(CGPoint(x: contentOffset.x, y: 0), animated: false)
                return
            }
            super.setContentOffset(contentOffset, animated: animated)
        }

        override var contentOffset: CGPoint {
            get { super.contentOffset }
            set {
                if !isTracking, !isDragging, !isDecelerating, fitsWithoutScrolling, newValue.y != 0 {
                    super.contentOffset = CGPoint(x: newValue.x, y: 0)
                    return
                }
                super.contentOffset = newValue
            }
        }

        // Scrolling stays on (toggling it left a stale content size that sprang back); below the cap the text fits,
        // so drop any offset a line break made before the field grew. Once text crosses the cap, reveal the caret in
        // case UIKit requested the scroll before TextKit 2 updated `contentSize`.
        override func layoutSubviews() {
            super.layoutSubviews()
            let fitting = fitsWithoutScrolling
            let crossedCap = wasFitting && !fitting
            wasFitting = fitting
            if contentSize.height <= bounds.height + 0.5, contentOffset.y != 0 { contentOffset.y = 0 }
            if crossedCap, isFirstResponder { scrollRangeToVisible(selectedRange) }
        }
    }
}

private extension UIViewController {
    var topPresented: UIViewController { presentedViewController?.topPresented ?? self }
}
