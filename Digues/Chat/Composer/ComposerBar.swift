import AVFAudio
import SwiftUI

struct ComposerBar: View {
    @Binding var mode: ComposerMode?
    let isSearching: Bool
    let keyboardPresented: Bool
    /// The text, the reply or edit, and whether the user removed the link preview.
    /// Text, mode, whether the typed link's preview was removed, and the preview to send with the text.
    let onSendText: (String, ComposerMode?, Bool, LinkPreview?) async -> Bool
    /// Each gets the typed text, which goes out as the caption; `captionSent` hands it back once it went.
    let onAttach: (String) -> Void
    let onSendVoice: (URL) async -> Bool
    /// The sticker's file and the name it is sent under.
    let onSendSticker: (URL, String) async -> Bool
    let onSendInline: (InlineResult, InlineQuery.Kind) async -> Bool
    let onPasteMedia: ([NSItemProvider], String) -> Void
    @Binding var captionSent: String?
    /// How far the expanded sticker panel lifts the composer, up to the status bar; 0 while it has the keyboard's height.
    @Binding var panelLift: CGFloat
    /// Holds the chat's keyboard room while the panel is taller than the keyboard, so only the composer moves.
    let holdKeyboardRoom: (Bool) -> Void
    /// Sticker files seen in this profile's chats, for the panel.
    let aboveMinimizedApp: Bool
    let loadChatStickers: () async -> [String]
    let onLeave: (String, ComposerMode?) -> Void
    /// Newest message in the chat. When given, sent text stays in the field until that message lands, so the
    /// bubble takes off from the field in the same frame; without it the field clears on success.
    var newestMessageId: Int?
    /// A group's members, offered after `@`.
    let mentions: MentionRoster
    /// The chat's bot commands, offered after `/`.
    let botCommands: [BotCommand]
    /// Orders `@` suggestions by usage frequency.
    let rankSuggestions: ([ComposerSuggestion]) -> [ComposerSuggestion]

    @Environment(\.diguesTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }
    @Environment(\.hairline) private var hairline
    @State private var focused = false
    /// The bar's top in the window, without the panel's lift.
    @State private var top: CGFloat = 0
    @State private var height: CGFloat = 0
    /// The next lift change follows the field's height without a slide.
    @State private var liftSnaps = false
    /// A reply loaded with the chat shows in the first frame; a later one fades in.
    @State private var appeared = false
    @State private var hasSelection = false
    @State private var keyboard = ComposerKeyboard.text
    @State private var text: String
    @State private var beforeEdit = ""
    @State private var sendingText = false
    @State private var clearOnArrival: String?
    @State private var sendingInline: InlineQuery?
    @State private var recording = VoiceRecording()
    @State private var dictation = VoiceDictation()
    @State private var discardedAt: Date?
    @AppStorage(LinkPreviewStore.sendEnabledKey) private var sendsLinkPreviews = true
    /// The link the panel shows, and its preview once loaded (nil while loading).
    @State private var linkPreviewURL: URL?
    @State private var linkPreview: LinkPreview?
    @State private var dismissedLinkURL: URL?
    @State private var showsStickerSettings = false
    @State private var chatStickers: [String] = []
    @State private var mention: MentionRoster.Query?
    @State private var mentionInsert: MentionInsert?

    /// `draft` only seeds a new composer, so the field has it from the first frame and typed text is never replaced.
    init(
        mode: Binding<ComposerMode?>, draft: String = "", isSearching: Bool = false, keyboardPresented: Bool = false,
        onSendText: @escaping (String, ComposerMode?, Bool, LinkPreview?) async -> Bool,
        onAttach: @escaping (String) -> Void, onSendVoice: @escaping (URL) async -> Bool,
        onSendSticker: @escaping (URL, String) async -> Bool = { _, _ in false },
        onSendInline: @escaping (InlineResult, InlineQuery.Kind) async -> Bool = { _, _ in false },
        onPasteMedia: @escaping ([NSItemProvider], String) -> Void = { _, _ in },
        captionSent: Binding<String?> = .constant(nil), panelLift: Binding<CGFloat> = .constant(0),
        holdKeyboardRoom: @escaping (Bool) -> Void = { _ in },
        loadChatStickers: @escaping () async -> [String] = { [] },
        newestMessageId: Int? = nil, aboveMinimizedApp: Bool = false, mentions: MentionRoster = MentionRoster(),
        botCommands: [BotCommand] = [],
        rankSuggestions: @escaping ([ComposerSuggestion]) -> [ComposerSuggestion] = { $0 },
        onLeave: @escaping (String, ComposerMode?) -> Void = { _, _ in }
    ) {
        self.aboveMinimizedApp = aboveMinimizedApp
        self.isSearching = isSearching
        self.keyboardPresented = keyboardPresented
        _mode = mode
        self.onLeave = onLeave
        _text = State(initialValue: draft)
        self.onSendText = onSendText
        self.onAttach = onAttach
        self.onSendVoice = onSendVoice
        self.onSendSticker = onSendSticker
        self.onSendInline = onSendInline
        self.onPasteMedia = onPasteMedia
        _captionSent = captionSent
        _panelLift = panelLift
        self.holdKeyboardRoom = holdKeyboardRoom
        self.loadChatStickers = loadChatStickers
        self.newestMessageId = newestMessageId
        self.mentions = mentions
        self.botCommands = botCommands
        self.rankSuggestions = rankSuggestions
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isEditing: Bool { if case .edit = mode { true } else { false } }
    private var recordingVisible: Bool { recording.phase != .idle && recording.phase != .arming }
    private var dictationActive: Bool { dictation.phase != .idle }
    private var voicePreview: Bool { recording.phase == .preview || recording.phase == .sending }
    /// Whether the card holds the send button when no dictation covers it.
    private var typedSend: Bool { voicePreview || (!recordingVisible && (!trimmed.isEmpty || isEditing)) }
    private var showSend: Bool { !dictationActive && typedSend }
    /// While the panel is up, the expand button takes the microphone's place.
    private var panelShown: Bool { focused && keyboard == .panel && !isEditing }
    private var hideOuterMic: Bool { showSend || dictationActive || panelShown }
    /// Stays on under a dictation, so the hidden field keeps its width and the card its height.
    private var showDictationButton: Bool {
        TranscriptionSettings.shared.dictationEnabled && !isEditing && !recordingVisible && inlineQuery == nil
    }
    /// Only a link whose preview will be sent shows a panel.
    private var typedURL: URL? {
        sendsLinkPreviews && !isEditing && !MessageLinks.isBotCommand(text) ? MessageLinks.firstWebURL(in: text) : nil
    }
    /// `@gif …` / `@pic …` typed as a new message.
    private var inlineQuery: InlineQuery? { isEditing || recordingVisible ? nil : InlineQuery.parse(text) }
    /// The searches offered while `@` and the start of a name are typed.
    private var inlineSuggestions: [InlineQuery.Kind] {
        isEditing || recordingVisible ? [] : InlineQuery.suggestions(for: text)
    }
    /// Matching searches and members, ranked by usage frequency; `/` lists commands in the bot's own order.
    private var suggestions: [ComposerSuggestion] {
        if isEditing || recordingVisible { return [] }
        let commands = BotCommands.suggestions(for: text, in: botCommands)
        if !commands.isEmpty { return commands.map(ComposerSuggestion.command) }
        let members = mention.map { mentions.suggestions(for: $0.text) } ?? []
        let all = inlineSuggestions.map(ComposerSuggestion.search) + members.map(ComposerSuggestion.member)
        return all.count > 1 ? rankSuggestions(all) : all
    }
    /// The strip stays on the query whose result is being sent until the message lands, then fades.
    private var stripQuery: InlineQuery? { inlineQuery ?? sendingInline }

    static func dismissesKeyboard(translation: CGSize, predictedEnd: CGSize, hasSelection: Bool) -> Bool {
        !hasSelection && translation.height > 20 && predictedEnd.height - translation.height > 40
            && translation.height > abs(translation.width) * 1.5
    }

    private var controls: some View {
        let insets = DiguesMetrics.Composer.insets(
            keyboardPresented: keyboardPresented,
            safeBottom: aboveMinimizedApp ? 0 : UIApplication.shared.activeWindow?.safeAreaInsets.bottom ?? 0)
        return HStack(alignment: .bottom, spacing: DiguesMetrics.Composer.elementGap) {
            if !recordingVisible && !dictationActive {
                Button {
                    onAttach(isEditing ? "" : text)
                } label: {
                    Group {
                        if let discardedAt, !reduceMotion {
                            RecordingDiscardGlyph(started: discardedAt)
                        } else {
                            Image(systemName: "paperclip")
                        }
                    }
                    .font(.system(size: 21))
                    .foregroundStyle(theme.composer.inputText)
                    .frame(width: 40, height: 40)
                    .diguesGlassCircle(.panel, interactive: true)
                }
                .buttonStyle(.pressDim)
                .disabled(isEditing)
                .accessibilityLabel("Attach")
            }
            VStack(spacing: 0) {
                if let mode {
                    ComposerAccessory(mode: mode) { self.mode = nil }
                        .background(SendSourceMarker(kind: .reply))
                        .disabled(recording.phase == .sending)
                        // The card grows and shrinks while the keyboard moves the bar on its own curve, so the panel
                        // shows only once the card has room for it and leaves before it shrinks; otherwise its text
                        // crosses the input field's placeholder. Its own fade: the hosted composer gets no
                        // transition animation.
                        .modifier(LateFadeIn(animated: appeared))
                        .transition(.identity)
                }
                if !recordingVisible, typedURL != nil, typedURL != dismissedLinkURL, let linkPreviewURL {
                    ComposerLinkPreview(url: linkPreviewURL, preview: linkPreview) { dismissedLinkURL = typedURL }
                        .transition(.opacity)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    // Bottom: the dictation bar stays level with the send button when a long draft makes the card taller.
                    ZStack(alignment: .bottom) {
                        // Keep the text view's keyboard and the microphone at their touch-down height.
                        HStack(alignment: .bottom, spacing: 0) {
                            field
                            Group {
                                if showDictationButton { dictationToggle }
                                emojiToggle
                            }
                            .opacity(SendFlight.capture.hidesControls ? 0 : 1)
                        }
                        // The card takes the attach button's slot while dictating; the hidden field keeps its width.
                        .padding(.leading, dictationActive ? 40 + DiguesMetrics.Composer.elementGap : 0)
                        .opacity(recordingVisible || dictationActive ? 0 : 1)
                        .allowsHitTesting(!recordingVisible && !dictationActive)
                        .accessibilityHidden(recordingVisible || dictationActive)

                        if recordingVisible {
                            RecordingPanel(recording: recording, keyboardPresented: keyboardPresented)
                                .disabled(recording.phase == .sending)
                        } else if dictationActive {
                            DictationPanel(
                                dictation: dictation, onCancel: { dictation.cancel() }, onInsert: { finishDictation(.insert) }
                            )
                        }
                    }
                    if showSend, inlineQuery != nil {
                        clearButton.transition(.opacity)
                    } else if showSend {
                        sendButton.transition(reduceMotion ? .opacity : .offset(x: -22, y: 18).combined(with: .opacity))
                            .opacity(SendFlight.capture.hidesControls ? 0 : 1)
                    }
                }
                .background(SendSourceMarker(kind: .field))
            }
            .diguesGlassCard(cornerRadius: 20)
            // Over the history, so it doesn't move; it leaves at once when a search is picked.
            .background(alignment: .top) { InlineSuggestionPanel(items: suggestions, onPick: pick, onFill: fill) }
            // The keyboard itself can't be swiped by an app, so a downward flick on the bar just above it closes it.
            // A selection handle can flick just as fast as a finger swiping the bar.
            .simultaneousGesture(
                DragGesture(minimumDistance: 12).onEnded { drag in
                    guard focused, !recordingVisible,
                        Self.dismissesKeyboard(
                            translation: drag.translation, predictedEnd: drag.predictedEndTranslation, hasSelection: hasSelection)
                    else { return }
                    focused = false
                }
            )
            .padding(.trailing, showSend ? 0 : 40 + DiguesMetrics.Composer.elementGap)
        }
        .overlay(alignment: .bottomTrailing) {
            RecordingMicrophone(recording: recording, keyboardPresented: keyboardPresented, send: sendVoice)
                .offset(x: showSend ? 56 : 0)
                .scaleEffect(dictationActive ? 0.6 : 1)
                .opacity(hideOuterMic ? 0 : 1)
                .allowsHitTesting(!hideOuterMic)
                .accessibilityHidden(hideOuterMic)
        }
        .overlay(alignment: .bottomTrailing) {
            if panelShown, !showSend, !dictationActive { expandButton.transition(.opacity) }
        }
        .overlay(alignment: .bottomTrailing) {
            if dictationActive {
                DictationSendButton(dictation: dictation) { finishDictation(.send) }
                    // After a typed draft it takes over from the send button in place, so it only fades.
                    .transition(reduceMotion || typedSend ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: hideOuterMic)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: recordingVisible || dictationActive)
        .padding(.horizontal, insets.horizontal)
        // Over the history, 8pt above the bar, so the history doesn't move when results come and go.
        .overlay(alignment: .top) {
            if let stripQuery {
                InlineResultsStrip(query: stripQuery) { sendInline($0, query: stripQuery) }
                    .padding(.horizontal, DiguesMetrics.Composer.horizontalEdgeInset)
                    .composerTouchArea()
                    .offset(y: -(InlineResultsStrip.height + 8))
                    .allowsHitTesting(sendingInline == nil)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.4), value: suggestions)
        .padding(.bottom, insets.bottom)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isSearching { controls }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.frame(in: .global).minY
        } action: {
            // The rest position: while expanded, the composer sits under the status bar.
            if panelLift == 0 { top = $0 }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: { _ in
            // A rotation changes the room above the composer; the panel collapses instead of keeping a stale lift.
            if panelLift > 0 { expandPanel(false) }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: { new in
            let grown = new - height
            height = new
            guard panelLift > 0, grown != 0 else { return }
            // A taller field grows the composer upward; the expanded panel gives up that room at once, so the
            // composer stays under the status bar.
            liftSnaps = true
            panelLift = max(0, panelLift - grown)
            DispatchQueue.main.async { liftSnaps = false }
        }
        .onChange(of: recording.phase) { old, new in
            if (old == .locked || old == .holding) && new == .idle {
                discardedAt = .now
            } else if new == .arming {
                discardedAt = nil
            }
        }
        .task(id: discardedAt) {
            guard discardedAt != nil else { return }
            do { try await Task.sleep(for: .seconds(1.0)) } catch { return }
            discardedAt = nil
        }
        .onChange(of: isSearching) {
            if isSearching {
                focused = false
                keyboard = .text
                interruptRecording()
                dictation.cancel()
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: mode)
        .onChange(of: mode, initial: true) { old, new in
            if case .edit = old, case .edit = new {
                text = new?.message.text ?? ""
            } else if case .edit(let message) = new {
                beforeEdit = text
                text = message.text
            } else if case .edit = old {
                text = beforeEdit
            }
            if new != nil {
                recording.discard()
                dictation.cancel()
                focused = true
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: linkPreviewURL)
        .task(id: typedURL) { await loadLinkPreview() }
        .onChange(of: newestMessageId) { _, _ in clearSentText() }
        .onChange(of: captionSent) { _, sent in
            guard let sent else { return }
            captionSent = nil
            if text == sent, !sent.isEmpty { withTransaction(Transaction(animation: nil)) { text = "" } }
        }
        .onChange(of: panelShown) {
            guard !panelShown, panelLift > 0 else { return }
            panelLift = 0
            holdKeyboardRoom(false)
        }
        .onAppear {
            StickerLibrary.shared.reload()
            appeared = true
        }
        // Loaded with the chat, so the panel has them in its first frame.
        .task { chatStickers = await loadChatStickers() }
        .sheet(isPresented: $showsStickerSettings) {
            NavigationStack { StickerSettingsView(isSheet: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                interruptRecording()
                dictation.cancel()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                interruptRecording()
                dictation.cancel()
            }
        }
        .onDisappear {
            recording.discard()
            dictation.cancel()
            dictation.discardFailed()
            // An edit isn't a draft: keep what was typed before it began. Sent text waiting to clear isn't one either.
            onLeave(isEditing ? beforeEdit : (text == clearOnArrival ? "" : text), isEditing ? nil : mode)
        }
        .alert("Voice message", isPresented: Binding(get: { recording.error != nil }, set: { if !$0 { recording.error = nil } }))
        {
            Button("OK") { recording.error = nil }
        } message: {
            Text(recording.error ?? "")
        }
        .alert(
            "Voice Dictation", isPresented: Binding(get: { dictation.error != nil }, set: { if !$0 { dictation.error = nil } })
        ) {
            if dictation.canRetry {
                Button("Discard", role: .cancel) { dictation.discardFailed() }
                Button("Try Again") { dictation.retry(onResult: applyDictation) }
            } else {
                Button("OK") { dictation.error = nil }
            }
        } message: {
            Text(dictation.error ?? "")
        }
    }

    /// The sticker toggle (32 + 4), optional dictation toggle (32), and, when shown, the send or clear button (40 + 2 × 3).
    /// A dictation keeps the widths it started with, so the hidden field doesn't rewrap.
    private var trailingButtonsWidth: CGFloat { 36 + (showDictationButton ? 32 : 0) + (typedSend ? 46 : 0) }

    private var field: some View {
        ComposerTextView(
            text: $text, focused: $focused, keyboard: $keyboard, hasSelection: $hasSelection, mention: $mention,
            mentionInsert: mentionInsert,
            textColor: UIColor(theme.composer.inputText), tint: UIColor(theme.accent),
            inlineSearch: !isEditing && !recordingVisible, mentions: mentions, inputPaused: recordingVisible || dictationActive,
            panelLift: panelLift, panelSlides: !reduceMotion && !liftSnaps,
            // Only once the keyboard reports the shrunk panel, or the chat would take the tall one for a frame.
            onPanelRest: { if $0 == 0, panelLift == 0 { holdKeyboardRoom(false) } },
            stickerPanel: StickerPanel(
                theme: theme, emojiOnly: isEditing, chatStickers: chatStickers, onSend: sendSticker, onSendGif: sendGif,
                onSearchGifs: searchGifs,
                onSettings: { showsStickerSettings = true }, onKeyboard: { keyboard = .text }),
            onPasteMedia: isEditing ? nil : { onPasteMedia($0, text) },
            trailingOverlap: trailingButtonsWidth
        )
        .padding(.trailing, -trailingButtonsWidth)
        .overlay(alignment: .topLeading) {
            // The placeholder goes on the first keystroke, without the field's height animation.
            Text("Message")
                .font(DiguesTypography.composerInput())
                .foregroundStyle(theme.composer.placeholderText)
                .padding(.leading, ComposerTextView.insets.left)
                .padding(.top, ComposerTextView.insets.top + hairline)
                .opacity(text.isEmpty ? 1 : 0)
                .animation(nil, value: text.isEmpty)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topLeading) {
            // A bot-style hint after `@gif `: the typed text is drawn clear so the hint starts where the caret is.
            // Like "Message", it comes and goes in the frame the text changes, never with the bar's animations.
            let hint = inlineQuery.flatMap { $0.query.isEmpty ? InlineSearch.placeholder(for: $0.kind) : nil }
            Text("\(Text(verbatim: text).foregroundStyle(.clear))\(Text(hint ?? ""))")
                .font(DiguesTypography.composerInput())
                .foregroundStyle(theme.composer.placeholderText)
                .lineLimit(1)
                .padding(.leading, ComposerTextView.insets.left)
                .padding(.trailing, ComposerTextView.insets.right)
                .padding(.top, ComposerTextView.insets.top + hairline)
                .opacity(hint == nil ? 0 : 1)
                .animation(nil, value: hint)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var dictationToggle: some View {
        Button {
            dictation.start()
        } label: {
            Image(systemName: "waveform")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.accent)
                .frame(width: 28, height: 28)
                .background(theme.accent.opacity(0.14), in: Circle())
                .frame(width: 32, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel("Dictate message")
    }

    private func finishDictation(_ destination: VoiceDictation.Destination) {
        dictation.finish(destination, onResult: applyDictation)
    }

    /// Adds the transcription to the draft, then sends the whole draft or leaves it in the field to edit.
    private func applyDictation(_ spoken: String, _ destination: VoiceDictation.Destination) {
        // A sent draft still waiting for its bubble isn't part of this message.
        clearSentText()
        let trimmedSpoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSpoken.isEmpty else { return }
        if text.isEmpty {
            text = trimmedSpoken
        } else if text.last?.isWhitespace == true || text.last?.isNewline == true {
            text += trimmedSpoken
        } else {
            text += " " + trimmedSpoken
        }
        if destination == .send { sendText() }
        // A send refused while another is in flight leaves the text to edit.
        if !sendingText { focused = true }
    }

    /// The sticker icon inside the field swaps the keyboard for the GIF, sticker and emoji panel, and back.
    private var emojiToggle: some View {
        Button {
            keyboard = keyboard == .text ? .panel : .text
            focused = true
        } label: {
            ZStack {
                Image(systemName: "keyboard")
                    .font(.system(size: 20))
                    .opacity(keyboard == .panel ? 1 : 0)
                StickerGlyph()
                    .frame(width: 24, height: 24)
                    .opacity(keyboard == .text ? 1 : 0)
            }
            .foregroundStyle(theme.composer.placeholderText)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: keyboard)
            .frame(width: 32, height: 40)
            .contentShape(Rectangle())
        }
        // 32pt wide, 4pt from the edge: the icon keeps its centre 20pt in.
        .padding(.trailing, 4)
        .buttonStyle(.pressDim)
        .accessibilityLabel(keyboard == .panel ? "Show keyboard" : "Show stickers and emoji")
    }

    private var expandButton: some View {
        Button {
            expandPanel(panelLift == 0)
        } label: {
            Image(systemName: panelLift > 0 ? "chevron.down" : "chevron.up")
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(theme.composer.inputText)
                .frame(width: 40, height: 40)
                .diguesGlassCircle(interactive: true)
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(panelLift > 0 ? "Collapse" : "Expand")
    }

    /// The composer rides the panel's top edge up to the status bar and back, on the panel's own curve.
    private func expandPanel(_ expanded: Bool) {
        let lift = expanded ? max(0, top - (UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 0)) : 0
        guard lift != panelLift else { return }
        if lift > 0 { holdKeyboardRoom(true) }
        // No SwiftUI animation: the composer and the panel slide on Core Animation, from the same transaction.
        var transaction = Transaction(animation: nil)
        transaction.panelSlide = !reduceMotion
        withTransaction(transaction) { panelLift = lift }
    }

    private var sendButton: some View {
        Button {
            if voicePreview { sendVoice() } else { sendText() }
        } label: {
            Image(systemName: isEditing ? "checkmark" : "paperplane.fill")
                .font(.system(size: isEditing ? 19 : 18, weight: isEditing ? .bold : .regular))
                .foregroundStyle(theme.composer.sendButtonIcon)
                .frame(width: 40, height: 34)
                .background(theme.composer.sendButtonBackground, in: Capsule())
                .padding(3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(voicePreview ? "Send voice message" : isEditing ? "Save edit" : "Send")
        .disabled(sendingText || recording.phase == .sending || (isEditing && trimmed.isEmpty))
    }

    /// While a link is typed by hand the panel keeps the previous one until typing pauses, so it doesn't flicker.
    private func loadLinkPreview() async {
        guard let url = typedURL else {
            linkPreviewURL = nil
            linkPreview = nil
            return
        }
        guard url != linkPreviewURL, url != dismissedLinkURL else { return }
        if let hit = LinkPreviewStore.cached(url), hit.imageFile != nil {
            linkPreviewURL = url
            linkPreview = hit
            return
        }
        do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
        linkPreviewURL = url
        linkPreview = nil
        let loaded = await LinkPreviewStore.load(url)
        guard !Task.isCancelled, linkPreviewURL == url else { return }
        // Only a picture is sent: without one the message goes as plain text, so the panel leaves.
        if let loaded, loaded.imageFile != nil { linkPreview = loaded } else { linkPreviewURL = nil }
    }

    private func interruptRecording() {
        if recording.phase == .arming {
            recording.discard()
        } else if recording.phase == .holding || recording.phase == .locked {
            recording.finish()
        }
    }

    private func sendText() {
        // Sent text waiting for its bubble must not send twice.
        guard !sendingText, clearOnArrival == nil, !trimmed.isEmpty else { return }
        let (draft, message, context) = (text, trimmed, mode)
        let hidesLinkPreview = typedURL != nil && typedURL == dismissedLinkURL
        let isEdit = if case .edit = context { true } else { false }
        // Only a loaded preview with a picture goes along; one still loading isn't waited for.
        let preview = sendsLinkPreviews && !isEdit && !hidesLinkPreview && linkPreviewURL == typedURL ? linkPreview : nil
        sendingText = true
        // The store shows a pending row before core answers; the field clears in the frame that row lands.
        if !isEdit {
            clearOnArrival = draft
            SendFlight.prepare()
        }
        Task {
            let success = await onSendText(message, context, hidesLinkPreview, preview?.imageFile == nil ? nil : preview)
            sendingText = false
            if success {
                if mode == context { mode = nil }
                if isEdit { return }
                if newestMessageId == nil { clearSentText() }
                // shortcut: a send whose row never shows (no newestMessageId) still clears after 0.5 s.
                try? await Task.sleep(for: .milliseconds(500))
                clearSentText()
            } else {
                // Nothing was sent: give the text and the reply back unless the user already typed something new.
                clearOnArrival = nil
                SendFlight.reset()
                if text.isEmpty {
                    withTransaction(Transaction(animation: nil)) { text = draft }
                    if mode == nil { mode = context }
                }
            }
        }
    }

    private func clearSentText() {
        guard let draft = clearOnArrival else { return }
        clearOnArrival = nil
        guard text == draft else { return }
        withTransaction(Transaction(animation: nil)) { text = "" }
        dismissedLinkURL = nil
        // The reply bar leaves with the text; a failed send puts it back.
        if case .reply = mode { mode = nil }
    }

    private func sendSticker(_ file: URL, name: String) {
        let context = mode
        expandPanel(false)
        Task { if await onSendSticker(file, name), case .reply = context, mode == context { mode = nil } }
    }

    /// A GIF from the panel goes as it is; the typed text stays in the field.
    private func sendGif(_ result: InlineResult) {
        let context = mode
        expandPanel(false)
        Task { if await onSendInline(result, .gif), case .reply = context, mode == context { mode = nil } }
    }

    /// The panel's GIF search is the composer's `@gif` search; a typed message is never replaced by it.
    private func searchGifs() {
        keyboard = .text
        guard trimmed.isEmpty else { return }
        pickSuggestion(.gif)
    }

    /// The query leaves the field at once and the strip stays until the message lands, then fades; a failed send gives
    /// the query back.
    private func sendInline(_ result: InlineResult, query: InlineQuery) {
        guard !sendingText else { return }
        let (typed, context) = (text, mode)
        sendingText = true
        sendingInline = query
        withTransaction(Transaction(animation: nil)) { text = "" }
        Task {
            let sent = await onSendInline(result, query.kind)
            sendingText = false
            // The new row rises behind the strip for a beat before the strip fades.
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15).delay(0.1)) { sendingInline = nil }
            if sent {
                if case .reply = context, mode == context { mode = nil }
            } else if text.isEmpty {
                withTransaction(Transaction(animation: nil)) { text = typed }
            }
        }
    }

    private func pick(_ suggestion: ComposerSuggestion) {
        switch suggestion {
        case .search(let kind): pickSuggestion(kind)
        case .member(let member):
            guard let mention else { return }
            mentionInsert = MentionInsert(range: mention.range, text: "@\(member.token) ")
        case .command(let command):
            withTransaction(Transaction(animation: nil)) { text = "/\(command.name)" }
            sendText()
        }
    }

    /// The command in the field with a space, for its arguments.
    private func fill(_ command: BotCommand) {
        withTransaction(Transaction(animation: nil)) { text = "/\(command.name) " }
    }

    /// `@gif ` in the field, without animating the list away: it goes in the same frame, as the query starts.
    private func pickSuggestion(_ kind: InlineQuery.Kind) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { text = "@\(kind.rawValue) " }
    }

    /// Clears an `@gif …` query; it takes the send button's place while one is typed.
    private var clearButton: some View {
        Button {
            withTransaction(Transaction(animation: nil)) { text = "" }
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 19))
                .foregroundStyle(theme.composer.placeholderText)
                .frame(width: 40, height: 34)
                .padding(3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel("Clear")
    }

    private func sendVoice() {
        let context = mode
        Task { if await recording.send(using: onSendVoice), mode == context { mode = nil } }
    }
}

/// Fades in after the card has grown room for it.
private struct LateFadeIn: ViewModifier {
    @State private var shown: Bool

    init(animated: Bool) { _shown = State(initialValue: !animated) }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(.easeOut(duration: 0.15).delay(0.2)) { shown = true } }
    }
}
