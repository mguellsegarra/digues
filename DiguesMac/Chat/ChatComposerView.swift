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
    private static let edge: CGFloat = 12
    private static let gap: CGFloat = 10
    private static let button: CGFloat = 40
    private static let textInset: CGFloat = 5
    private static let textLeft: CGFloat = 14
    private let attachGlass = NSGlassEffectView.chatChrome()
    private let fieldGlass = NSGlassEffectView.chatChrome()
    private let primaryGlass = NSGlassEffectView.chatChrome()
    private let primaryBox = NSView()
    // An opaque disc over the glass: a tinted glass view made the whole pane vanish in window snapshots.
    private let primaryFill = NSView()
    private let field = ChatComposerField()
    private let store: ChatStore
    private(set) var buffer: ChatComposition?
    private let voice = ChatVoiceRecorder()
    let editor = ChatEditor(usingTextLayoutManager: false)
    private let scroll = OverlayScrollView()
    private let accessory = NSTextField(labelWithString: "")
    private let cardClip = FlippedView()
    private let card = ChatComposerAccessoryView()
    private lazy var capsule = ChatComposerSendCapsule(target: self, action: #selector(sendText))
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
    private var statusHeight: CGFloat = 0
    private var errorHeight: CGFloat = 0
    private var lastPaneSize: CGSize?
    private var textHeight: CGFloat = 26
    var onResize: (() -> Void)?
    var onJump: ((Int) -> Void)?
    var onEscape: (() -> Bool)?
    var onSend: (() -> Void)?
    var stopPlayback: (() -> Void)?
    private var localError: String?
    override var isFlipped: Bool { true }
    private var canAnimate: Bool {
        window?.isVisible == true && !inLiveResize && !isHiddenOrHasHiddenAncestor
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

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
        editor.textContainerInset = CGSize(width: 0, height: Self.textInset)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = .width
        editor.delegate = self
        editor.setAccessibilityLabel(String(localized: "Write a message…"))
        editor.send = { [weak self] in self?.sendText() }
        editor.escape = { [weak self] in self?.escape() ?? false }
        editor.importFiles = { [weak self] in self?.stage($0) }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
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
        field.onResize = { [weak self] in
            self?.needsLayout = true
            self?.onResize?()
        }
        cardClip.clipsToBounds = true
        cardClip.addSubview(card)
        card.onDismiss = { [weak self] in self?.dismissCard() }
        card.onOpen = { [weak self] in
            guard let self, let target = buffer?.edit ?? buffer?.reply else { return }
            onJump?(target.id)
        }
        for glass in [attachGlass, fieldGlass, primaryGlass] { glass.cornerRadius = Self.button / 2 }
        primaryBox.wantsLayer = true
        primaryFill.wantsLayer = true
        primaryFill.layer?.cornerRadius = Self.button / 2
        for child in [primaryGlass, primaryFill, primary] { primaryBox.addSubview(child) }
        for child in [attachGlass, primaryBox, fieldGlass] { addSubview(child) }
        for button in [attach, emoji, primary] {
            button.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        }
        for child in [scroll, emoji, cardClip, capsule, accessory, cancel, retry, reason] { field.addSubview(child) }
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
        }
        let error = localError ?? voice.error ?? buffer.error ?? (store.historyReadError == nil ? store.error : nil)
        reason.stringValue = error ?? ""
        reason.toolTip = error
        reason.isHidden = error == nil
        errorHeight = error == nil ? 0 : 22
        statusHeight = label == nil ? 0 : 30
        accessory.stringValue = label ?? ""
        accessory.isHidden = label == nil
        cancel.isHidden = label == nil || buffer.needsDraftReview
        retry.title =
            buffer.needsDraftReview || (buffer.error == nil && !buffer.attachments.isEmpty)
            ? String(localized: "Review") : String(localized: "Retry")
        retry.isHidden = !retryVisible
        retry.isEnabled = !buffer.sending
        if let message = buffer.edit ?? buffer.reply {
            card.show(message, editing: buffer.edit != nil, accent: accent)
        }
        editor.isEditable = enabled && !buffer.needsDraftReview && voice.phase == .idle
        attach.isEnabled = editor.isEditable && !buffer.sending && buffer.edit == nil
        emoji.isEnabled = editor.isEditable
        let ready = enabled && !buffer.needsDraftReview && !buffer.sending && voice.phase != .requesting
        let editing = buffer.edit != nil
        let hasText = !buffer.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let sends = voice.phase == .idle && (editing || hasText)
        capsule.isEnabled = ready && sends && hasText
        primary.isEnabled = ready && !sends
        capsule.show(
            symbol: editing ? "checkmark" : "paperplane.fill",
            label: editing ? String(localized: "Save edit") : String(localized: "Send"), accent: accent)
        capsule.setShown(sends, animated: canAnimate && lastPaneSize != nil)
        let recording = voice.phase == .recording
        let title = recording ? String(localized: "Stop and preview") : String(localized: "Record voice message")
        primaryFill.isHidden = !recording
        primaryFill.layer?.backgroundColor = accent.cgColor
        primary.contentTintColor = recording ? .white : .secondaryLabelColor
        attach.contentTintColor = .secondaryLabelColor
        emoji.contentTintColor = .secondaryLabelColor
        primary.image = NSImage(systemSymbolName: recording ? "stop.fill" : "mic", accessibilityDescription: title)
        primary.toolTip = title
        primary.setAccessibilityLabel(title)
        needsLayout = true
        onResize?()
    }

    private func fieldWidth(_ width: CGFloat) -> CGFloat {
        max(60, width - 2 * (Self.edge + Self.button + Self.gap))
    }

    /// The capsule's slot (4 + 40 + 6) equals the 10 + 40 the field gains, so the text never rewraps when it appears.
    private func textWidth(_ width: CGFloat) -> CGFloat { fieldWidth(width) - Self.textLeft - Self.button }

    func height(for width: CGFloat, paneHeight: CGFloat) -> CGFloat {
        guard enabled else { lastPaneSize = nil; return 0 }
        let textWidth = textWidth(width)
        if editor.frame.width != textWidth { editor.setFrameSize(CGSize(width: textWidth, height: editor.frame.height)) }
        var used: CGFloat = 0
        if let container = editor.textContainer, let layout = editor.layoutManager {
            layout.ensureLayout(for: container)
            used = layout.usedRect(for: container).height
            if !layout.extraLineFragmentRect.isEmpty { used = max(used, layout.extraLineFragmentRect.maxY) }
        }
        textHeight = ceil(used) + 2 * Self.textInset + (editor.string.isEmpty ? 2 : 0)
        let textSlot = min(max(textHeight, Self.button), floor(paneHeight / 2) + 50)
        let paneSize = CGSize(width: width, height: paneHeight)
        field.resize(
            text: textSlot,
            card: buffer?.edit != nil || buffer?.reply != nil ? ChatComposerAccessoryView.height + 10 : 0,
            notice: statusHeight + errorHeight,
            send: capsule.isShown ? Self.gap + Self.button : 0,
            animated: canAnimate && lastPaneSize == paneSize)
        lastPaneSize = paneSize
        return field.textSlot + field.cardSpace + field.noticeSpace + Self.edge
    }

    override func layout() {
        super.layout()
        let side = Self.button, bottom = max(0, bounds.height - Self.edge)
        attachGlass.frame = CGRect(x: Self.edge, y: bottom - side, width: side, height: side)
        primaryBox.frame = CGRect(x: bounds.width - Self.edge - side, y: bottom - side, width: side, height: side)
        primaryBox.alphaValue = 1 - field.sendSpace / (Self.gap + side)
        primaryBox.isHidden = field.sendSpace >= Self.gap + side
        for child in [primaryGlass, primaryFill, primary] { child.frame = primaryBox.bounds }
        let width = fieldWidth(bounds.width) + field.sendSpace
        fieldGlass.frame = CGRect(x: attachGlass.frame.maxX + Self.gap, y: 0, width: width, height: bottom)
        let statusTop = field.noticeSpace - statusHeight
        reason.frame = CGRect(x: 14, y: statusTop - errorHeight + 6, width: width - 28, height: 16)
        accessory.frame = CGRect(x: 14, y: statusTop + 8, width: max(1, width - (retry.isHidden ? 50 : 116)), height: 18)
        cancel.frame = CGRect(x: width - 38, y: statusTop + 3, width: 28, height: 26)
        retry.frame = CGRect(x: width - 104, y: statusTop + 2, width: 60, height: 28)
        let clipHeight = min(field.textSlot, textHeight)
        let slotTop = bottom - field.textSlot
        scroll.frame = CGRect(
            x: Self.textLeft, y: slotTop + floor((field.textSlot - clipHeight) / 2), width: textWidth(bounds.width),
            height: clipHeight)
        let overflows = textHeight > field.textSlot
        if scroll.hasVerticalScroller != overflows { scroll.hasVerticalScroller = overflows }
        let cardHeight = ChatComposerAccessoryView.height
        cardClip.frame = CGRect(x: 5, y: field.noticeSpace, width: width - 8, height: field.cardSpace)
        cardClip.isHidden = field.cardSpace == 0
        card.frame = CGRect(x: 0, y: field.cardSpace - 5 - cardHeight, width: cardClip.bounds.width, height: cardHeight)
        emoji.frame = CGRect(x: fieldWidth(bounds.width) - side, y: bottom - side, width: side, height: side)
        let capsuleSize = ChatComposerSendCapsule.size, inset = ChatComposerSendCapsule.inset
        // The glass grows to meet the send button; its flight never crosses the emoji button.
        let expandedWidth = fieldWidth(bounds.width) + Self.gap + side
        capsule.frame = CGRect(
            x: expandedWidth - inset - capsuleSize.width, y: bottom - inset - capsuleSize.height, width: capsuleSize.width,
            height: capsuleSize.height)
    }

    func textDidChange(_ notification: Notification) {
        buffer?.setInput(editor.string)
        editor.needsDisplay = true
        update()
    }

    func focus() { if enabled { window?.makeFirstResponder(editor) } }

    func typeFromHistory(_ event: NSEvent) -> Bool {
        guard enabled, editor.isEditable, let window, window.makeFirstResponder(editor) else { return false }
        editor.keyDown(with: event)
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

    func stepReply(older: Bool) -> Bool {
        guard editor.isEditable, editor.string.isEmpty, let buffer, buffer.edit == nil else { return false }
        let candidates = store.messages.lazy.filter { $0.id > 0 && !$0.isInfo }
        let target: ChatMessage?
        if let current = buffer.reply {
            // A saved reply can point outside the loaded page. Use the same timestamp and id ordering as the history.
            let key = (current.sortTimestamp, current.id)
            target =
                older
                ? candidates.last { ($0.sortTimestamp, $0.id) < key }
                : candidates.first { ($0.sortTimestamp, $0.id) > key }
        } else {
            target = older ? candidates.last : nil
        }
        guard let target else { return buffer.reply != nil }
        reply(target)
        onJump?(target.id)
        return true
    }

    func escape() -> Bool {
        guard !editor.hasMarkedText() else { return false }
        guard let buffer else { return onEscape?() ?? false }
        if buffer.edit != nil {
            cancelEdit()
        } else if onEscape?() == true {
            return true
        } else if voice.phase != .idle || !buffer.attachments.isEmpty || buffer.failedText != nil {
            cancelMode()
        } else if buffer.reply != nil, editor.string.isEmpty {
            dismissCard()
        } else {
            return false
        }
        return true
    }

    @objc private func cancelMode() {
        if voice.phase != .idle {
            voice.discard()
        } else if buffer?.attachments.isEmpty == false {
            buffer?.discardAttachments()
        } else {
            buffer?.dismissFailedText()
        }
        localError = nil
        update()
        focus()
    }

    private func dismissCard() {
        if buffer?.edit != nil { cancelEdit(); return }
        guard let buffer, buffer.reply != nil else { return }
        buffer.setReply(nil)
        update()
        focus()
    }

    private func cancelEdit() {
        guard let buffer, let message = buffer.edit, alert == nil else { return }
        guard buffer.input != message.text else {
            buffer.edit(nil)
            update()
            focus()
            return
        }
        guard let window else { return }
        let sheet = NSAlert()
        sheet.messageText = String(localized: "Discard all changes?")
        sheet.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        sheet.addButton(withTitle: String(localized: "Discard")).hasDestructiveAction = true
        alert = sheet
        sheet.beginSheetModal(for: window) { [weak self] response in
            guard let self, self.alert === sheet else { return }
            self.alert = nil
            if response == .alertSecondButtonReturn, self.buffer === buffer, buffer.edit?.id == message.id {
                buffer.edit(nil)
                self.update()
            }
            self.focus()
        }
    }

    @objc private func sendText() {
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
            let blobs = await store.blobDirectory()
            while !pendingSources.isEmpty && !Task.isCancelled {
                let batch = pendingSources
                pendingSources.removeAll()
                do {
                    let staged = try await ChatAttachmentSource.stage(batch, blobDirectory: blobs)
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
        lastPaneSize = nil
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
