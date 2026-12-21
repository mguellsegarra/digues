import AVFAudio
import Photos
import SwiftUI
import UIKit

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
    let stickerFlight: StickerFlight?
    let onSendSticker: (URL, String) async -> Bool
    let onSendInline: (InlineResult, InlineQuery.Kind) async -> Bool
    let onPasteMedia: ([NSItemProvider], String) -> Void
    @Binding var captionSent: String?
    @Binding var insertedCommand: String?
    @Binding var emojiSuggestionQuery: String?
    @Binding var emojiStickerEvent: EmojiStickerSendEvent?
    /// How far the expanded sticker panel lifts the composer, up to the status bar; 0 while it has the keyboard's height.
    @Binding var panelLift: CGFloat
    /// Holds the chat's keyboard room for the sticker panel (true), or lets it go (false): to the system keyboard when
    /// the field keeps the focus (second argument), else the room slides away.
    let holdKeyboardRoom: (Bool, Bool) -> Void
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
    /// Which controls the modern composer shows.
    let chrome: ModernLayout.ChatChrome
    let supportsLocation: Bool
    let supportsContacts: Bool
    let supportsApps: Bool
    /// Opens the attachment sheet on a tab, with the typed text as its caption.
    let onOpenAttachments: (AttachmentSheet.Tab, String) -> Void
    let onCamera: (String) -> Void
    /// A recent photo picked in the attachment keyboard; true once the chat took it over.
    let onPickRecentPhoto: (PHAsset, String) async -> Bool

    @Environment(\.diguesTheme) private var theme
    @Environment(\.modernChat) private var modernChat
    @Environment(\.modernFontFamily) private var modernFontFamily
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }
    @Environment(\.hairline) private var hairline
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.composerPanelDock) private var dock
    @State private var focused = false
    /// The bar's top in the window, without the panel's lift.
    @State private var top: CGFloat = 0
    @State private var height: CGFloat = 0
    /// A reply loaded with the chat shows in the first frame; a later one fades in.
    @State private var appeared = false
    @State private var hasSelection = false
    @State private var keyboard = ComposerKeyboard.text
    /// Whether the attachment keyboard replaced the system keyboard, which closing it hands back.
    @State private var attachmentsOpenedFromKeyboard = false
    @State private var text: String
    @State private var beforeEdit = ""
    @State private var sendingText = false
    @State private var clearOnArrival: String?
    /// True while `clearSentText` dismisses the reply bar so `SendFlight` owns the history transition.
    @State private var clearingSentReply = false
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
        stickerFlight: StickerFlight? = nil,
        onSendSticker: @escaping (URL, String) async -> Bool = { _, _ in false },
        onSendInline: @escaping (InlineResult, InlineQuery.Kind) async -> Bool = { _, _ in false },
        onPasteMedia: @escaping ([NSItemProvider], String) -> Void = { _, _ in },
        captionSent: Binding<String?> = .constant(nil), insertedCommand: Binding<String?> = .constant(nil),
        emojiSuggestionQuery: Binding<String?> = .constant(nil),
        emojiStickerEvent: Binding<EmojiStickerSendEvent?> = .constant(nil),
        panelLift: Binding<CGFloat> = .constant(0),
        holdKeyboardRoom: @escaping (Bool, Bool) -> Void = { _, _ in },
        loadChatStickers: @escaping () async -> [String] = { [] },
        newestMessageId: Int? = nil, aboveMinimizedApp: Bool = false, mentions: MentionRoster = MentionRoster(),
        botCommands: [BotCommand] = [],
        rankSuggestions: @escaping ([ComposerSuggestion]) -> [ComposerSuggestion] = { $0 },
        recording: VoiceRecording = VoiceRecording(),
        dictation: VoiceDictation = VoiceDictation(),
        chrome: ModernLayout.ChatChrome = ModernLayout.ChatChrome(),
        supportsLocation: Bool = true,
        supportsContacts: Bool = true,
        supportsApps: Bool = true,
        onOpenAttachments: @escaping (AttachmentSheet.Tab, String) -> Void = { _, _ in },
        onCamera: @escaping (String) -> Void = { _ in },
        onPickRecentPhoto: @escaping (PHAsset, String) async -> Bool = { _, _ in false },
        onLeave: @escaping (String, ComposerMode?) -> Void = { _, _ in }
    ) {
        self.aboveMinimizedApp = aboveMinimizedApp
        self.isSearching = isSearching
        self.keyboardPresented = keyboardPresented
        _mode = mode
        self.onLeave = onLeave
        _text = State(initialValue: draft)
        _recording = State(initialValue: recording)
        _dictation = State(initialValue: dictation)
        self.onSendText = onSendText
        self.onAttach = onAttach
        self.onSendVoice = onSendVoice
        self.stickerFlight = stickerFlight
        self.onSendSticker = onSendSticker
        self.onSendInline = onSendInline
        self.onPasteMedia = onPasteMedia
        _captionSent = captionSent
        _insertedCommand = insertedCommand
        _emojiSuggestionQuery = emojiSuggestionQuery
        _emojiStickerEvent = emojiStickerEvent
        _panelLift = panelLift
        self.holdKeyboardRoom = holdKeyboardRoom
        self.loadChatStickers = loadChatStickers
        self.newestMessageId = newestMessageId
        self.mentions = mentions
        self.botCommands = botCommands
        self.rankSuggestions = rankSuggestions
        self.chrome = chrome
        self.supportsLocation = supportsLocation
        self.supportsContacts = supportsContacts
        self.supportsApps = supportsApps
        self.onOpenAttachments = onOpenAttachments
        self.onCamera = onCamera
        self.onPickRecentPhoto = onPickRecentPhoto
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isEditing: Bool { if case .edit = mode { true } else { false } }
    private var recordingVisible: Bool { recording.phase != .idle && recording.phase != .arming }
    private var dictationActive: Bool { dictation.phase != .idle }
    private var panelActive: Bool { recordingVisible || dictationActive }
    private var voicePreview: Bool { recording.phase == .preview || recording.phase == .sending }
    /// Whether the card holds the send button when no dictation covers it.
    private var typedSend: Bool { voicePreview || (!recordingVisible && (!trimmed.isEmpty || isEditing)) }
    private var showSend: Bool { !dictationActive && typedSend }
    /// While the panel is up, the expand button takes the microphone's place.
    private var panelShown: Bool { focused && keyboard == .panel && !isEditing }
    private var showStickersButton: Bool { !modernChat || chrome.stickers }
    private var showCameraButton: Bool { modernChat && chrome.camera && !showSend && !panelActive }
    private var showVoiceNoteButton: Bool { !modernChat || chrome.voiceNote }
    /// The attachment keyboard shows in place of the system keyboard; the `+` turns into an `×` meanwhile.
    private var attachmentsShown: Bool { modernChat && focused && keyboard == .attachments && !isEditing && !panelActive }
    private var hideOuterMic: Bool { showSend || dictationActive || panelShown || !showVoiceNoteButton }
    /// Stays on under a dictation, so the hidden field keeps its width and the card its height.
    private var showDictationButton: Bool {
        TranscriptionSettings.shared.dictationEnabled && !isEditing && !recordingVisible && inlineQuery == nil
            && (!modernChat || typedSend)
    }
    private var showsExternalSend: Bool { modernChat && showSend && inlineQuery == nil }
    private var externalTrailingButton: Bool {
        modernChat ? (showsExternalSend || dictationActive || panelShown) : !showSend
    }
    private var innerTrailingPadding: CGFloat {
        if !modernChat {
            return showSend ? Self.sendSlotWidth : 0
        }
        if showSend && inlineQuery != nil {
            return Self.sendSlotWidth
        }
        return externalTrailingButton || !showVoiceNoteButton ? 0 : 40
    }
    /// Only a link whose preview will be sent shows a panel.
    private var typedURL: URL? {
        sendsLinkPreviews && !isEditing && !MessageLinks.isBotCommand(text) ? MessageLinks.firstWebURL(in: text) : nil
    }
    /// `@gif …` / `@pic …` typed as a new message.
    private var inlineQuery: InlineQuery? { isEditing || panelActive ? nil : InlineQuery.parse(text) }
    /// The searches offered while `@` and the start of a name are typed.
    private var inlineSuggestions: [InlineQuery.Kind] {
        isEditing || panelActive ? [] : InlineQuery.suggestions(for: text)
    }
    /// Ensures a cached `@query` still matches `text` at its range (e.g. after a programmatic text replacement).
    static func activeMention(_ mention: MentionRoster.Query?, in text: String) -> MentionRoster.Query? {
        guard let mention, MentionRoster.query(in: text, caret: NSMaxRange(mention.range)) == mention else { return nil }
        return mention
    }

    /// Matching searches and members, ranked by usage frequency; `/` lists commands in the bot's own order.
    private var suggestions: [ComposerSuggestion] {
        if isEditing || panelActive { return [] }
        let commands = BotCommands.suggestions(for: text, in: botCommands)
        if !commands.isEmpty { return commands.map(ComposerSuggestion.command) }
        let members = Self.activeMention(mention, in: text).map { mentions.suggestions(for: $0.text) } ?? []
        let all = inlineSuggestions.map(ComposerSuggestion.search) + members.map(ComposerSuggestion.member)
        return all.count > 1 ? rankSuggestions(all) : all
    }
    /// The strip stays on the query whose result is being sent until the message lands, then fades.
    private var stripQuery: InlineQuery? { inlineQuery ?? sendingInline }
    /// A single emoji in the field triggers the inline sticker suggestion sheet.
    private var activeEmojiQuery: String? {
        guard !isEditing, !panelActive, !isSearching, clearOnArrival == nil, sendingInline == nil else { return nil }
        return EmojiStickerQuery.extract(from: text, hasSelection: hasSelection)
    }

    static func dismissesKeyboard(translation: CGSize, predictedEnd: CGSize, hasSelection: Bool) -> Bool {
        !hasSelection && translation.height > 20 && predictedEnd.height - translation.height > 40
            && translation.height > abs(translation.width) * 1.5
    }

    private var controls: some View {
        let insets = DiguesMetrics.Composer.insets(
            keyboardPresented: keyboardPresented,
            safeBottom: aboveMinimizedApp ? 0 : UIApplication.shared.activeWindow?.safeAreaInsets.bottom ?? 0)
        let horizontalInset: CGFloat = (modernChat && !keyboardPresented) ? 16 : insets.horizontal
        return HStack(alignment: .bottom, spacing: DiguesMetrics.Composer.elementGap) {
            if !panelActive {
                ComposerAttachButton(
                    enabled: !isEditing, color: theme.composer.inputText, glassTint: theme.chrome.glassPanelTint,
                    discardedAt: discardedAt, reduceMotion: reduceMotion, isAttachmentsOpen: attachmentsShown
                ) {
                    DiguesHaptics.impact(.light)
                    if modernChat { toggleAttachments() } else { onAttach(isEditing ? "" : text) }
                }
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
                if !panelActive, typedURL != nil, typedURL != dismissedLinkURL, let linkPreviewURL {
                    ComposerLinkPreview(url: linkPreviewURL, preview: linkPreview) { dismissedLinkURL = typedURL }
                        .transition(.opacity)
                }
                // Bottom: the recording bar stays level with the outer mic when a long draft makes the card taller.
                ZStack(alignment: .bottom) {
                    // Keep the text view's keyboard and the microphone at their touch-down height.
                    // Never toggle `.allowsHitTesting` on the text view: `isUserInteractionEnabled = false` resigns first responder.
                    HStack(alignment: .bottom, spacing: 0) {
                        field
                        Group {
                            if showDictationButton { dictationToggle }
                            if showStickersButton { emojiToggle }
                            if showCameraButton { cameraButton }
                        }
                        .padding(.bottom, rowLift)
                        .allowsHitTesting(!panelActive)
                    }
                    // The card takes the attach button's slot while recording or dictating; the hidden field keeps its width.
                    .padding(.leading, panelActive ? 40 + DiguesMetrics.Composer.elementGap : 0)
                    .opacity(panelActive ? 0 : 1)
                    .accessibilityHidden(panelActive)

                    if recordingVisible {
                        RecordingPanel(recording: recording, keyboardPresented: keyboardPresented)
                            .frame(minHeight: fieldRow)
                            .disabled(recording.phase == .sending)
                    } else if dictationActive {
                        DictationPanel(
                            dictation: dictation, onCancel: dictation.cancel, onInsert: { finishDictation(.insert) }
                        )
                        .frame(minHeight: fieldRow)
                    }
                }
                // Complementary to the card's outer trailing padding so the text width and emoji toggle stay fixed.
                .padding(.trailing, innerTrailingPadding)
                .overlay(alignment: .bottomTrailing) {
                    if showSend, inlineQuery != nil {
                        clearButton.padding(.bottom, rowLift).transition(.opacity)
                    } else if !modernChat, showSend {
                        sendButton.transition(ComposerSendEntrance(reduceMotion: reduceMotion))
                    }
                }
                .background(SendSourceMarker(kind: .field))
            }
            .clipShape(RoundedRectangle(cornerRadius: fieldRadius, style: .continuous))
            .background { ComposerCardGlass(tint: theme.chrome.glassPanelTint, radius: fieldRadius) }
            .contentShape(RoundedRectangle(cornerRadius: fieldRadius, style: .continuous))
            // Over the history, so it doesn't move; it leaves at once when a search is picked.
            .background(alignment: .top) { InlineSuggestionPanel(items: suggestions, onPick: pick, onFill: fill) }
            // The keyboard itself can't be swiped by an app, so a downward flick on the bar just above it closes it.
            // A selection handle can flick just as fast as a finger swiping the bar.
            .simultaneousGesture(
                DragGesture(minimumDistance: 12).onEnded { drag in
                    // Expanded, a drag down on the composer collapses the panel instead.
                    guard focused, !panelActive, panelLift == 0,
                        Self.dismissesKeyboard(
                            translation: drag.translation, predictedEnd: drag.predictedEndTranslation, hasSelection: hasSelection)
                    else { return }
                    focused = false
                }
            )
            .padding(.trailing, externalTrailingButton ? 40 + DiguesMetrics.Composer.elementGap : 0)
        }
        .overlay(alignment: .bottomTrailing) {
            RecordingMicrophone(recording: recording, keyboardPresented: keyboardPresented, send: sendVoice)
                .opacity(hideOuterMic ? 0 : 1)
                .animation(reduceMotion ? nil : .easeInOut(duration: ComposerSendEntrance.alphaDuration), value: hideOuterMic)
                .offset(x: !modernChat && showSend ? 56 : 0)
                .scaleEffect(dictationActive || (modernChat && showSend) ? 0.6 : 1)
                .allowsHitTesting(!hideOuterMic)
                .accessibilityHidden(hideOuterMic)
        }
        .overlay(alignment: .bottomTrailing) {
            if dictationActive {
                DictationSendButton(dictation: dictation) { finishDictation(.send) }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if panelShown, !showSend, !panelActive { expandButton.transition(.opacity) }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsExternalSend {
                sendButton.transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : DiguesMotion.panelExpansion, value: showSend)
        .animation(reduceMotion ? nil : .easeInOut(duration: ComposerSendEntrance.alphaDuration), value: panelShown)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: panelActive)
        .padding(.horizontal, horizontalInset)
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
        .animation(
            reduceMotion ? nil : suggestions.isEmpty ? .easeOut(duration: 0.15) : .spring(duration: 0.4),
            value: suggestions
        )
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
            panelLift = max(0, panelLift - grown)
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
                if focused {
                    focused = false
                    holdKeyboardRoom(false, false)
                } else {
                    keyboard = .text
                }
                mention = nil
                interruptRecording()
                dictation.cancel()
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: mode)
        .onChange(of: mode, initial: true) { old, new in
            if clearingSentReply {
                clearingSentReply = false
            } else {
                animateAccessoryHeight()
            }
            mention = nil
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
        .onChange(of: linkPreviewURL) { _, _ in animateAccessoryHeight() }
        .task(id: typedURL) { await loadLinkPreview() }
        .onChange(of: newestMessageId) { _, _ in clearSentText() }
        .onChange(of: captionSent) { _, sent in
            guard let sent else { return }
            captionSent = nil
            if text == sent, !sent.isEmpty {
                mention = nil
                dock?.clearNextHeightAnimation()
                withTransaction(Transaction(animation: nil)) { text = "" }
            }
        }
        .onChange(of: activeEmojiQuery, initial: true) { _, query in
            emojiSuggestionQuery = query
        }
        .onChange(of: emojiStickerEvent) { _, event in
            guard let event else { return }
            emojiStickerEvent = nil
            switch event {
            case .clear(let sent):
                if EmojiStickerQuery.extract(from: text) == sent {
                    mention = nil
                    dock?.clearNextHeightAnimation()
                    withTransaction(Transaction(animation: nil)) { text = "" }
                }
            case .restore(let draft):
                if text.isEmpty {
                    dock?.clearNextHeightAnimation()
                    withTransaction(Transaction(animation: nil)) { text = draft }
                }
            }
        }
        .onChange(of: insertedCommand) { _, command in
            guard let command else { return }
            insertedCommand = nil
            if case .edit = mode { return }
            mention = nil
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = command + " "
            } else if text.last?.isWhitespace == true {
                text += command + " "
            } else {
                text += " " + command + " "
            }
            keyboard = .text
            focused = true
        }
        .onChange(of: panelShown) {
            guard !panelShown, panelLift > 0 else { return }
            // On the same slide as the collapse button: the room slides away under it.
            expandPanel(false)
        }
        // Any panel holds the keyboard's room; going from one to the other keeps it pinned.
        .onChange(of: focused && keyboard != .text) { _, open in if !open { holdKeyboardRoom(false, focused) } }
        .onChange(of: isEditing || recordingVisible || dictationActive) { _, busy in
            if busy, keyboard == .attachments {
                if attachmentsOpenedFromKeyboard || isEditing {
                    keyboard = .text
                } else {
                    closeAttachments()
                }
            }
        }
        .onAppear { appeared = true }
        // The panel's first screen of stickers is decoded before it opens, so it never shows empty cells.
        .task {
            await StickerLibrary.shared.reload().value
            await StickerLibrary.shared.warmPanel()
        }
        // Loaded with the chat, so the panel has them in its first frame.
        .task { chatStickers = await loadChatStickers() }
        .sheet(isPresented: $showsStickerSettings) {
            NavigationStack { StickerSettingsView(isSheet: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                interruptRecording()
                interruptDictation()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                interruptRecording()
                interruptDictation()
            }
        }
        .onDisappear {
            emojiSuggestionQuery = nil
            recording.discard()
            dictation.cancel()
            dictation.discardFailed()
            holdKeyboardRoom(false, false)
            panelLift = 0
            // An edit isn't a draft: keep what was typed before it began. Sent text waiting to clear isn't one either.
            onLeave(isEditing ? beforeEdit : (text == clearOnArrival ? "" : text), isEditing ? nil : mode)
        }
        .alert(
            "Voice message", isPresented: Binding(get: { recording.error != nil }, set: { if !$0 { recording.error = nil } })
        ) {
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

    /// One line of the field: the send button fills it and the icons inside the field stay centred on it.
    private var fieldRow: CGFloat {
        ComposerTextView.singleLineHeight(ComposerTextView.font(dynamicTypeSize, family: modernFontFamily))
    }
    private var fieldRadius: CGFloat { floor(fieldRow / 2) }
    private var rowLift: CGFloat { ((fieldRow - DiguesMetrics.Composer.rowHeight) / 2).rounded() }

    /// The send or clear button's slot inside the card (40 + 2 × 3).
    static let sendSlotWidth: CGFloat = 46
    /// Overlap for the trailing controls inside the pill so text never wraps behind them or reflows.
    private var trailingButtonsWidth: CGFloat {
        let inlineWidth: CGFloat =
            (showStickersButton ? 36 : 0) + (showDictationButton ? 32 : 0) + (showCameraButton ? 36 : 0)
        return inlineWidth + (modernChat ? innerTrailingPadding : Self.sendSlotWidth)
    }

    private var field: some View {
        ComposerTextView(
            text: $text, focused: $focused, keyboard: $keyboard, hasSelection: $hasSelection, mention: $mention,
            mentionInsert: mentionInsert,
            textColor: UIColor(theme.composer.inputText), tint: UIColor(theme.accent),
            inlineSearch: !isEditing && !panelActive, mentions: mentions, inputPaused: panelActive,
            stickerPanel: StickerPanel(
                theme: theme, stickerFlight: stickerFlight, emojiOnly: isEditing, chatStickers: chatStickers, onSend: sendSticker,
                onSendGif: sendGif,
                onSearchGifs: searchGifs,
                onSettings: { showsStickerSettings = true }, onKeyboard: { keyboard = .text }),
            attachmentKeyboard: modernChat && keyboard == .attachments ? attachmentKeyboardConfig : nil,
            onPasteMedia: isEditing ? nil : { onPasteMedia($0, text) },
            trailingOverlap: trailingButtonsWidth
        )
        .padding(.trailing, -trailingButtonsWidth)
        .overlay(alignment: .topLeading) {
            // The placeholder goes on the first keystroke, without the field's height animation.
            Text("Message")
                .lineLimit(1)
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
        ComposerDictationToggle(color: theme.accent) { dictation.start() }
    }

    private func finishDictation(_ destination: VoiceDictation.Destination) {
        dictation.finish(destination, onResult: applyDictation)
    }

    /// Adds the transcription to the draft and either leaves it in the field or sends it straight away.
    private func applyDictation(_ spoken: String, destination: VoiceDictation.Destination) {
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
        if destination == .send {
            sendText()
        } else {
            focused = true
        }
    }

    private var cameraButton: some View {
        ComposerCameraButton(enabled: !isEditing, color: theme.composer.inputText) {
            DiguesHaptics.impact(.light)
            onCamera(isEditing ? "" : text)
        }
    }

    /// The `+` opens the attachment keyboard, and closes it as an `×`.
    private func toggleAttachments() {
        if keyboard == .attachments, focused {
            if attachmentsOpenedFromKeyboard {
                // Back to the system keyboard.
                keyboard = .text
            } else {
                closeAttachments()
            }
        } else {
            // Only update the return-to-keyboard flag when coming from `.text`; a detour through stickers preserves it.
            if keyboard == .text {
                attachmentsOpenedFromKeyboard = focused
                // The room is held before the keyboard leaves, so the panel takes its place without a jump.
                holdKeyboardRoom(true, true)
            }
            keyboard = .attachments
            focused = true
        }
    }

    /// Closes the attachment keyboard without flashing the system keyboard; `textViewDidEndEditing` resets `keyboard`.
    private func closeAttachments() {
        if focused {
            focused = false
            holdKeyboardRoom(false, false)
        } else {
            keyboard = .text
            holdKeyboardRoom(false, false)
        }
    }

    private func openAttachments(_ tab: AttachmentSheet.Tab) {
        let caption = isEditing ? "" : text
        closeAttachments()
        onOpenAttachments(tab, caption)
    }

    private var attachmentKeyboardConfig: AttachmentKeyboardConfig {
        AttachmentKeyboardConfig(
            theme: theme, supportsCamera: UIImagePickerController.isSourceTypeAvailable(.camera),
            supportsGif: trimmed.isEmpty,
            supportsContacts: supportsContacts, supportsLocation: supportsLocation, supportsApps: supportsApps,
            barEntries: AttachmentBar.shared.entries, reduceMotion: reduceMotion,
            onSelectRecentPhoto: { asset in
                let taken = await onPickRecentPhoto(asset, isEditing ? "" : text)
                // The photo's editor covers the chat; close only if the user hasn't switched away meanwhile.
                if taken, keyboard == .attachments { closeAttachments() }
                return taken
            },
            onTapPhotos: { openAttachments(.gallery) },
            onTapCamera: {
                let caption = isEditing ? "" : text
                closeAttachments()
                onCamera(caption)
            },
            onTapGif: {
                searchGifs()
                focused = true
            },
            onTapFile: { openAttachments(.file) },
            onTapContact: { openAttachments(.contact) },
            onTapLocation: { openAttachments(.location) },
            onTapApps: { openAttachments(.app) },
            onTapBarEntry: { openAttachments(.entry($0.id)) },
            onTapStickers: {
                keyboard = .panel
                focused = true
            })
    }

    /// The sticker icon inside the field swaps the keyboard for the GIF, sticker and emoji panel, and back.
    private var emojiToggle: some View {
        ComposerStickerToggle(
            showsKeyboard: keyboard == .panel,
            color: modernChat ? theme.composer.inputText : theme.composer.placeholderText,
            reduceMotion: reduceMotion
        ) {
            // The room is held before the keyboard leaves, so the panel takes its place without a jump.
            if keyboard == .text { holdKeyboardRoom(true, true) }
            keyboard = keyboard == .panel ? .text : .panel
            focused = true
        }
    }

    private var expandButton: some View {
        ComposerExpandButton(
            expanded: panelLift > 0, color: theme.composer.inputText, glassTint: theme.chrome.glassPanelTint,
            reduceMotion: reduceMotion
        ) {
            expandPanel(panelLift == 0)
        }
    }

    /// The composer rides the panel's top edge up to the status bar and back, on the panel's own curve.
    private func expandPanel(_ expanded: Bool) {
        let lift = expanded ? max(0, top - (UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 0)) : 0
        guard lift != panelLift else { return }
        // No SwiftUI animation: the composer and the panel slide on Core Animation, from the same transaction.
        var transaction = Transaction(animation: nil)
        transaction.panelSlide = !reduceMotion
        withTransaction(transaction) { panelLift = lift }
    }

    private var sendButton: some View {
        ComposerSendButton(
            editing: isEditing, enabled: !(sendingText || recording.phase == .sending || (isEditing && trimmed.isEmpty)),
            label: voicePreview
                ? String(localized: "Send voice message")
                : isEditing ? String(localized: "Save edit") : String(localized: "Send"),
            color: theme.composer.sendButtonIcon,
            background: modernChat ? theme.accent : theme.composer.sendButtonBackground, height: fieldRow,
            animateEntrance: !modernChat && appeared && !reduceMotion
        ) {
            if voicePreview { sendVoice() } else { sendText() }
        }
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

    /// Saves spoken audio into the field on backgrounding or audio interruption, and lets an active transcription finish.
    private func interruptDictation() {
        if dictation.phase == .starting {
            dictation.cancel()
        } else if dictation.phase == .recording {
            finishDictation(.insert)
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

    private func animateAccessoryHeight() {
        guard appeared, !reduceMotion else { return }
        dock?.animateNextHeight(.spring(duration: 0.3), window: 0.3)
    }

    private func clearSentText() {
        guard let draft = clearOnArrival else { return }
        clearOnArrival = nil
        guard text == draft else { return }
        mention = nil
        dock?.clearNextHeightAnimation()
        withTransaction(Transaction(animation: nil)) { text = "" }
        dismissedLinkURL = nil
        // The reply bar leaves with the text; a failed send puts it back.
        if case .reply = mode {
            clearingSentReply = true
            mode = nil
        }
    }

    private func sendSticker(_ file: URL, name: String) {
        let context = mode
        expandPanel(false)
        let launch = stickerFlight?.latestLaunch(for: file.path)
        Task {
            guard await onSendSticker(file, name) else {
                if let launch { stickerFlight?.cancel(launch) }
                return
            }
            if case .reply = context, mode == context { mode = nil }
        }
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
        mention = nil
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
            guard let mention = Self.activeMention(mention, in: text) else { return }
            mentionInsert = MentionInsert(range: mention.range, text: "@\(member.token) ")
        case .command(let command):
            mention = nil
            withTransaction(Transaction(animation: nil)) { text = "/\(command.name)" }
            sendText()
        }
    }

    /// The command in the field with a space, for its arguments.
    private func fill(_ command: BotCommand) {
        mention = nil
        withTransaction(Transaction(animation: nil)) { text = "/\(command.name) " }
    }

    /// `@gif ` in the field, without animating the list away: it goes in the same frame, as the query starts.
    private func pickSuggestion(_ kind: InlineQuery.Kind) {
        mention = nil
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { text = "@\(kind.rawValue) " }
    }

    /// Clears an `@gif …` query; it takes the send button's place while one is typed.
    private var clearButton: some View {
        ComposerIconButton(
            systemName: "xmark.circle.fill", pointSize: 19, color: theme.composer.placeholderText,
            label: String(localized: "Clear")
        ) {
            mention = nil
            withTransaction(Transaction(animation: nil)) { text = "" }
        }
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
