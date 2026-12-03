import SwiftUI
import UIKit

/// What takes the keyboard's place: the user's keyboard or the GIF, sticker and emoji panel.
enum ComposerKeyboard { case text, panel }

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
    var stickerPanel: StickerPanel
    /// Images pasted into the field; nil leaves the paste to the text view (an edit can't gain an attachment).
    var onPasteMedia: (([NSItemProvider]) -> Void)?
    /// Width of the buttons the field runs under on its right, so its scroll bar sits at the bar's edge, above them.
    var trailingOverlap: CGFloat = 0

    /// At most 12 lines, then the field scrolls.
    static let maxLines = 12
    /// The placeholder's font (`DiguesTypography.composerInput`) at the current text size.
    static func font(_ dynamicTypeSize: DynamicTypeSize) -> UIFont {
        .systemFont(ofSize: DiguesTypography.composerInput().pointSize(for: dynamicTypeSize))
    }
    /// 40pt minimum field height around one line of 17pt text.
    static let insets = UIEdgeInsets(top: 9.5, left: 12, bottom: 9.5, right: 4)
    /// Lines are a fixed 20pt with 1pt between them (a 21pt pitch) at the default text size.
    static func lineHeight(_ font: UIFont) -> CGFloat {
        (20 * font.pointSize / DiguesTypography.defaultBaseSize).rounded()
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
        let font = Self.font(context.environment.dynamicTypeSize)
        view.font = font
        view.baseFont = font
        view.typingAttributes = Self.attributes(font)
        view.backgroundColor = .clear
        view.textContainerInset = Self.insets
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        view.accessibilityLabel = String(localized: "Message")
        return view
    }

    func updateUIView(_ view: InputView, context: Context) {
        context.coordinator.parent = self
        view.onPasteMedia = onPasteMedia
        let font = Self.font(context.environment.dynamicTypeSize)
        view.tintColor = tint
        var inset = Self.insets
        inset.right += trailingOverlap
        if view.textContainerInset != inset { view.textContainerInset = inset }
        view.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: 10, left: 0, bottom: DiguesMetrics.Composer.rowHeight, right: 4)
        if view.text != text || view.markupColor != textColor || view.baseFont != font
            || view.inlineSearch != inlineSearch || view.accentColor != tint || view.mentions != mentions
        {
            if view.text != text || view.baseFont != font {
                view.baseFont = font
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
        var panelContent = stickerPanel
        panelContent.onInsert = { [weak view] in view?.insertText($0) }
        panelContent.onDelete = { [weak view] in view?.deleteBackward() }
        context.coordinator.panel.rootView = panelContent
        let panel = keyboard == .panel ? context.coordinator.panelView(width: view.window?.bounds.width ?? 0) : nil
        panel?.isUserInteractionEnabled = !inputPaused
        if view.inputView !== panel {
            view.inputView = panel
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
        let maxHeight = Self.maxHeight(Self.font(context.environment.dynamicTypeSize))
        return CGSize(width: width, height: max(DiguesMetrics.Composer.rowHeight, min(ceil(fitting), ceil(maxHeight))))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        let panel: UIHostingController<StickerPanel>
        /// The system keyboard's last height, so the sticker panel takes exactly its room; until one has shown, a
        /// typical portrait height.
        private var keyboardHeight: CGFloat = 336
        var appliedInsert: UUID?
        private var observer: NSObjectProtocol?

        init(_ parent: ComposerTextView) {
            self.parent = parent
            panel = UIHostingController(rootView: parent.stickerPanel)
            super.init()
            observer = NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, end.height > 100
                else { return }
                MainActor.assumeIsolated { self?.keyboardHeight = end.height }
            }
        }

        isolated deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        /// The panel in a keyboard-styled input view of the keyboard's height. Built at the window's width: the paged
        /// panel lays out its saved page in the first pass, and a zero width there would land on the first page.
        func panelView(width: CGFloat) -> UIInputView {
            if let host = panel.view.superview as? UIInputView {
                if host.frame.height != keyboardHeight { host.frame.size.height = keyboardHeight }
                return host
            }
            let host = UIInputView(frame: CGRect(x: 0, y: 0, width: width, height: keyboardHeight), inputViewStyle: .keyboard)
            panel.view.backgroundColor = .clear
            panel.view.frame = host.bounds
            panel.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.addSubview(panel.view)
            return host
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            !parent.inputPaused
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            let selected = view.selectedRange.length > 0
            if parent.hasSelection != selected { parent.hasSelection = selected }
            updateMention(view)
        }

        private func updateMention(_ view: UITextView) {
            let query =
                view.markedTextRange == nil && view.selectedRange.length == 0
                ? MentionRoster.query(in: view.text, caret: view.selectedRange.location) : nil
            if parent.mention != query { parent.mention = query }
        }

        func textViewDidChange(_ view: UITextView) {
            (view as? InputView)?.restyle()
            // Field growth animates with a 0.1 s ease-in-out layout transition.
            withAnimation(.easeInOut(duration: 0.1)) { parent.text = view.text }
            updateMention(view)
        }

        /// A Format submenu next to the system edit actions while text is selected.
        func textView(_ view: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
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

        func textViewDidBeginEditing(_ view: UITextView) { if !parent.focused { parent.focused = true } }

        func textViewDidEndEditing(_ view: UITextView) {
            if parent.focused { parent.focused = false }
            if parent.keyboard != .text { parent.keyboard = .text }
        }
    }

    final class InputView: UITextView {
        var markupColor: UIColor = .label
        var accentColor: UIColor = .tintColor
        var inlineSearch = false
        var mentions = MentionRoster()
        /// The plain text font at the current text size; `font` reads back whatever the markup left at the start.
        var baseFont = UIFont.systemFont(ofSize: DiguesTypography.defaultBaseSize)

        /// Restyles the markup; skipped while the keyboard is composing (marked text), which a restyle would break.
        func restyle() {
            guard markedTextRange == nil else { return }
            let font = baseFont
            // The scaled composer font set by updateUIView carries the current text size.
            MessageMarkup.style(
                textStorage, base: font.pointSize, textColor: markupColor,
                paragraph: ComposerTextView.paragraph(font))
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
            var range = trimmed(selectedRange)
            guard range.length > 0 else { return }
            let m = (marker as NSString).length
            let outer = NSRange(location: range.location - m, length: range.length + 2 * m)
            if range.location >= m, NSMaxRange(outer) <= text16.length,
                text16.substring(with: NSRange(location: outer.location, length: m)) == marker,
                text16.substring(with: NSRange(location: NSMaxRange(range), length: m)) == marker
            {
                edit(outer, text16.substring(with: range), select: NSRange(location: outer.location, length: range.length))
                return
            }
            let inner = text16.substring(with: range)
            if range.length > 2 * m, inner.hasPrefix(marker), inner.hasSuffix(marker) {
                range = NSRange(location: range.location + m, length: range.length - 2 * m)
                edit(
                    NSRange(location: range.location - m, length: range.length + 2 * m), text16.substring(with: range),
                    select: NSRange(location: range.location - m, length: range.length))
                return
            }
            edit(range, marker + inner + marker, select: NSRange(location: range.location + m, length: range.length))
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
            let range = selectedRange
            let inner = text16.substring(with: range)
            if inner.hasPrefix("```\n"), inner.hasSuffix("\n```") {
                let code = String(inner.dropFirst(4).dropLast(4))
                edit(range, code, select: NSRange(location: range.location, length: (code as NSString).length))
                return
            }
            let before = range.location > 0 && text16.character(at: range.location - 1) != 0x0A ? "\n" : ""
            let after = NSMaxRange(range) < text16.length && text16.character(at: NSMaxRange(range)) != 0x0A ? "\n" : ""
            let block = before + "```\n" + inner + "\n```" + after
            edit(range, block, select: NSRange(location: range.location + (before as NSString).length + 4, length: range.length))
        }

        func askForLink() {
            let range = trimmed(selectedRange)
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

        /// The selection without the spaces at its ends: markers must touch the words.
        private func trimmed(_ range: NSRange) -> NSRange {
            var r = range
            while r.length > 0, [0x20, 0x0A, 0x09].contains(text16.character(at: r.location)) { r.location += 1; r.length -= 1 }
            while r.length > 0, [0x20, 0x0A, 0x09].contains(text16.character(at: NSMaxRange(r) - 1)) { r.length -= 1 }
            return r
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

        // Scrolling stays on (toggling it left a stale content size that sprang back); below the cap the text fits,
        // so drop any offset a line break made before the field grew.
        override func layoutSubviews() {
            super.layoutSubviews()
            if contentSize.height <= bounds.height + 0.5, contentOffset.y != 0 { contentOffset.y = 0 }
        }
    }
}

private extension UIViewController {
    var topPresented: UIViewController { presentedViewController?.topPresented ?? self }
}
