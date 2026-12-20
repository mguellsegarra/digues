import AppKit
import Chatmail
import UniformTypeIdentifiers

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

func shortcutTip(_ label: String, _ key: String) -> String {
    String(localized: "\(label) (\(key))", comment: "Button tooltip with its keyboard shortcut")
}

@MainActor
final class ChatComposerView: NSView, NSTextViewDelegate, NSPopoverDelegate {
    func setAccent(_ color: NSColor) {
        accent = color
        editor.insertionPointColor = color
        autocomplete.accent = color
        voicePanel.accent = color
        cancel.contentTintColor = color
        update()
    }
    private(set) var accent = SidebarColors.initial.accent
    private static let edge: CGFloat = 12
    private static let gap: CGFloat = 10
    private static let button: CGFloat = 40
    private static let textInset: CGFloat = 5
    private static let textLeft: CGFloat = 14
    private final class PreparationIndicator: NSProgressIndicator {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private let preparation = PreparationIndicator()
    private let attachGlass = NSGlassEffectView.chatChrome()
    private let fieldGlass = NSGlassEffectView.chatChrome()
    private let primaryGlass = NSGlassEffectView.chatChrome()
    private let primaryBox = NSView()
    // An opaque disc over the glass: a tinted glass view made the whole pane vanish in window snapshots.
    private let primaryFill = NSView()
    private let field = ChatComposerField()
    private let store: ChatStore
    private(set) var buffer: ChatComposition?
    private let voice: ChatVoiceRecorder
    private let dictation = ChatVoiceDictation()
    private lazy var voicePanel = ChatVoicePanel(recorder: voice)
    var hasVoiceSession: Bool { voice.phase != .idle || dictation.isActive }
    let autocomplete = ChatAutocompleteView()
    var mentions = MentionRoster() { didSet { updateAutocomplete() } }
    let editor = ChatEditor(usingTextLayoutManager: false)
    private let scroll = OverlayScrollView()
    private let accessory = NSTextField(labelWithString: "")
    private let cardClip = FlippedView()
    private let linkCard = ChatComposerAccessoryView()
    private let card = ChatComposerAccessoryView()
    private lazy var capsule = ChatComposerSendCapsule(target: self, action: #selector(sendText))
    private let reason = NSTextField(labelWithString: "")
    private lazy var attach = chatButton(
        "paperclip", String(localized: "Attach"), target: self, action: #selector(attachmentMenu))
    private lazy var emoji = chatButton("face.smiling", String(localized: "Emoji"), target: self, action: #selector(chooseEmoji))
    private lazy var dictate = chatButton(
        "waveform", String(localized: "Dictate message"), target: self, action: #selector(toggleDictation))
    private let dictationLabel = NSTextField(labelWithString: "")
    private let dictationSpinner = NSProgressIndicator()
    private let primary = ChatMicrophoneButton()
    private lazy var cancel = chatButton(
        "xmark.circle.fill", String(localized: "Cancel"), target: self, action: #selector(cancelMode))
    private lazy var retry = NSButton(title: String(localized: "Retry"), target: self, action: #selector(retryPending))
    private var loop: ObservationLoop?
    private var incoming: Task<Void, Never>?
    private var pendingSources: [(sources: [ChatAttachmentSource], mode: ChatAttachmentSource.Mode)] = []
    private var cameraSheet: ChatCameraSheet?
    private var mediaPopover: NSPopover?
    private var attachmentSheet: ChatAttachmentSheet?
    var onShareLocation: (() -> Void)?
    private var alert: NSAlert?
    var canStage: Bool {
        enabled && !hasVoiceSession && buffer?.sending == false && buffer?.edit == nil && buffer?.needsDraftReview == false
            && alert == nil && attachmentSheet == nil && window?.attachedSheet == nil
    }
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
            && !PowerSaving.reducesMotion
    }

    init(store: ChatStore, voice: ChatVoiceRecorder = ChatVoiceRecorder()) {
        self.voice = voice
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
        autocomplete.onResize = { [weak self] in self?.onResize?() }
        autocomplete.onSuggestion = { [weak self] query, item in
            guard let self, editor.isEditable, !editor.hasMarkedText(),
                MentionRoster.query(in: editor.string, caret: editor.selectedRange().location) == query
            else { return }
            let token: String
            switch item {
            case .search(let kind): token = kind.rawValue
            case .member(let member): token = member.token
            // shortcut: the Mac composer doesn't offer bot commands yet, add them when the Mac gets `/`.
            case .command: return
            }
            var range = query.range
            let text = editor.string as NSString
            if NSMaxRange(range) < text.length, text.character(at: NSMaxRange(range)) == 0x20 { range.length += 1 }
            focus()
            editor.insertText("@\(token) ", replacementRange: range)
        }
        autocomplete.onEmoji = { [weak self] range, emoji in
            guard let self, editor.isEditable, !editor.hasMarkedText(),
                case .emoji(range, let hits) = ChatAutocompleteView.Content.forInput(
                    editor.string, selection: editor.selectedRange(), roster: mentions, allowsSearch: false),
                hits.contains(emoji)
            else { return }
            focus()
            editor.insertText(emoji, replacementRange: range)
            EmojiCatalog.noteUsed(emoji, store.linkPreviewDefaults)
        }
        autocomplete.onResult = { [weak self] query, result in
            guard let self, let buffer, editor.isEditable, InlineQuery.parse(buffer.input) == query else { return }
            MentionUsage.noteInline(query.kind, accountId: store.accountId, store.linkPreviewDefaults)
            buffer.sendInline(result, kind: query.kind)
            onSend?()
            focus()
            update()
        }
        autocomplete.onSticker = { [weak self] sticker in
            guard let self, let buffer, canStage, editor.isEditable, buffer.attachments.isEmpty else { return }
            let file = URL(fileURLWithPath: StickerLibrary.shared.path(sticker))
            buffer.sendSticker(
                OutgoingAttachment(url: file, viewtype: "Sticker", filename: sticker.fileName), clearsText: true)
            StickerLibrary.shared.noteSent(sticker)
            onSend?()
            focus()
            update()
        }
        if StickerLibrary.shared.packs.isEmpty { StickerLibrary.shared.reload() }
        editor.complete = { [weak self] in self?.autocomplete.handle($0) ?? false }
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
        preparation.style = .spinning
        preparation.controlSize = .small
        preparation.isDisplayedWhenStopped = false
        attach.addSubview(preparation)

        fieldGlass.contentView = field
        field.onResize = { [weak self] in
            self?.needsLayout = true
            self?.onResize?()
        }
        cardClip.clipsToBounds = true
        cardClip.addSubview(card)
        cardClip.addSubview(linkCard)
        linkCard.onDismiss = { [weak self] in
            self?.buffer?.link.dismiss()
            self?.update()
            self?.focus()
        }
        card.onDismiss = { [weak self] in self?.dismissCard() }
        card.onOpen = { [weak self] in
            guard let self, let target = buffer?.edit ?? buffer?.reply else { return }
            onJump?(target.id)
        }
        for glass in [attachGlass, fieldGlass, primaryGlass] { glass.cornerRadius = Self.button / 2 }
        primary.target = self
        primary.action = #selector(activateMicrophone)
        primary.isBordered = false
        primary.imagePosition = .imageOnly
        primary.beginHold = { [weak self] in self?.beginVoice(locked: false) == true }
        primary.cancelHold = { [weak voice] in voice?.cancelHold() }
        primary.drag = { [weak voice] distance, velocity in voice?.drag(distance, releaseVelocity: velocity) }
        primary.overLock = { [weak self] point in self?.voicePanel.containsLock(point) == true }
        primary.lock = { [weak voice] in voice?.lock() }
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Lock recording"), action: #selector(startLocked), keyEquivalent: "").target =
            self
        primary.menu = menu
        let symbols = NSMenu()
        symbols.addItem(
            withTitle: String(localized: "Emoji & Symbols…"), action: #selector(openCharacterPalette), keyEquivalent: ""
        ).target = self
        emoji.menu = symbols
        voice.onSend = { [weak self] file in
            guard let self, enabled, let buffer, !buffer.needsDraftReview, !buffer.sending, buffer.attachments.isEmpty else {
                return false
            }
            onSend?()
            buffer.stage([file])
            buffer.sendAttachments(caption: "")
            return true
        }
        voice.player.onError = { [weak voice] message in voice?.error = message }
        primaryBox.wantsLayer = true
        primaryFill.wantsLayer = true
        primaryFill.layer?.cornerRadius = Self.button / 2
        for child in [primaryGlass, primaryFill, primary] { primaryBox.addSubview(child) }
        for child in [attachGlass, primaryBox, fieldGlass] { addSubview(child) }
        dictationLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        dictationLabel.textColor = .labelColor
        dictationLabel.isHidden = true
        dictationSpinner.style = .spinning
        dictationSpinner.controlSize = .small
        dictationSpinner.isDisplayedWhenStopped = false
        for button in [attach, emoji, dictate, primary] {
            button.symbolConfiguration = .init(pointSize: 17, weight: .regular)
        }
        for child in [
            scroll, emoji, dictate, dictationLabel, dictationSpinner, cardClip, capsule, accessory, cancel, retry, reason,
            voicePanel,
        ] {
            field.addSubview(child)
        }
    }

    required init?(coder: NSCoder) { nil }

    func bind() {
        guard buffer == nil else { return }
        let buffer = ChatComposition.open(store)
        self.buffer = buffer
        buffer.liveVoice = voice
        if let recording = buffer.takeVoice() { voice.restore(recording) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(previewPreferenceChanged), name: UserDefaults.didChangeNotification,
            object: store.linkPreviewDefaults)

        loop = ObservationLoop { [weak self] in self?.update() }
    }

    @objc nonisolated private func previewPreferenceChanged() {
        Task { @MainActor [weak self] in
            guard let self, enabled, let buffer else { return }
            buffer.link.update(buffer.typedURL)
        }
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
        } else if !buffer.attachments.isEmpty, alert == nil, attachmentSheet == nil,
            !buffer.sending || buffer.attachments.first?.viewtype != "Voice"
        {
            label = buffer.attachments.map(\.filename).joined(separator: ", ")
            retryVisible = true
        } else if let failure = buffer.failedText {
            label = failure.text; retryVisible = true
        }
        let error =
            localError ?? voice.error ?? dictation.error ?? buffer.error ?? (store.historyReadError == nil ? store.error : nil)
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
        retry.toolTip = retry.title
        cancel.toolTip = shortcutTip(String(localized: "Cancel"), "⎋")
        retry.isHidden = !retryVisible
        retry.isEnabled = !buffer.sending
        buffer.link.update(enabled ? buffer.typedURL : nil)
        if let url = buffer.link.displayedURL {
            let image = buffer.link.preview?.imageFile.map { LinkPreviewStore.directory.appending(path: $0).path }
            linkCard.show(url: url, preview: buffer.link.preview, imagePath: image, accent: accent)
        }
        if let message = buffer.edit ?? buffer.reply {
            card.show(
                message, editing: buffer.edit != nil, accent: accent, fragment: buffer.edit == nil ? buffer.replyFragment : nil)
        }
        let dictating = dictation.isActive
        let recording = voice.showsPanel
        editor.isEditable = enabled && !buffer.needsDraftReview && voice.phase == .idle && !dictating
        scroll.isHidden = recording || dictating
        emoji.isHidden = recording || dictating
        let showDictate =
            TranscriptionSettings.shared.dictationEnabled && !recording && buffer.edit == nil
            && (dictating || (editor.isEditable && InlineQuery.parse(editor.string) == nil))
        dictate.isHidden = !showDictate
        dictate.isEnabled = enabled && !buffer.sending && dictation.phase != .transcribing && dictation.phase != .starting
        if dictation.phase == .recording {
            dictate.image = NSImage(
                systemSymbolName: "checkmark.circle.fill", accessibilityDescription: String(localized: "Finish dictation"))
            dictate.contentTintColor = accent
            dictate.toolTip = String(localized: "Finish dictation")
            dictate.setAccessibilityLabel(String(localized: "Finish dictation"))
            dictationLabel.stringValue = BubbleFormat.duration(seconds: dictation.elapsed)
            dictationLabel.isHidden = false
            dictationSpinner.stopAnimation(nil)
        } else if dictation.phase == .transcribing || dictation.phase == .starting {
            dictate.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: String(localized: "Dictate message"))
            dictate.contentTintColor = .secondaryLabelColor
            dictationLabel.stringValue =
                dictation.phase == .starting ? String(localized: "Starting…") : String(localized: "Transcribing…")
            dictationLabel.isHidden = false
            dictationSpinner.startAnimation(nil)
        } else {
            dictate.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: String(localized: "Dictate message"))
            dictate.contentTintColor = accent
            dictate.toolTip = String(localized: "Dictate message")
            dictate.setAccessibilityLabel(String(localized: "Dictate message"))
            dictationLabel.isHidden = true
            dictationSpinner.stopAnimation(nil)
        }
        let preparing = incoming != nil
        attach.isEnabled = preparing || recording || dictating || (editor.isEditable && !buffer.sending && buffer.edit == nil)
        let attachTitle =
            preparing
            ? String(localized: "Cancel")
            : dictating
                ? String(localized: "Cancel dictation")
                : recording ? String(localized: "Discard voice message") : String(localized: "Attach")
        attach.action =
            preparing
            ? #selector(cancelPreparation) : (recording || dictating) ? #selector(cancelMode) : #selector(attachmentMenu)
        attach.image =
            preparing
            ? nil
            : NSImage(
                systemSymbolName: dictating ? "xmark" : recording ? "trash" : "paperclip",
                accessibilityDescription: attachTitle)
        attach.toolTip = preparing || recording || dictating ? shortcutTip(attachTitle, "⎋") : attachTitle
        attach.setAccessibilityLabel(attachTitle)
        emoji.isEnabled = editor.isEditable
        let ready = enabled && !buffer.needsDraftReview && !buffer.sending
        let editing = buffer.edit != nil
        let hasText = !buffer.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let sends = voice.phase == .idle && !dictating && (editing || hasText)
        updateAutocomplete()
        let inline = !editing && InlineQuery.parse(editor.string) != nil
        capsule.isEnabled = ready && sends && hasText && !preparing
        capsule.action = inline ? #selector(clearSearch) : #selector(sendText)
        primary.isEnabled =
            ready && !sends && !dictating && buffer.attachments.isEmpty && voice.phase != .sending && voice.phase != .finishing
        capsule.show(
            symbol: inline ? "xmark" : editing ? "checkmark" : "paperplane.fill",
            label: inline
                ? String(localized: "Clear Search") : editing ? String(localized: "Save edit") : String(localized: "Send"),
            accent: inline ? .secondaryLabelColor : accent)
        capsule.setShown(sends, animated: canAnimate && lastPaneSize != nil)
        let title: String, symbol: String
        switch voice.phase {
        case .locked, .finishing:
            title = String(localized: "Stop and preview")
            symbol = "stop.fill"
        case .preview, .sending:
            title = String(localized: "Send voice message")
            symbol = "paperplane.fill"
        default:
            title = String(localized: "Record voice message")
            symbol = "mic"
        }
        primaryFill.isHidden = !recording
        primaryFill.layer?.backgroundColor = accent.cgColor
        primary.contentTintColor = recording ? .white : .secondaryLabelColor
        attach.contentTintColor = recording ? .systemRed : .secondaryLabelColor
        emoji.contentTintColor = .secondaryLabelColor
        primary.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        primary.toolTip = title
        primary.setAccessibilityLabel(title)
        needsLayout = true
        onResize?()
    }

    private func fieldWidth(_ width: CGFloat) -> CGFloat {
        max(60, width - 2 * (Self.edge + Self.button + Self.gap))
    }

    /// The capsule's slot (4 + 40 + 6) equals the 10 + 40 the field gains, so the text never rewraps when it appears.
    private func textWidth(_ width: CGFloat) -> CGFloat {
        fieldWidth(width) - Self.textLeft - Self.button - (dictate.isHidden ? 0 : 32)
    }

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
        let cards = (buffer?.edit != nil || buffer?.reply != nil ? 1 : 0) + (showsLink ? 1 : 0)
        field.resize(
            text: textSlot,
            card: CGFloat(cards) * (ChatComposerAccessoryView.height + 10),
            notice: statusHeight + errorHeight,
            send: capsule.isShown ? Self.gap + Self.button : 0,
            animated: canAnimate && lastPaneSize == paneSize)
        lastPaneSize = paneSize
        return field.textSlot + field.cardSpace + field.noticeSpace + Self.edge
    }

    private var showsLink: Bool { buffer?.link.displayedURL != nil && !voice.showsPanel }

    override func layout() {
        super.layout()
        let rtl = isRTL
        let side = Self.button, bottom = max(0, bounds.height - Self.edge)
        let attachRect = CGRect(x: Self.edge, y: bottom - side, width: side, height: side)
        attachGlass.frame = flipFrameForRTL(attachRect)
        primaryBox.frame = flipFrameForRTL(
            CGRect(x: bounds.width - Self.edge - side, y: bottom - side, width: side, height: side))
        primaryBox.alphaValue = 1 - field.sendSpace / (Self.gap + side)
        primaryBox.isHidden = field.sendSpace >= Self.gap + side
        for child in [primaryGlass, primaryFill, primary] { child.frame = primaryBox.bounds }
        preparation.frame = CGRect(x: (side - 16) / 2, y: (side - 16) / 2, width: 16, height: 16)
        let width = fieldWidth(bounds.width) + field.sendSpace
        fieldGlass.frame = flipFrameForRTL(CGRect(x: attachRect.maxX + Self.gap, y: 0, width: width, height: bottom))
        let statusTop = field.noticeSpace - statusHeight
        reason.alignment = rtl ? .right : .left
        accessory.alignment = rtl ? .right : .left
        dictationLabel.alignment = rtl ? .right : .left
        reason.frame = flipFrameForRTL(CGRect(x: 14, y: statusTop - errorHeight + 6, width: width - 28, height: 16), in: width)
        accessory.frame = flipFrameForRTL(
            CGRect(x: 14, y: statusTop + 8, width: max(1, width - (retry.isHidden ? 50 : 116)), height: 18), in: width)
        cancel.frame = flipFrameForRTL(CGRect(x: width - 38, y: statusTop + 3, width: 28, height: 26), in: width)
        retry.frame = flipFrameForRTL(CGRect(x: width - 104, y: statusTop + 2, width: 60, height: 28), in: width)
        let clipHeight = min(field.textSlot, textHeight)
        let slotTop = bottom - field.textSlot
        voicePanel.frame = CGRect(x: 0, y: slotTop, width: width, height: field.textSlot)
        scroll.frame = flipFrameForRTL(
            CGRect(
                x: Self.textLeft, y: slotTop + floor((field.textSlot - clipHeight) / 2), width: textWidth(bounds.width),
                height: clipHeight),
            in: width)
        let overflows = textHeight > field.textSlot
        if scroll.hasVerticalScroller != overflows { scroll.hasVerticalScroller = overflows }
        let cardHeight = ChatComposerAccessoryView.height
        cardClip.frame = CGRect(x: 5, y: field.noticeSpace, width: width - 8, height: field.cardSpace)
        cardClip.isHidden = field.cardSpace == 0
        let lastCard = CGRect(x: 0, y: field.cardSpace - 5 - cardHeight, width: cardClip.bounds.width, height: cardHeight)
        let showsMessage = buffer?.edit != nil || buffer?.reply != nil
        if showsLink || showsMessage || field.cardSpace == 0 {
            linkCard.isHidden = !showsLink
            card.isHidden = !showsMessage
        }
        linkCard.frame = lastCard
        card.frame = showsLink ? lastCard.offsetBy(dx: 0, dy: -cardHeight - 10) : lastCard
        let emojiRect = CGRect(x: fieldWidth(bounds.width) - side, y: bottom - side, width: side, height: side)
        emoji.frame = flipFrameForRTL(emojiRect, in: width)
        let dictateRect = CGRect(
            x: dictation.isActive ? width - side : emojiRect.minX - 32,
            y: bottom - side, width: dictation.isActive ? side : 32, height: side)
        dictate.frame = flipFrameForRTL(dictateRect, in: width)
        let spinnerRect = CGRect(x: Self.textLeft, y: bottom - side + (side - 16) / 2, width: 16, height: 16)
        dictationSpinner.frame = flipFrameForRTL(spinnerRect, in: width)
        let labelX = dictationSpinner.isHidden ? Self.textLeft : spinnerRect.maxX + 8
        dictationLabel.frame = flipFrameForRTL(
            CGRect(
                x: labelX, y: bottom - side + (side - 18) / 2, width: max(40, dictateRect.minX - labelX - 8), height: 18),
            in: width)
        let capsuleSize = ChatComposerSendCapsule.size, inset = ChatComposerSendCapsule.inset
        // The glass grows to meet the send button; its flight never crosses the emoji button.
        let expandedWidth = fieldWidth(bounds.width) + Self.gap + side
        capsule.frame = flipFrameForRTL(
            CGRect(
                x: expandedWidth - inset - capsuleSize.width, y: bottom - inset - capsuleSize.height,
                width: capsuleSize.width, height: capsuleSize.height),
            in: width)
    }

    /// The text field in window coordinates, where a sent bubble starts its flight.
    var fieldInWindow: CGRect? {
        fieldGlass.window == nil || isHiddenOrHasHiddenAncestor ? nil : fieldGlass.convert(fieldGlass.bounds, to: nil)
    }

    func layoutAutocomplete(above frame: CGRect, availableTop: CGFloat) {
        let field = CGRect(
            x: frame.minX + Self.edge + Self.button + Self.gap, y: frame.minY,
            width: frame.width - 2 * Self.edge - Self.button - Self.gap, height: 0)
        autocomplete.place(above: field, availableTop: availableTop)
    }

    private func updateAutocomplete() {
        guard let buffer, window?.firstResponder === editor, editor.isEditable, !editor.hasMarkedText(), !buffer.sending,
            alert == nil
        else {
            autocomplete.update(nil)
            return
        }
        let allowsSearch = buffer.edit == nil && buffer.attachments.isEmpty
        autocomplete.update(
            .forInput(
                editor.string, selection: editor.selectedRange(), roster: mentions, allowsSearch: allowsSearch,
                stickers: allowsSearch ? StickerLibrary.shared.stickers(matching: editor.string) : [],
                rank: { [store, mentions] items in
                    MentionUsage.rank(
                        items, accountId: store.accountId,
                        history: MentionUsage.history(in: store.messages, roster: mentions),
                        store.linkPreviewDefaults)
                }))
    }

    func textDidBeginEditing(_ notification: Notification) { updateAutocomplete() }

    func textDidEndEditing(_ notification: Notification) { autocomplete.update(nil) }

    func textViewDidChangeSelection(_ notification: Notification) { updateAutocomplete() }

    func textDidChange(_ notification: Notification) {
        buffer?.setInput(editor.string)
        editor.needsDisplay = true
        update()
    }

    func showVoiceError(_ message: String) { voice.error = message }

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

    func reply(_ message: ChatMessage, fragment: String? = nil) {
        guard editor.isEditable else { return }
        buffer?.setReply(message, fragment: fragment); update(); focus()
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
        if incoming != nil { cancelPreparation(); return true }
        if autocomplete.dismiss() { return true }
        guard let buffer else { return onEscape?() ?? false }
        if hasVoiceSession {
            cancelMode()
        } else if buffer.edit != nil {
            cancelEdit()
        } else if onEscape?() == true {
            return true
        } else if !buffer.attachments.isEmpty || buffer.failedText != nil {
            cancelMode()
        } else if buffer.reply != nil, editor.string.isEmpty {
            dismissCard()
        } else {
            return false
        }
        return true
    }

    @objc private func cancelMode() {
        if dictation.isActive {
            dictation.cancel()
        } else if voice.phase != .idle {
            voice.discard()
            dictation.cancel()
        } else if buffer?.attachments.isEmpty == false {
            buffer?.discardAttachments()
        } else {
            buffer?.dismissFailedText()
        }
        localError = nil
        update()
        focus()
    }

    @objc private func toggleDictation() {
        switch dictation.phase {
        case .idle:
            guard editor.isEditable, voice.phase == .idle else { return }
            localError = nil
            stopPlayback?()
            dictation.start()
        case .recording:
            dictation.finish { [weak self] spoken in
                guard let self else { return }
                let trimmed = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                focus()
                let current = editor.string
                let needsSpace = !current.isEmpty && current.last?.isWhitespace == false && current.last?.isNewline == false
                let insert = needsSpace ? " " + trimmed : trimmed
                let end = NSRange(location: (current as NSString).length, length: 0)
                editor.insertText(insert, replacementRange: end)
            }
        case .starting, .transcribing:
            break
        }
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

    @objc private func clearSearch() {
        guard editor.isEditable, !editor.hasMarkedText() else { return }
        focus()
        editor.insertText("", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

    @objc private func sendText() {
        guard enabled, incoming == nil, !editor.hasMarkedText(), let buffer,
            !buffer.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        if buffer.edit == nil, InlineQuery.parse(buffer.input) != nil { return }
        if buffer.edit == nil {
            let baseline = MentionUsage.history(in: store.messages, roster: mentions).counts
            MentionUsage.noteMentions(
                in: buffer.input, roster: mentions, accountId: store.accountId, baseline: baseline, store.linkPreviewDefaults)
            onSend?()
        }
        buffer.sendText()
        update()
    }

    @discardableResult private func beginVoice(locked: Bool) -> Bool {
        guard primary.isEnabled, !hasVoiceSession, incoming == nil, alert == nil, buffer?.edit == nil,
            buffer?.attachments.isEmpty == true,
            editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        localError = nil
        stopPlayback?()
        voice.start(locked: locked)
        return true
    }

    @objc private func startLocked() { beginVoice(locked: true) }

    @objc private func activateMicrophone() {
        switch voice.phase {
        case .idle: startLocked()
        case .holding, .requesting, .arming: voice.lock()
        case .locked: voice.finish(send: false)
        case .preview: voice.submit()
        case .finishing, .sending: break
        }
    }

    @objc private func retryPending() {
        if let buffer, buffer.needsDraftReview, let window, alert == nil {
            let sheet = NSAlert()
            sheet.messageText = String(localized: "Which draft do you want to keep?")
            let saved = [store.draftFragment ?? store.draftReply?.text, store.draft].compactMap { $0 }.joined(separator: "\n")
            let edits = [buffer.replyFragment ?? buffer.reply?.text, buffer.text].compactMap { $0 }.joined(separator: "\n")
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
        } else if let buffer, buffer.attachments.count == 1, buffer.attachments.first?.viewtype == "Voice" {
            onSend?()
            buffer.sendAttachments(caption: "")
        } else if buffer?.attachments.isEmpty == false {
            confirmAttachments()
        } else {
            buffer?.retryText()
        }
    }

    @objc private func openCharacterPalette() {
        guard editor.isEditable else { return }
        focus()
        NSApp.orderFrontCharacterPalette(nil)
    }

    @objc private func chooseEmoji() {
        if let mediaPopover, mediaPopover.isShown { mediaPopover.performClose(nil); return }
        guard editor.isEditable, let buffer else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        mediaPopover = popover
        let picker = ChatMediaPicker(
            store: store, emojiOnly: !canStage || !buffer.attachments.isEmpty, accent: accent,
            insert: { [weak self] value in
                guard let self, editor.isEditable else { return }
                mediaPopover?.performClose(nil)
                focus()
                editor.insertText(value, replacementRange: editor.hasMarkedText() ? editor.markedRange() : editor.selectedRange())
                EmojiCatalog.noteUsed(value, store.linkPreviewDefaults)
            },
            sendSticker: { [weak self] item in
                guard let self, canStage else { return }
                mediaPopover?.performClose(nil)
                buffer.sendSticker(item)
                onSend?()
                focus()
            },
            sendGIF: { [weak self] result in
                guard let self, canStage else { return }
                mediaPopover?.performClose(nil)
                buffer.sendInline(result, kind: .gif, clearsQuery: false)
                onSend?()
                focus()
            })
        picker.onResize = { [weak popover] size in popover?.contentSize = size }
        popover.contentViewController = picker
        popover.show(relativeTo: emoji.bounds, of: emoji, preferredEdge: .minY)
    }

    /// Sends a sticker picked outside the composer, such as in a pack sheet; nil when the composer can't send now.
    func sendSticker(_ url: URL, fileName: String) -> Task<Void, Never>? {
        guard let buffer, canStage, buffer.attachments.isEmpty,
            let sent = buffer.sendSticker(OutgoingAttachment(url: url, viewtype: "Sticker", filename: fileName))
        else { return nil }
        onSend?()
        return sent
    }

    func popoverDidClose(_ notification: Notification) {
        if let closed = notification.object as? NSPopover, closed === mediaPopover { mediaPopover = nil }
    }

    @objc private func attachmentMenu() {
        guard canStage else { return }
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
            item.target = self
        }
        add(String(localized: "Photo or Video"), "photo.on.rectangle", #selector(chooseMedia))
        add(String(localized: "Take Photo or Video…"), "camera", #selector(openCamera))
        add(String(localized: "File"), "doc", #selector(chooseFiles))
        add(String(localized: "Location"), "location", #selector(chooseLocation))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: attach.bounds.maxY), in: attach)
    }

    @objc private func openCamera() {
        guard canStage, let window, let buffer else { return }
        let sheet = ChatCameraSheet()
        cameraSheet = sheet
        window.beginSheet(sheet) { [weak self, weak buffer] result in
            guard let self, cameraSheet === sheet else { return }
            cameraSheet = nil
            guard result == .OK, buffer != nil, self.buffer === buffer, let source = sheet.source else { return }
            stageAfterSheet([source], mode: .media)
        }
    }

    @objc private func chooseLocation() { if canStage { onShareLocation?() } }
    @objc private func chooseMedia() { pick(.media) }
    @objc private func chooseFiles() { pick(.file) }

    private func pick(_ mode: ChatAttachmentSource.Mode) {
        guard canStage, let window else { return }
        if mode == .media, let staged = Snapshot.stagedMedia { return stage([.file(staged)], mode: .media) }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if mode == .media { panel.allowedContentTypes = [.image, .movie] }
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK else { return }
            self?.stageAfterSheet(panel.urls.map(ChatAttachmentSource.file), mode: mode)
        }
    }

    /// For a sheet's completion handler: the ending sheet still counts as attached there, which `canStage` refuses,
    /// so this stages on the next turn.
    func stageAfterSheet(_ sources: [ChatAttachmentSource], mode: ChatAttachmentSource.Mode) {
        Task { @MainActor [weak self] in self?.stage(sources, mode: mode) }
    }

    func stage(_ sources: [ChatAttachmentSource], mode: ChatAttachmentSource.Mode = .media) {
        guard canStage, !sources.isEmpty, let buffer else { return }
        pendingSources.append((sources, mode))
        guard incoming == nil else { return }
        incoming = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.incoming = nil
                    preparation.stopAnimation(nil)
                    update()
                }
            }
            let blobs = await store.blobDirectory()
            var prepared: [OutgoingAttachment] = []
            while !pendingSources.isEmpty && !Task.isCancelled {
                let batch = pendingSources.removeFirst()
                do {
                    let staged = try await ChatAttachmentSource.stage(batch.sources, mode: batch.mode, blobDirectory: blobs)
                    prepared.append(contentsOf: staged)
                } catch {
                    guard !Task.isCancelled else { break }
                    localError = error.localizedDescription
                    update()
                }
            }
            guard !Task.isCancelled, self.buffer === buffer, window != nil, canStage else {
                await ChatAttachmentSource.discard(prepared)
                return
            }
            if !prepared.isEmpty {
                buffer.stage(prepared)
                confirmAttachments()
            }
        }
        preparation.startAnimation(nil)
        localError = nil
        update()
    }

    @objc private func cancelPreparation() {
        pendingSources.removeAll()
        incoming?.cancel()
        incoming = nil
        preparation.stopAnimation(nil)
        update()
    }

    private func confirmAttachments() {
        guard canStage, let buffer, !buffer.attachments.isEmpty, let window else { return }
        let key = AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let sheet = ChatAttachmentSheet(
            items: buffer.attachments, caption: buffer.caption,
            theme: AppearanceStore.shared.theme(isDark: dark, chat: key), accent: accent)
        sheet.onRemove = { [weak buffer] in buffer?.removeAttachment($0) }
        sheet.onCaption = { [weak buffer] in buffer?.setCaption($0) }
        sheet.onReplace = { [weak buffer] in buffer?.replaceAttachment($0, with: $1) }
        attachmentSheet = sheet
        update()
        window.beginSheet(sheet) { [weak self] response in
            guard let self, self.attachmentSheet === sheet else { return }
            self.attachmentSheet = nil
            if response == .OK {
                self.onSend?()
                buffer.sendAttachments(caption: buffer.caption)
            } else {
                buffer.discardAttachments()
            }
            self.update()
            self.focus()
        }
    }

    func leave() {
        mediaPopover?.performClose(nil)
        mediaPopover = nil
        lastPaneSize = nil
        NotificationCenter.default.removeObserver(
            self, name: UserDefaults.didChangeNotification, object: store.linkPreviewDefaults)
        loop?.cancel()
        loop = nil
        cancelPreparation()
        if let buffer, let recording = voice.detachPreview() { buffer.keepVoice(recording) }
        voice.discard()
        dictation.cancel()
        cameraSheet?.cancelCapture()
        cameraSheet = nil
        if let sheet = attachmentSheet {
            attachmentSheet = nil
            sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
        }
        if let sheet = alert {
            alert = nil
            window?.endSheet(sheet.window, returnCode: .cancel)
        }
        buffer?.liveVoice = nil
        buffer?.leave()
        buffer = nil
        autocomplete.update(nil)
    }

    isolated deinit { incoming?.cancel(); loop?.cancel() }
}
