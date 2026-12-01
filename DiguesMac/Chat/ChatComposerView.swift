import AppKit
import Chatmail

@MainActor
func chatButton(_ symbol: String, _ label: String, target: AnyObject?, action: Selector) -> NSButton {
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage()
    let button = NSButton(image: image, target: target, action: action)
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.toolTip = label
    button.setAccessibilityLabel(label)
    return button
}

@MainActor
final class ChatComposerView: NSView, NSTextViewDelegate {
    func setAccent(_ color: NSColor) {
        accent = color
        cancel.contentTintColor = color
        update()
    }
    private var accent = NSColor.controlAccentColor
    /// Attach and the voice/send button float beside a glass field, 12 from the edges and 10 apart.
    private static let edge: CGFloat = 12
    private static let gap: CGFloat = 10
    private static let button: CGFloat = 40
    private let attachGlass = NSGlassEffectView()
    private let fieldGlass = NSGlassEffectView()
    private let primaryGlass = NSGlassEffectView()
    private let primaryBox = NSView()
    // An opaque disc over the glass: a tinted glass view made the whole pane vanish in window snapshots.
    private let primaryFill = NSView()
    private let field = FlippedView()
    private let store: ChatStore
    private(set) var buffer: ChatComposition?
    private let voice = ChatVoiceRecorder()
    let editor = ChatEditor(usingTextLayoutManager: false)
    private let scroll = NSScrollView()
    private let accessory = NSTextField(labelWithString: "")
    private let reason = NSTextField(labelWithString: "")
    private lazy var attach = chatButton("paperclip", String(localized: "Attach"), target: self, action: #selector(chooseFiles))
    private lazy var emoji = chatButton("face.smiling", String(localized: "Emoji"), target: self, action: #selector(chooseEmoji))
    private lazy var primary = chatButton(
        "mic", String(localized: "Record voice message"), target: self, action: #selector(submit))
    private lazy var cancel = chatButton(
        "xmark.circle.fill", String(localized: "Cancel"), target: self, action: #selector(cancelMode))
    private lazy var retry = NSButton(title: String(localized: "Retry"), target: self, action: #selector(retryPending))
    private var loop: ObservationLoop?
    private var incoming: Task<Void, Never>?
    private var pendingSources: [ChatAttachmentSource] = []
    private var alert: NSAlert?
    private var enabled = false
    private var accessoryHeight: CGFloat = 0
    private var errorHeight: CGFloat = 0
    var onResize: (() -> Void)?
    var onEscape: (() -> Bool)?
    var onSend: (() -> Void)?
    var stopPlayback: (() -> Void)?
    private var localError: String?
    override var isFlipped: Bool { true }

    init(store: ChatStore) {
        self.store = store
        super.init(frame: .zero)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.font = MacTypography.body
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.drawsBackground = false
        editor.textContainerInset = CGSize(width: 0, height: 12)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = .width
        editor.delegate = self
        editor.setAccessibilityLabel(String(localized: "Write a message…"))
        editor.send = { [weak self] in self?.sendText() }
        editor.editLast = { [weak self] in self?.editLast() ?? false }
        editor.escape = { [weak self] in self?.escape() ?? false }
        editor.importFiles = { [weak self] in self?.stage($0) }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = editor
        accessory.font = .systemFont(ofSize: 12, weight: .medium)
        accessory.lineBreakMode = .byTruncatingTail
        accessory.maximumNumberOfLines = 1
        reason.font = .systemFont(ofSize: 11)
        reason.textColor = .systemRed
        reason.lineBreakMode = .byTruncatingTail
        retry.bezelStyle = .accessoryBarAction
        attachGlass.contentView = attach
        fieldGlass.contentView = field
        for glass in [attachGlass, fieldGlass, primaryGlass] { glass.cornerRadius = Self.button / 2 }
        primaryFill.wantsLayer = true
        primaryFill.layer?.cornerRadius = Self.button / 2
        for child in [primaryGlass, primaryFill, primary] { primaryBox.addSubview(child) }
        for child in [attachGlass, fieldGlass, primaryBox] { addSubview(child) }
        for button in [attach, emoji, primary] {
            button.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        }
        for child in [scroll, emoji, accessory, cancel, retry, reason] { field.addSubview(child) }
    }

    required init?(coder: NSCoder) { nil }

    func bind() {
        guard buffer == nil else { return }
        buffer = ChatComposition.open(store)
        loop = ObservationLoop { [weak self] in self?.update() }
    }

    private func update() {
        guard let buffer else { return }
        buffer.seedDraftIfReady()
        enabled = store.chat?.canSend == true && store.hasReadDraft
        if editor.string != buffer.input { editor.string = buffer.input; editor.needsDisplay = true }
        var label: String?
        var retryVisible = false
        if buffer.needsDraftReview {
            label = String(localized: "The saved draft changed while you were editing.")
            retryVisible = true
        } else if voice.phase == .recording {
            let time = BubbleFormat.duration(seconds: voice.seconds)
            label = String(localized: "Recording \(time)")
        } else if voice.phase == .requesting {
            label = String(localized: "Connecting microphone…")
        } else if !buffer.attachments.isEmpty, alert == nil {
            label = buffer.attachments.map(\.filename).joined(separator: ", ")
            retryVisible = true
        } else if let failure = buffer.failedText {
            label = failure.text; retryVisible = true
        } else if let message = buffer.edit {
            label = String(localized: "Edit message") + "   " + MessageMarkup.preview(message.text)
        } else if let message = buffer.reply {
            label = (message.overrideSenderName ?? message.sender.displayName) + "   " + MessageMarkup.preview(message.text)
        }
        let error = localError ?? voice.error ?? buffer.error ?? (store.historyReadError == nil ? store.error : nil)
        reason.stringValue = error ?? ""
        reason.toolTip = error
        reason.isHidden = error == nil
        errorHeight = error == nil ? 0 : 22
        accessoryHeight = label == nil ? 0 : 30
        accessory.stringValue = label ?? ""
        accessory.isHidden = label == nil
        cancel.isHidden = label == nil || buffer.needsDraftReview
        retry.title =
            buffer.needsDraftReview || (buffer.error == nil && !buffer.attachments.isEmpty)
            ? String(localized: "Review") : String(localized: "Retry")
        retry.isHidden = !retryVisible
        retry.isEnabled = !buffer.sending
        editor.isEditable = enabled && !buffer.needsDraftReview && voice.phase == .idle
        attach.isEnabled = editor.isEditable && !buffer.sending && buffer.edit == nil
        emoji.isEnabled = editor.isEditable
        primary.isEnabled = enabled && !buffer.needsDraftReview && !buffer.sending && voice.phase != .requesting
        let image: String, title: String
        if voice.phase == .recording {
            image = "stop.fill"; title = String(localized: "Stop and preview")
        } else if buffer.edit != nil {
            image = "checkmark"; title = String(localized: "Save edit")
        } else if buffer.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            image = "mic"; title = String(localized: "Record voice message")
        } else {
            image = "paperplane.fill"; title = String(localized: "Send")
        }
        // Empty: plain glass with the microphone; anything to send or save: the accent fill.
        let filled = image != "mic"
        primaryFill.isHidden = !filled
        primaryFill.layer?.backgroundColor = accent.cgColor
        primary.contentTintColor = filled ? .white : .secondaryLabelColor
        attach.contentTintColor = .secondaryLabelColor
        emoji.contentTintColor = .secondaryLabelColor
        primary.image = NSImage(systemSymbolName: image, accessibilityDescription: title)
        primary.toolTip = title
        primary.setAccessibilityLabel(title)
        needsLayout = true
        onResize?()
    }

    private func fieldWidth(_ width: CGFloat) -> CGFloat {
        max(60, width - 2 * (Self.edge + Self.button + Self.gap))
    }

    /// The field grows with the text up to half the pane; the composer is the field plus 12 below it.
    func height(for width: CGFloat, paneHeight: CGFloat) -> CGFloat {
        guard enabled else { return 0 }
        let textWidth = fieldWidth(width) - 14 - 40
        if editor.frame.width != textWidth { editor.setFrameSize(CGSize(width: textWidth, height: max(40, editor.frame.height))) }
        var used: CGFloat = 0
        if let container = editor.textContainer, let layout = editor.layoutManager {
            layout.ensureLayout(for: container)
            used = layout.usedRect(for: container).height
            if !layout.extraLineFragmentRect.isEmpty { used = max(used, layout.extraLineFragmentRect.maxY) }
        }
        return max(Self.button, min(ceil(used) + 24, paneHeight / 2)) + accessoryHeight + errorHeight + Self.edge
    }

    override func layout() {
        super.layout()
        let side = Self.button, bottom = bounds.height - Self.edge
        attachGlass.frame = CGRect(x: Self.edge, y: bottom - side, width: side, height: side)
        primaryBox.frame = CGRect(x: bounds.width - Self.edge - side, y: bottom - side, width: side, height: side)
        for child in [primaryGlass, primaryFill, primary] { child.frame = primaryBox.bounds }
        let width = fieldWidth(bounds.width)
        fieldGlass.frame = CGRect(x: attachGlass.frame.maxX + Self.gap, y: 0, width: width, height: bottom)
        let textTop = errorHeight + accessoryHeight
        reason.frame = CGRect(x: 14, y: 6, width: width - 28, height: 16)
        accessory.frame = CGRect(x: 14, y: errorHeight + 8, width: max(1, width - (retry.isHidden ? 50 : 116)), height: 18)
        cancel.frame = CGRect(x: width - 38, y: errorHeight + 3, width: 28, height: 26)
        retry.frame = CGRect(x: width - 104, y: errorHeight + 2, width: 60, height: 28)
        scroll.frame = CGRect(x: 14, y: textTop, width: width - 14 - 40, height: max(side, bottom - textTop))
        emoji.frame = CGRect(x: width - 38, y: bottom - side + 2, width: 32, height: 36)
    }

    func textDidChange(_ notification: Notification) {
        buffer?.setInput(editor.string)
        editor.needsDisplay = true
        onResize?()
    }

    func focus() { if enabled { window?.makeFirstResponder(editor) } }

    func typeFromHistory(_ event: NSEvent) -> Bool {
        guard enabled, editor.isEditable, let window, window.makeFirstResponder(editor) else { return false }
        editor.keyDown(with: event)
        return true
    }

    private func editLast() -> Bool {
        guard let message = store.messages.last(where: { $0.isOutgoing && $0.id > 0 && $0.viewType == "Text" }) else {
            return false
        }
        edit(message)
        return true
    }

    func edit(_ message: ChatMessage) {
        guard editor.isEditable else { return }
        buffer?.edit(message); update(); focus()
    }

    func reply(_ message: ChatMessage) {
        guard editor.isEditable else { return }
        buffer?.setReply(message); update(); focus()
    }

    private func escape() -> Bool {
        if buffer?.edit != nil || buffer?.reply != nil || buffer?.failedText != nil || buffer?.attachments.isEmpty == false
            || voice.phase != .idle
        {
            cancelMode()
            return true
        }
        return onEscape?() ?? false
    }

    @objc private func cancelMode() {
        if voice.phase != .idle {
            voice.discard()
        } else if buffer?.attachments.isEmpty == false {
            buffer?.discardAttachments()
        } else if buffer?.failedText != nil {
            buffer?.dismissFailedText()
        } else if buffer?.edit != nil {
            buffer?.edit(nil)
        } else {
            buffer?.setReply(nil)
        }
        localError = nil
        update()
        focus()
    }

    private func sendText() {
        guard enabled, !editor.hasMarkedText(), let buffer, !buffer.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        if buffer.edit == nil { onSend?() }
        buffer.sendText()
        update()
    }

    @objc private func submit() {
        guard enabled, let buffer else { return }
        localError = nil
        if voice.phase == .recording {
            if let file = voice.finish() { buffer.stage([file]); confirmAttachments() }
        } else if editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, buffer.edit == nil {
            stopPlayback?()
            voice.start { [weak self] recording in
                buffer.stage([recording])
                self?.confirmAttachments()
            }
        } else {
            sendText()
        }
    }

    @objc private func retryPending() {
        if let buffer, buffer.needsDraftReview, let window, alert == nil {
            let sheet = NSAlert()
            sheet.messageText = String(localized: "Which draft do you want to keep?")
            let saved = [store.draftReply?.text, store.draft].compactMap { $0 }.joined(separator: "\n")
            let edits = [buffer.reply?.text, buffer.text].compactMap { $0 }.joined(separator: "\n")
            sheet.informativeText = String(localized: "Saved draft:\n\(saved)\n\nYour edits:\n\(edits)")
            sheet.addButton(withTitle: String(localized: "Cancel"))
            sheet.addButton(withTitle: String(localized: "Keep My Edits"))
            sheet.addButton(withTitle: String(localized: "Use Saved Draft"))
            alert = sheet
            sheet.beginSheetModal(for: window) { [weak self] response in
                guard let self, self.alert === sheet else { return }
                self.alert = nil
                if response == .alertSecondButtonReturn { buffer.resolveDraft(keepingEdits: true) }
                if response == .alertThirdButtonReturn { buffer.resolveDraft(keepingEdits: false) }
                self.focus()
            }
        } else if buffer?.attachments.isEmpty == false {
            confirmAttachments()
        } else {
            buffer?.retryText()
        }
    }

    @objc private func chooseEmoji() {
        guard editor.isEditable else { return }
        let menu = NSMenu()
        let rows = ["😀 😃 😄 😁 😅 😂 🥰 😍", "😊 😉 😎 🤔 😮 😢 🙌 👋", "👍 👎 👏 🙏 💪 ❤️ 🔥 🎉"]
        let cell: CGFloat = 32
        let grid = NSView(frame: NSRect(x: 0, y: 0, width: 8 * cell + 16, height: CGFloat(rows.count) * cell + 8))
        for (rowIndex, row) in rows.enumerated() {
            for (column, character) in row.split(separator: " ").enumerated() {
                let button = NSButton(title: String(character), target: self, action: #selector(insertEmoji(_:)))
                button.isBordered = false
                button.font = .systemFont(ofSize: 20)
                button.frame = NSRect(
                    x: 8 + CGFloat(column) * cell, y: 4 + CGFloat(rows.count - 1 - rowIndex) * cell, width: cell, height: cell)
                grid.addSubview(button)
            }
        }
        let choices = NSMenuItem()
        choices.view = grid
        menu.addItem(choices)
        menu.addItem(.separator())
        let more = menu.addItem(
            withTitle: String(localized: "Emoji & Symbols…"), action: #selector(openCharacterPalette), keyEquivalent: "")
        more.target = self
        menu.popUp(positioning: nil, at: NSPoint(x: emoji.bounds.midX, y: emoji.bounds.maxY), in: emoji)
    }

    @objc private func insertEmoji(_ button: NSButton) {
        button.enclosingMenuItem?.menu?.cancelTracking()
        guard editor.isEditable else { return }
        focus()
        editor.insertText(button.title, replacementRange: editor.hasMarkedText() ? editor.markedRange() : editor.selectedRange())
    }

    @objc private func openCharacterPalette() {
        focus()
        NSApp.orderFrontCharacterPalette(nil)
    }

    @objc private func chooseFiles() {
        guard enabled, let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] result in
            if result == .OK { self?.stage(panel.urls.map(ChatAttachmentSource.file)) }
        }
    }

    func stage(_ sources: [ChatAttachmentSource]) {
        guard enabled, !sources.isEmpty, let buffer, !buffer.sending, buffer.edit == nil, alert == nil else { return }
        pendingSources += sources
        guard incoming == nil else { return }
        incoming = Task { [weak self] in
            guard let self else { return }
            defer { self.incoming = nil }
            while !pendingSources.isEmpty && !Task.isCancelled {
                let batch = pendingSources
                pendingSources.removeAll()
                do {
                    let staged = try await ChatAttachmentSource.stage(batch)
                    guard !Task.isCancelled, window != nil else {
                        await ChatAttachmentSource.discard(staged)
                        return
                    }
                    buffer.stage(staged)
                } catch {
                    guard !Task.isCancelled else { return }
                    localError = error.localizedDescription
                    update()
                }
            }
            if !Task.isCancelled { confirmAttachments() }
        }
    }

    private func confirmAttachments() {
        guard let buffer, !buffer.attachments.isEmpty, let window, alert == nil else { return }
        let sheet = NSAlert()
        sheet.messageText = String(localized: "Send attachments?")
        sheet.informativeText = buffer.attachments.map(\.filename).joined(separator: "\n")
        sheet.addButton(withTitle: String(localized: "Send"))
        sheet.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(string: buffer.caption)
        field.frame.size = CGSize(width: 300, height: 24)
        field.placeholderString = String(localized: "Caption")
        sheet.accessoryView = field
        alert = sheet
        update()
        sheet.beginSheetModal(for: window) { [weak self] response in
            guard let self, self.alert === sheet else { return }
            self.alert = nil
            if response == .alertFirstButtonReturn {
                self.onSend?()
                buffer.sendAttachments(caption: field.stringValue)
            } else {
                buffer.discardAttachments()
            }
            self.focus()
        }
    }

    func leave() {
        loop?.cancel()
        loop = nil
        pendingSources.removeAll()
        incoming?.cancel()
        voice.discard()
        if let sheet = alert {
            alert = nil
            window?.endSheet(sheet.window, returnCode: .cancel)
        }
        buffer?.leave()
        buffer = nil
    }

    isolated deinit { incoming?.cancel(); loop?.cancel() }
}
