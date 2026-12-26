import AVFAudio
import SwiftUI

struct ComposerBar: View {
    @Binding var mode: ComposerMode?
    let isSearching: Bool
    let keyboardPresented: Bool
    let keyboardHold: KeyboardHold?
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
    let onCamera: ((String) -> Void)?

    @Environment(\.diguesTheme) private var theme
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
        keyboardHold: KeyboardHold? = nil,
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
        onCamera: ((String) -> Void)? = nil,
        onLeave: @escaping (String, ComposerMode?) -> Void = { _, _ in }
    ) {
        self.aboveMinimizedApp = aboveMinimizedApp
        self.isSearching = isSearching
        self.keyboardPresented = keyboardPresented
        self.keyboardHold = keyboardHold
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
        self.onCamera = onCamera
    }

    private var isKeyboardPresented: Bool { keyboardHold?.isPresented ?? keyboardPresented }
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
    private var reservesVoiceSlot: Bool { ComposerSettings.shared.showVoiceMessage || recording.phase != .idle }
    private var hideOuterMic: Bool { !reservesVoiceSlot || showSend || dictationActive || panelShown }
    /// Stays on under a dictation, so the hidden field keeps its width and the card its height.
    private var showDictationButton: Bool {
        TranscriptionSettings.shared.dictationEnabled && !isEditing && !recordingVisible && inlineQuery == nil
    }
    private var showEmojiToggle: Bool {
        panelShown || (ComposerSettings.shared.showStickers && !typedSend)
    }
    private var showCameraButton: Bool {
        ComposerSettings.shared.showCamera && onCamera != nil && !showSend && !panelActive
    }
    private var showsExternalSend: Bool { showSend && inlineQuery == nil }
    private var externalTrailingButton: Bool {
        showsExternalSend || dictationActive || panelShown
    }
    private var innerTrailingPadding: CGFloat {
        if showSend && inlineQuery != nil {
            return Self.sendSlotWidth
        }
        return ComposerSettings.innerTrailingPadding(
            showVoiceMessage: !externalTrailingButton && reservesVoiceSlot,
            showDictation: showDictationButton,
            showCamera: showCameraButton,
            showStickers: showEmojiToggle
        )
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
        let keyboardPresented = isKeyboardPresented
        let insets = DiguesMetrics.Composer.insets(
            keyboardPresented: keyboardPresented,
            safeBottom: aboveMinimizedApp ? 0 : UIApplication.shared.activeWindow?.safeAreaInsets.bottom ?? 0)
        return HStack(alignment: .bottom, spacing: DiguesMetrics.Composer.elementGap) {
            if !panelActive {
                ComposerAttachButton(
                    enabled: true, isEditing: isEditing, color: theme.composer.inputText,
                    glassTint: theme.chrome.glassPanelTint, discardedAt: discardedAt, reduceMotion: reduceMotion
                ) {
                    DiguesHaptics.impact(.light)
                    if isEditing {
                        self.mode = nil
                    } else {
                        onAttach(text)
                    }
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
                            if showEmojiToggle { emojiToggle }
                            if showCameraButton { cameraButton }
                            if showDictationButton { dictationToggle }
                        }
                        .padding(.bottom, rowLift)
                        .allowsHitTesting(!panelActive)
                    }
                    // The card takes the attach button's slot while recording or dictating; the hidden field keeps its width.
                    .padding(.leading, panelActive ? 40 + DiguesMetrics.Composer.elementGap : 0)
                    .padding(.trailing, innerTrailingPadding)
                    .opacity(panelActive ? 0 : 1)
                    .accessibilityHidden(panelActive)

                    if recordingVisible {
                        RecordingPanel(recording: recording, keyboardPresented: keyboardPresented)
                            .frame(minHeight: fieldRow)
                            .padding(.trailing, externalTrailingButton ? 0 : 40)
                            .disabled(recording.phase == .sending)
                    } else if dictationActive {
                        DictationPanel(
                            dictation: dictation, onCancel: dictation.cancel, onInsert: { finishDictation(.insert) }
                        )
                        .frame(minHeight: fieldRow)
                        .padding(.trailing, externalTrailingButton ? 0 : 40)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if showSend, inlineQuery != nil {
                        clearButton.padding(.bottom, rowLift).transition(.opacity)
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
        .modifier(
            ComposerTrailingButtonsModifier(
                recording: recording,
                dictation: dictation,
                keyboardPresented: keyboardPresented,
                showSend: showSend,
                hideOuterMic: hideOuterMic,
                dictationActive: dictationActive,
                panelShown: panelShown,
                panelActive: panelActive,
                showsExternalSend: showsExternalSend,
                reduceMotion: reduceMotion,
                sendVoice: sendVoice,
                finishDictation: finishDictation,
                expandButton: { expandButton },
                sendButton: { sendButton }
            )
        )
        .animation(reduceMotion ? nil : DiguesMotion.panelExpansion, value: showSend)
        .animation(reduceMotion ? nil : .easeInOut(duration: ComposerSendEntrance.alphaDuration), value: panelShown)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: panelActive)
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
        .animation(
            reduceMotion ? nil : suggestions.isEmpty ? .easeOut(duration: 0.15) : .spring(duration: 0.4),
            value: suggestions
        )
        .padding(.bottom, insets.bottom)
        .animation(reduceMotion ? nil : DiguesMotion.panelExpansion, value: keyboardPresented)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isSearching { controls }
        }
        .modifier(geometryModifier)
        .modifier(draftObserversModifier)
        .modifier(lifecycleModifier)
        .modifier(interruptionAndAlertsModifier)
    }

    private var geometryModifier: ComposerGeometryModifier {
        ComposerGeometryModifier(
            panelLift: $panelLift,
            top: $top,
            height: $height,
            discardedAt: $discardedAt,
            mention: $mention,
            focused: $focused,
            keyboard: $keyboard,
            recordingPhase: recording.phase,
            isSearching: isSearching,
            onExpandPanel: expandPanel,
            onInterruptRecording: interruptRecording,
            onCancelDictation: dictation.cancel
        )
    }

    private var draftObserversModifier: ComposerDraftObserversModifier {
        ComposerDraftObserversModifier(
            mode: $mode,
            text: $text,
            beforeEdit: $beforeEdit,
            mention: $mention,
            clearingSentReply: $clearingSentReply,
            captionSent: $captionSent,
            emojiSuggestionQuery: $emojiSuggestionQuery,
            focused: $focused,
            linkPreviewURL: linkPreviewURL,
            typedURL: typedURL,
            newestMessageId: newestMessageId,
            activeEmojiQuery: activeEmojiQuery,
            reduceMotion: reduceMotion,
            dock: dock,
            onDiscardRecording: recording.discard,
            onCancelDictation: dictation.cancel,
            onAnimateAccessoryHeight: animateAccessoryHeight,
            onLoadLinkPreview: loadLinkPreview,
            onClearSentText: clearSentText
        )
    }

    private var lifecycleModifier: ComposerLifecycleModifier {
        ComposerLifecycleModifier(
            text: $text,
            mention: $mention,
            focused: $focused,
            keyboard: $keyboard,
            panelLift: $panelLift,
            appeared: $appeared,
            emojiStickerEvent: $emojiStickerEvent,
            insertedCommand: $insertedCommand,
            showsStickerSettings: $showsStickerSettings,
            chatStickers: $chatStickers,
            panelShown: panelShown,
            dock: dock,
            isEditing: { isEditing },
            onExpandPanel: expandPanel,
            onHoldKeyboardRoom: holdKeyboardRoom,
            onLoadChatStickers: loadChatStickers
        )
    }

    private var interruptionAndAlertsModifier: ComposerInterruptionAndAlertsModifier {
        ComposerInterruptionAndAlertsModifier(
            text: $text,
            mode: $mode,
            panelLift: $panelLift,
            scenePhase: scenePhase,
            recording: recording,
            dictation: dictation,
            isEditing: { isEditing },
            beforeEdit: { beforeEdit },
            clearOnArrival: { clearOnArrival },
            onHoldKeyboardRoom: holdKeyboardRoom,
            onInterruptRecording: interruptRecording,
            onInterruptDictation: interruptDictation,
            onApplyDictation: applyDictation,
            onLeave: onLeave,
            onClearEmojiSuggestion: { emojiSuggestionQuery = nil }
        )
    }

    private struct ComposerTrailingButtonsModifier<Expand: View, Send: View>: ViewModifier {
        let recording: VoiceRecording
        let dictation: VoiceDictation
        let keyboardPresented: Bool
        let showSend: Bool
        let hideOuterMic: Bool
        let dictationActive: Bool
        let panelShown: Bool
        let panelActive: Bool
        let showsExternalSend: Bool
        let reduceMotion: Bool
        let sendVoice: () -> Void
        let finishDictation: (VoiceDictation.Destination) -> Void
        @ViewBuilder let expandButton: () -> Expand
        @ViewBuilder let sendButton: () -> Send

        func body(content: Content) -> some View {
            content
                .overlay(alignment: .bottomTrailing) {
                    RecordingMicrophone(recording: recording, keyboardPresented: keyboardPresented, send: sendVoice)
                        .opacity(hideOuterMic ? 0 : 1)
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: ComposerSendEntrance.alphaDuration), value: hideOuterMic
                        )
                        .scaleEffect(dictationActive || showSend ? 0.6 : 1)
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
                    if panelShown, !showSend, !panelActive { expandButton().transition(.opacity) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if showsExternalSend {
                        sendButton().transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                    }
                }
        }
    }

    private struct ComposerGeometryModifier: ViewModifier {
        @Binding var panelLift: CGFloat
        @Binding var top: CGFloat
        @Binding var height: CGFloat
        @Binding var discardedAt: Date?
        @Binding var mention: MentionRoster.Query?
        @Binding var focused: Bool
        @Binding var keyboard: ComposerKeyboard
        let recordingPhase: VoiceRecording.Phase
        let isSearching: Bool
        let onExpandPanel: (Bool) -> Void
        let onInterruptRecording: () -> Void
        let onCancelDictation: () -> Void

        func body(content: Content) -> some View {
            content
                // The rest position: while expanded, the composer sits under the status bar.
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .global).minY
                } action: {
                    if panelLift == 0 { top = $0 }
                }
                // A rotation changes the room above the composer; the panel collapses instead of keeping a stale lift.
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: { _ in
                    if panelLift > 0 { onExpandPanel(false) }
                }
                // A taller field grows the composer upward; the expanded panel gives up that room at once, so the
                // composer stays under the status bar.
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { new in
                    let grown = new - height
                    height = new
                    guard panelLift > 0, grown != 0 else { return }
                    panelLift = max(0, panelLift - grown)
                }
                .onChange(of: recordingPhase) { old, new in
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
                        mention = nil
                        onInterruptRecording()
                        onCancelDictation()
                    }
                }
        }
    }

    private struct ComposerDraftObserversModifier: ViewModifier {
        @Binding var mode: ComposerMode?
        @Binding var text: String
        @Binding var beforeEdit: String
        @Binding var mention: MentionRoster.Query?
        @Binding var clearingSentReply: Bool
        @Binding var captionSent: String?
        @Binding var emojiSuggestionQuery: String?
        @Binding var focused: Bool
        let linkPreviewURL: URL?
        let typedURL: URL?
        let newestMessageId: Int?
        let activeEmojiQuery: String?
        let reduceMotion: Bool
        let dock: ComposerPanelDock?
        let onDiscardRecording: () -> Void
        let onCancelDictation: () -> Void
        let onAnimateAccessoryHeight: () -> Void
        let onLoadLinkPreview: () async -> Void
        let onClearSentText: () -> Void

        func body(content: Content) -> some View {
            content
                .animation(reduceMotion ? nil : .spring(duration: 0.3), value: mode)
                .onChange(of: mode, initial: true) { old, new in
                    if clearingSentReply {
                        clearingSentReply = false
                    } else {
                        onAnimateAccessoryHeight()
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
                        onDiscardRecording()
                        onCancelDictation()
                        focused = true
                    }
                }
                .animation(reduceMotion ? nil : .spring(duration: 0.3), value: linkPreviewURL)
                .onChange(of: linkPreviewURL) { _, _ in onAnimateAccessoryHeight() }
                .task(id: typedURL) { await onLoadLinkPreview() }
                .onChange(of: newestMessageId) { _, _ in onClearSentText() }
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
        }
    }

    private struct ComposerLifecycleModifier: ViewModifier {
        @Binding var text: String
        @Binding var mention: MentionRoster.Query?
        @Binding var focused: Bool
        @Binding var keyboard: ComposerKeyboard
        @Binding var panelLift: CGFloat
        @Binding var appeared: Bool
        @Binding var emojiStickerEvent: EmojiStickerSendEvent?
        @Binding var insertedCommand: String?
        @Binding var showsStickerSettings: Bool
        @Binding var chatStickers: [String]
        let panelShown: Bool
        let dock: ComposerPanelDock?
        let isEditing: () -> Bool
        let onExpandPanel: (Bool) -> Void
        let onHoldKeyboardRoom: (Bool, Bool) -> Void
        let onLoadChatStickers: () async -> [String]

        func body(content: Content) -> some View {
            content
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
                    if isEditing() { return }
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
                    onExpandPanel(false)
                }
                // On the same slide as the collapse button: the room slides away under it.
                .onChange(of: focused && keyboard == .panel) { _, open in if !open { onHoldKeyboardRoom(false, focused) } }
                .onAppear { appeared = true }
                // The panel's first screen of stickers is decoded before it opens, so it never shows empty cells.
                .task {
                    await StickerLibrary.shared.reload().value
                    await StickerLibrary.shared.warmPanel()
                }
                // Loaded with the chat, so the panel has them in its first frame.
                .task { chatStickers = await onLoadChatStickers() }
                .sheet(isPresented: $showsStickerSettings) {
                    NavigationStack { StickerSettingsView(isSheet: true) }
                }
        }
    }

    private struct ComposerInterruptionAndAlertsModifier: ViewModifier {
        @Binding var text: String
        @Binding var mode: ComposerMode?
        @Binding var panelLift: CGFloat
        let scenePhase: ScenePhase
        let recording: VoiceRecording
        let dictation: VoiceDictation
        let isEditing: () -> Bool
        let beforeEdit: () -> String
        let clearOnArrival: () -> String?
        let onHoldKeyboardRoom: (Bool, Bool) -> Void
        let onInterruptRecording: () -> Void
        let onInterruptDictation: () -> Void
        let onApplyDictation: @MainActor @Sendable (String, VoiceDictation.Destination) -> Void
        let onLeave: (String, ComposerMode?) -> Void
        let onClearEmojiSuggestion: () -> Void

        func body(content: Content) -> some View {
            content
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        onInterruptRecording()
                        onInterruptDictation()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
                    if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                        == AVAudioSession.InterruptionType.began.rawValue
                    {
                        onInterruptRecording()
                        onInterruptDictation()
                    }
                }
                .onDisappear {
                    onClearEmojiSuggestion()
                    recording.discard()
                    dictation.cancel()
                    dictation.discardFailed()
                    onHoldKeyboardRoom(false, false)
                    panelLift = 0
                    // An edit isn't a draft: keep what was typed before it began. Sent text waiting to clear isn't one either.
                    let editing = isEditing()
                    onLeave(editing ? beforeEdit() : (text == clearOnArrival() ? "" : text), editing ? nil : mode)
                }
                .alert(
                    "Voice message",
                    isPresented: Binding(get: { recording.error != nil }, set: { if !$0 { recording.error = nil } })
                ) {
                    Button("OK") { recording.error = nil }
                } message: {
                    Text(recording.error ?? "")
                }
                .alert(
                    "Voice Dictation",
                    isPresented: Binding(get: { dictation.error != nil }, set: { if !$0 { dictation.error = nil } })
                ) {
                    if dictation.canRetry {
                        Button("Discard", role: .cancel) { dictation.discardFailed() }
                        Button("Try Again") { dictation.retry(onResult: onApplyDictation) }
                    } else {
                        Button("OK") { dictation.error = nil }
                    }
                } message: {
                    Text(dictation.error ?? "")
                }
        }
    }

    /// One line of the field: the send button fills it and the icons inside the field stay centred on it.
    private var fieldRow: CGFloat {
        ComposerTextView.singleLineHeight(ComposerTextView.font(dynamicTypeSize))
    }
    private var fieldRadius: CGFloat { floor(fieldRow / 2) }
    private var rowLift: CGFloat { ((fieldRow - DiguesMetrics.Composer.rowHeight) / 2).rounded() }

    /// The send or clear button's slot inside the card (40 + 2 × 3).
    static let sendSlotWidth: CGFloat = DiguesMetrics.Composer.buttonSize + DiguesMetrics.Composer.elementGap
    /// Overlap for the trailing controls inside the pill so text never wraps behind them or reflows.
    private var trailingButtonsWidth: CGFloat {
        let inlineWidth: CGFloat = (showEmojiToggle ? 36 : 0) + (showDictationButton ? 36 : 0) + (showCameraButton ? 36 : 0)
        return inlineWidth + innerTrailingPadding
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
                .padding(.top, ComposerTextView.insets.top - 1)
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
                .padding(.top, ComposerTextView.insets.top - 1)
                .opacity(hint == nil ? 0 : 1)
                .animation(nil, value: hint)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var dictationToggle: some View {
        ComposerDictationToggle(color: theme.composer.inputText) { dictation.start() }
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
            onCamera?(isEditing ? "" : text)
        }
    }

    /// The sticker icon inside the field swaps the keyboard for the GIF, sticker and emoji panel, and back.
    private var emojiToggle: some View {
        ComposerStickerToggle(
            showsKeyboard: keyboard == .panel,
            color: theme.composer.inputText,
            reduceMotion: reduceMotion
        ) {
            // The room is held before the keyboard leaves, so the panel takes its place without a jump.
            DiguesHaptics.impact(.light)
            if keyboard == .text { holdKeyboardRoom(true, true) }
            keyboard = keyboard == .text ? .panel : .text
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
            background: theme.accentFill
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
        DiguesHaptics.impact(.light)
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
                DiguesHaptics.error()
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
        case .search(let kind):
            DiguesHaptics.tap()
            pickSuggestion(kind)
        case .member(let member):
            guard let mention = Self.activeMention(mention, in: text) else { return }
            DiguesHaptics.tap()
            mentionInsert = MentionInsert(range: mention.range, text: "@\(member.token) ")
        case .command(let command):
            mention = nil
            withTransaction(Transaction(animation: nil)) { text = "/\(command.name)" }
            sendText()
        }
    }

    /// The command in the field with a space, for its arguments.
    private func fill(_ command: BotCommand) {
        DiguesHaptics.tap()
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
