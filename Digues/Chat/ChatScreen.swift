import AVFoundation
import Chatmail
import Photos
import QuickLook
import SwiftUI

/// A conversation, drawn with its own accent and background when it has them.
struct ChatScreen: View {
    let session: CoreSession
    let store: ChatStore
    /// The list's row for this chat: the header shows it if the push came before the chat loaded.
    var seed: ChatListItem? = nil
    var initialMessageId: Int? = nil

    var body: some View {
        ChatScreenContent(session: session, store: store, seed: seed, initialMessageId: initialMessageId)
            .appearanceTheme(chat: AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId))
    }
}

private struct ChatScreenContent: View {
    let session: CoreSession
    /// The list's row for this chat: the header shows it if the push came before the chat loaded.
    let seed: ChatListItem?
    private let store: ChatStore
    @State private var composerMode: ComposerMode?
    /// How far the expanded sticker panel lifts the composer; the chat fades under it but doesn't move.
    @State private var panelLift: CGFloat = 0
    /// How far a drag has expanded the panel, so the chat fades with the finger.
    @State private var panelPull = PanelPull()
    /// On screen in the navigation stack; it marks messages seen only while the app is also active.
    @State private var appeared = false
    /// The composer's text when attachments opened; it is their caption and leaves the composer once sent.
    @State private var attachmentCaption = ""
    @State private var captionSent: String?
    @State private var insertedCommand: String?
    @State private var showsAttachments = false
    @State private var attachmentInitialTab: AttachmentSheet.Tab = .gallery
    @State private var showsCamera = false
    @State private var cameraCaption = ""
    @State private var cameraExportTask: Task<Void, Never>?
    @State private var preparedMedia: PreparedReview?
    @State private var mediaError: String?
    @State private var muteTask: Task<Void, Never>?
    @State private var pendingCameraResult: CameraPicker.Result?
    private struct PreparedReview: Identifiable {
        let id = UUID()
        let items: [OutgoingAttachment]
        let caption: String
        let fromCamera: Bool
    }
    @State private var pasted: PastedMedia?
    @State private var quickLookURL: URL?
    @State private var jumpTarget: Int?
    /// The pin the bar shows; nil (or an unpinned id) shows the newest.
    @State private var pinnedShown: Int?
    @State private var searchJump: ChatHistoryView.SearchJump?
    @State private var dateTarget: Int?
    @State private var search: ChatSearch?
    @State private var departingSearch: ChatSearch?
    @State private var listPhase = ResultListPhase.hidden
    @State private var searchRetry = 0
    @State private var searchFocusReady = true
    @Environment(\.tabRouter) private var tabRouter
    @State private var loadingInfo = false
    /// Message Info is loading; a second tap waits for it instead of pushing twice.
    @State private var loadingMessageInfo = false
    /// The profile's store, loaded before its first push and kept for later ones.
    @State private var infoStore: PeerInfoStore?
    @State private var infoPhoto: PeerInfoPhoto?
    @State private var photoPreparation: (request: PhotoRequest, task: Task<Void, Never>)?
    @State private var infoPreparation: Task<Void, Never>?
    @State private var webxdcInfoTask: Task<Void, Never>?
    /// The attachment sheet's photo library, started before the sheet shows.
    @State private var attachmentLibrary: PhotoLibrary?
    private struct ForwardBatch: Identifiable {
        let id = UUID()
        let messageIds: [Int]
    }
    @State private var forwarding: ForwardBatch?
    @State private var selectedMessageIds: Set<Int>?
    @State private var showingOriginal: ChatMessage?
    @State private var addingSticker: ChatMessage?
    @State private var previewingStickerPack: ChatMessage?
    @State private var browsingStickerCatalog: StickerCatalogTarget?
    @State private var stickerToast: StickerPackToast?
    @State private var stickerToastDismissal: Task<Void, Never>?
    @State private var forwardToast: ForwardToast?
    @State private var forwardToastDismissal: Task<Void, Never>?
    @State private var stickerInstallTasks: [Int: (id: UUID, task: Task<Void, Never>)] = [:]
    /// The newest message when an app opened, so closing it shows what arrived meanwhile (a pack the app asked for).
    @State private var newestAtAppOpen: Int?
    @State private var actions = ChatActions()
    @State private var navigationTask = CancellableTask()
    /// A group's members, for `@` suggestions and mention links.
    @State private var mentions = MentionRoster()
    /// The chat's bots and the commands from their status, for `/` suggestions; empty when no member is a bot.
    @State private var bots: [PeerContact] = []
    @State private var botCommands: [BotCommand] = []
    @State private var botsGeneration = 0
    @State private var botsReloadTask: Task<Void, Never>?
    @State private var locations: ChatLocations
    /// The map sheet: a message's place or session, or nil for everyone live in the chat.
    @State private var mapFocus: LocationMapFocus?
    @State private var keyboardHold = KeyboardHold()
    @State private var emojiSuggestionQuery: String?
    @State private var emojiStickerEvent: EmojiStickerSendEvent?
    @State private var confirmsBlock = false
    private struct VCardSheetTarget: Identifiable {
        let messageId: Int
        let vcard: VCardMessageData
        var id: Int { messageId }
    }
    @State private var vcardSheet: VCardSheetTarget?
    @State private var vcardError: String?
    @State private var busyVCardIds: Set<Int> = []
    @Environment(\.diguesTheme) private var theme
    @Environment(AppModel.self) private var model
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isModern: Bool { appearance.settings.resolvedHomeMode == .modern }

    /// Classic home mode keeps today's chrome whatever the Modern layout says.
    private var chatChrome: ModernLayout.ChatChrome {
        isModern ? appearance.settings.resolvedLayout.chat : ModernLayout.ChatChrome(header: .classic, actions: [])
    }

    private var canCall: Bool { CallCoordinator.canCall(store.chat, peer: store.peer) }
    private var isDeviceChat: Bool { store.chat?.isDeviceChat ?? seed?.isDeviceTalk ?? false }
    private var isSelfChat: Bool { store.chat?.isSelfTalk ?? seed?.isSelfTalk ?? false }

    private var resolvedHeaderActions: [ModernLayout.ChatChrome.HeaderAction] {
        isModern
            ? chatChrome.resolvedActions(canCall: canCall, canSearch: !isDeviceChat, canMute: !isDeviceChat && !isSelfChat)
            : []
    }

    private var usesCapsuleHeader: Bool { isModern && chatChrome.header == .capsule }
    /// Kept in the top inset during selection mode so entering/exiting selection never shifts the chat history.
    private var showsCenteredHeader: Bool { isModern && chatChrome.header == .centered && search == nil }
    /// Portion of the centered header (56pt avatar + -6pt overlap + 48pt pill = 98pt) that extends below the 50pt
    /// navigation bar.
    private static let centeredHeaderHeight: CGFloat = 48
    private var showsTopBars: Bool {
        let speaking = MessageSpeech.shared.item?.accountId == store.accountId
        let playing = speaking || VoicePlayback.shared.messageID != nil && !VoicePlayback.shared.recording
        return playing || showsLiveBar || !store.pinned.isEmpty || store.historyReadError != nil
    }
    /// Extra top inset for `centeredHeaderPill` when no top bars are already reserving that space in `safeAreaInset`.
    private var centeredHeaderExtraInset: CGFloat {
        showsCenteredHeader && !showsTopBars ? Self.centeredHeaderHeight : 0
    }

    private var chatModern: ModernAppearance {
        appearance.settings.resolvedModern(
            forChat: AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId))
    }

    private var chatModernFontFamily: ModernFontFamily {
        chatModern.resolvedFont
    }

    private var chatMessageAppearance: MessageAppearance {
        var value = MessageAppearanceStore.shared.appearance
        if isModern {
            let resolved = chatModern
            value.modern = true
            value.fontFamily = resolved.resolvedFont
            value.bubbleShape = resolved.resolvedBubbleShape
            value.bubbleFill = resolved.resolvedBubbleFill
        }
        return value
    }

    init(session: CoreSession, store: ChatStore, seed: ChatListItem?, initialMessageId: Int?) {
        self.session = session
        self.seed = seed
        self.store = store
        _locations = State(initialValue: ChatLocations(client: session.client, accountId: store.accountId, chatId: store.chatId))
        _jumpTarget = State(initialValue: initialMessageId)
        _composerMode = State(initialValue: store.draftReply.map(ComposerMode.reply))
        _bots = State(initialValue: store.members.filter(\.isBot))
        // Needed on frame 0 so `sizeForItemAt` reserves the webxdc icon slot before `bindActions()` runs.
        let initialActions = ChatActions()
        initialActions.accountId = store.accountId
        initialActions.webxdcInfoParent = { [weak store] messageId in
            guard let message = store?.messages.first(where: { $0.id == messageId }),
                message.systemMessageType == "WebxdcInfoMessage"
            else { return nil }
            return message.parentId
        }
        _actions = State(initialValue: initialActions)
    }

    private var chatContent: some View {
        GeometryReader { geometry in
            let historyTopInset = geometry.safeAreaInsets.top + centeredHeaderExtraInset
            ChatHistoryView(
                items: store.historyItems,
                topInset: historyTopInset, bottomInset: geometry.safeAreaInsets.bottom,
                leadingInset: geometry.safeAreaInsets.leading, trailingInset: geometry.safeAreaInsets.trailing,
                actions: actions, jumpTarget: historyTarget, hasNewer: store.hasNewer, hasOlder: store.hasOlder,
                unreadBoundary: store.unreadBoundaryId,
                scrollToNewestRevision: store.scrollToNewestRevision,
                searchQuery: search.map { $0.filter.isEmpty ? "" : $0.resolved?.query ?? "" },
                matchedIds: search?.matchedIds ?? [], searchJump: searchJump,
                showsSearchList: listPhase == .visible && search?.showsList == true && jumpTarget == nil,
                keepsSearchPosition: search == nil && departingSearch != nil,
                onReachEnd: { [store] in store.reachedEnd() }, onShowNewest: { [store] in store.showNewest() },
                onReachPageEdge: { [store] older, visible in
                    store.protectVisible(visible)
                    if older { store.loadOlder() } else { store.loadNewer() }
                },
                messageAppearance: chatMessageAppearance,
                mentions: effectiveMentions, botSenderIds: Set(bots.map(\.id)), keyboardRoom: keyboardHold.held ?? 0,
                saveLinks: store.saveLinks,
                selectedIds: selectedMessageIds,
                onToggleSelection: { ids in
                    guard var selected = selectedMessageIds else { return }
                    MessageSelection.toggle(ids, in: &selected)
                    selectedMessageIds = selected
                },
                onSetSelection: { ids, isSelected in
                    guard var selected = selectedMessageIds else { return }
                    MessageSelection.set(ids, selected: isSelected, in: &selected)
                    selectedMessageIds = selected
                }
            )
            .overlay { historyEdgeEffects(insets: geometry.safeAreaInsets) }
            // The expanded sticker panel covers the chat; only the wallpaper stays behind the status bar. Not 0: a
            // transparent history drops out as the bar's scroll view, and the bar puts its opaque background in.
            .fadedForPanel(panelLift > 0, pull: panelPull, to: 0.02, animation: panelFade)
            .scaleEffect(listPhase.inFront && !reduceMotion ? 0.95 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0), value: listPhase.inFront)
            .accessibilityHidden(listPhase.inFront)
            .allowsHitTesting(!listPhase.inFront)
            .overlay {
                if let search = search ?? departingSearch, search.showsList || listPhase != .hidden {
                    ChatSearchResults(
                        client: session.client, accountId: store.accountId, search: search,
                        insets: geometry.safeAreaInsets, select: chooseMatch
                    )
                    .id(search.resolved)
                    .scaleEffect(listPhase.inFront || reduceMotion ? 1 : 0.95)
                    .animation(
                        reduceMotion ? nil : .spring(duration: listPhase.inFront ? 0.4 : 0.3, bounce: 0), value: listPhase.inFront
                    )
                    .blur(radius: listPhase.inFront || reduceMotion ? 0 : 30)
                    .opacity(listPhase.inFront ? 1 : 0)
                    .allowsHitTesting(listPhase.inFront && self.search === search && search.showsList && search.isCurrent)
                    .accessibilityHidden(!listPhase.inFront)
                }
            }
            .ignoresSafeArea()
            .overlay {
                let stickers = suggestedEmojiStickers
                InlineStickerSearchOverlay(
                    stickers: stickers,
                    query: emojiSuggestionQuery,
                    leftInset: geometry.safeAreaInsets.leading,
                    rightInset: geometry.safeAreaInsets.trailing,
                    bottomInset: geometry.safeAreaInsets.bottom + InlineStickerSearchLayout.bottomGapAboveComposer,
                    isDark: theme.isDark,
                    stickerFlight: actions.stickerFlight,
                    onSelect: sendSuggestedSticker
                )
                .padding(.top, historyTopInset)
                .ignoresSafeArea()
                .allowsHitTesting(!stickers.isEmpty)
            }
            .overlay(alignment: .bottomTrailing) {
                if let search, !search.filter.isEmpty, !search.ids.isEmpty, !search.showsList {
                    ChatSearchArrows(sideInset: searchSideInset, search: search, select: chooseMatch)
                }
            }
            .overlay(alignment: .bottom) {
                if search == nil, panelLift == 0 {
                    if let toast = forwardToast {
                        let canOpen = toast.accountId == store.accountId && toast.chatId != store.chatId
                        ForwardToastView(toast: toast, canOpen: canOpen) {
                            dismissForwardToast()
                            if canOpen {
                                navigationTask.replace {
                                    await tabRouter?.openChat(toast.chatId, session: session, accountId: toast.accountId)
                                }
                            }
                        }
                        .id(toast.id)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    } else if let toast = stickerToast {
                        StickerPackToastView(toast: toast) { dismissStickerToast() }
                            .id(toast.id)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .overlay(alignment: .top) {
                if let search {
                    let top = (UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 0) + SearchPill.activeTopInset
                    searchField(search).offset(y: top - geometry.frame(in: .global).minY)
                }
            }
        }
        .background { NavigationBarPassthrough(isActive: search != nil || panelLift > 0) }
        .overlay(alignment: .top) {
            // Kept outside `.safeAreaInset(edge: .top)` so iOS 26's top scroll-edge blur stays confined to the
            // navigation bar instead of expanding behind the floating header pill, and so the 56pt avatar isn't
            // clipped to the navigation bar's 44pt principal slot.
            if showsCenteredHeader {
                centeredHeader
                    .opacity(selectedMessageIds == nil ? 1 : 0)
                    .allowsHitTesting(selectedMessageIds == nil)
                    .accessibilityHidden(selectedMessageIds != nil)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if search == nil {
                ChatTopBarsView(
                    store: store, locations: locations, showsLiveBar: showsLiveBar,
                    extraTopPadding: showsCenteredHeader ? Self.centeredHeaderHeight : 0,
                    pinnedShown: $pinnedShown, jumpTarget: $jumpTarget, mapFocus: $mapFocus
                )
                .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ZStack(alignment: .bottom) {
                bottomBar
                    .animation(DiguesMotion.standardSpring, value: store.chat?.isContactRequest)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: selectedMessageIds != nil)
                if let search {
                    ChatSearchPanel(
                        client: session.client, accountId: store.accountId, chatId: store.chatId,
                        isGroup: store.chat?.chatType == "Group", knownMembers: infoStore?.members ?? [], search: search,
                        sideInset: searchSideInset, closeToKeyboard: keyboardHold.isPresented,
                        jump: { jumpTarget = $0 },
                        openDay: { id in
                            dateTarget = id
                            searchJump = nil
                            jumpTarget = id
                        }, retry: { searchRetry += 1 })
                }
            }
        }
        .safeAreaPadding(.bottom, keyboardHold.held ?? 0)
        .ignoresSafeArea(.keyboard, edges: keyboardHold.held == nil ? [] : .bottom)
        // Outside the held room: a panel taller than the keyboard would otherwise cut the wallpaper's top off.
        .background { ChatWallpaperView().ignoresSafeArea() }
        .navigationTitle(!isModern && search == nil && selectedMessageIds == nil ? store.chat?.name ?? "" : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(search != nil || panelLift > 0 || selectedMessageIds != nil)
        .toolbar {
            if let selected = selectedMessageIds {
                ToolbarItem(placement: .topBarLeading) {
                    if isModern {
                        Button("Clear") { selectedMessageIds = [] }
                            .font(DiguesTypography.navButton)
                            .foregroundStyle(
                                selected.isEmpty ? theme.chrome.navBarDisabledText : theme.chrome.navBarPrimaryText
                            )
                            .disabled(selected.isEmpty)
                    } else {
                        Button("Clear") { selectedMessageIds = [] }
                            .disabled(selected.isEmpty)
                    }
                }
                ToolbarItem(placement: .principal) {
                    FlexibleMinWidthLayout(preferredMinWidth: 150) {
                        Text(
                            selected.isEmpty
                                ? String(localized: "Select Messages")
                                : String(localized: "\(selected.count) Selected")
                        )
                        .font(DiguesTypography.navTitle)
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .diguesGlassPill(.panel)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    if isModern {
                        Button("Cancel") { exitSelection() }
                            .font(DiguesTypography.navButton)
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                    } else {
                        Button("Cancel") { exitSelection() }
                    }
                }
            } else if search == nil {
                headerToolbar
            }
        }
        .environment(\.chatActions, actions)
        .environment(\.modernChat, isModern)
        .environment(\.modernBubbleFill, isModern ? chatModern.resolvedBubbleFill : .solid)
    }

    @ToolbarContentBuilder private var headerToolbar: some ToolbarContent {
        if usesCapsuleHeader {
            ToolbarItem(placement: .topBarLeading) {
                header.fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
            }
            .sharedBackgroundVisibility(.hidden)
            trailingActionsToolbar
        } else if isModern && chatChrome.header == .centered {
            trailingActionsToolbar
        } else {
            // System glass, so the bar morphs the capsules with push, pop and the interactive pop.
            ToolbarItem(placement: .principal) {
                header.fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
            }
            .sharedBackgroundVisibility(.hidden)
            trailingActionsToolbar
            // The system glass behind a bar button is a capsule that can grow wider than the avatar; ours is a circle.
            ToolbarItem(placement: .topBarTrailing) {
                headerAvatar.fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    @ToolbarContentBuilder private var trailingActionsToolbar: some ToolbarContent {
        if !resolvedHeaderActions.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ForEach(resolvedHeaderActions) { action in
                    headerActionButton(action).fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
                }
            }
            if !usesCapsuleHeader && chatChrome.header != .centered {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }
    }

    @ViewBuilder private func headerActionButton(_ action: ModernLayout.ChatChrome.HeaderAction) -> some View {
        switch action {
        case .audioCall, .videoCall:
            let video = action == .videoCall
            Button {
                guard let chat = store.chat else { return }
                DiguesHaptics.tap()
                model.calls.start(accountId: store.accountId, chat: chat, video: video)
            } label: {
                Image(systemName: video ? "video" : "phone").foregroundStyle(theme.chrome.navBarPrimaryText)
            }
            .disabled(model.calls.call != nil || store.chat == nil)
            .accessibilityLabel(video ? "Video Call" : "Call")
        case .search:
            Button {
                DiguesHaptics.tap()
                openSearch()
            } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.chrome.navBarPrimaryText)
            }
            .accessibilityLabel("Search")
        case .mute:
            if store.chat?.isMuted ?? seed?.isMuted ?? false {
                Button {
                    setChatMuted(seconds: 0)
                } label: {
                    Image(systemName: "bell.slash").foregroundStyle(theme.chrome.navBarPrimaryText)
                }
                .accessibilityLabel("Unmute")
            } else {
                Menu {
                    Button("Mute for 1 Hour", systemImage: "clock") { setChatMuted(seconds: 3600) }
                    Button("Mute for 8 Hours", systemImage: "moon") { setChatMuted(seconds: 8 * 3600) }
                    Button("Mute for 2 Days", systemImage: "calendar") { setChatMuted(seconds: 2 * 86400) }
                    Button("Mute Forever", systemImage: "bell.slash") { setChatMuted(seconds: nil) }
                } label: {
                    Image(systemName: "bell").foregroundStyle(theme.chrome.navBarPrimaryText)
                }
                .accessibilityLabel("Mute")
            }
        }
    }

    private struct MuteDuration: Encodable, Sendable {
        let kind: String
        var duration: Int64?
    }

    /// nil seconds mutes forever; 0 unmutes.
    private func setChatMuted(seconds: Int64?) {
        let mute: MuteDuration =
            switch seconds {
            case .none: MuteDuration(kind: "Forever")
            case .some(0): MuteDuration(kind: "NotMuted")
            case .some(let value): MuteDuration(kind: "Until", duration: value)
            }
        let client = session.client
        let accountId = store.accountId
        let chatId = store.chatId
        muteTask?.cancel()
        muteTask = Task {
            _ = try? await client.request("set_chat_mute_duration", [accountId, chatId, mute], as: CoreNull.self)
            guard !Task.isCancelled else { return }
            store.reload()
        }
    }

    var body: some View {
        chatContent
            .modifier(presentationsModifier)
            .modifier(lifecycleModifier)
    }

    private var presentationsModifier: ChatPresentationsModifier {
        ChatPresentationsModifier(
            session: session, store: store, model: model, actions: actions, locations: locations,
            tabRouter: tabRouter, attachmentLibrary: attachmentLibrary, attachmentInitialTab: attachmentInitialTab,
            attachmentCaption: attachmentCaption, replyTarget: replyTarget,
            showsCamera: $showsCamera, preparedMedia: $preparedMedia, mediaError: $mediaError,
            onCameraResult: { result in
                pendingCameraResult = result
                showsCamera = false
            },
            onCameraDismiss: {
                guard let result = pendingCameraResult else { return }
                pendingCameraResult = nil
                finishCamera(result)
            },
            addingSticker: $addingSticker, previewingPack: $previewingStickerPack,
            browsingCatalog: $browsingStickerCatalog, showsAttachments: $showsAttachments,
            pasted: $pasted, vcardSheet: $vcardSheet, vcardError: $vcardError,
            confirmsBlock: $confirmsBlock, forwarding: $forwarding, showingOriginal: $showingOriginal,
            quickLookURL: $quickLookURL, mapFocus: $mapFocus, composerMode: $composerMode,
            captionSent: $captionSent,
            onExitSelection: { exitSelection() },
            onShowForwardToast: { showForwardToast($0) }
        )
    }

    private var lifecycleModifier: ChatLifecycleModifier {
        ChatLifecycleModifier(
            session: session, store: store, model: model, locations: locations, theme: theme,
            presentsList: presentsList, search: search, searchRetry: searchRetry, photoRequest: photoRequest,
            appeared: $appeared, newestAtAppOpen: $newestAtAppOpen, dateTarget: $dateTarget,
            jumpTarget: $jumpTarget, pinnedShown: $pinnedShown, searchJump: $searchJump,
            composerMode: $composerMode,
            onBindActions: { bindActions() },
            onAnimateResultList: { animateResultList($0) },
            currentSearch: { search },
            onContactsChanged: {
                guard !bots.isEmpty else { return }
                botsReloadTask?.cancel()
                botsReloadTask = Task { await loadBots() }
            },
            onSyncMembers: { syncMembersFromStore() },
            onUpdateBotCommands: { updateBotCommands() },
            onPreparePhoto: { await preparePhoto($0)?.value },
            onDisappearCleanup: {
                navigationTask.cancel()
                appeared = false
                store.isVisible = false
                infoPreparation?.cancel()
                webxdcInfoTask?.cancel()
                webxdcInfoTask = nil
                photoPreparation?.task.cancel()
                photoPreparation = nil
                loadingInfo = false
                stickerToastDismissal?.cancel()
                stickerToastDismissal = nil
                stickerToast = nil
                forwardToastDismissal?.cancel()
                forwardToastDismissal = nil
                forwardToast = nil
                for entry in stickerInstallTasks.values { entry.task.cancel() }
                stickerInstallTasks.removeAll()
                botsReloadTask?.cancel()
                botsReloadTask = nil
                cameraExportTask?.cancel()
                cameraExportTask = nil
                pendingCameraResult = nil
                muteTask?.cancel()
                muteTask = nil
            }
        )
    }

    private struct ChatPresentationsModifier: ViewModifier {
        let session: CoreSession
        let store: ChatStore
        let model: AppModel
        let actions: ChatActions
        let locations: ChatLocations
        let tabRouter: TabRouter?
        let attachmentLibrary: PhotoLibrary?
        let attachmentInitialTab: AttachmentSheet.Tab
        let attachmentCaption: String
        let replyTarget: ChatMessage?
        @Binding var showsCamera: Bool
        @Binding var preparedMedia: PreparedReview?
        @Binding var mediaError: String?
        let onCameraResult: (CameraPicker.Result?) -> Void
        let onCameraDismiss: () -> Void
        @Binding var addingSticker: ChatMessage?
        @Binding var previewingPack: ChatMessage?
        @Binding var browsingCatalog: StickerCatalogTarget?
        @Binding var showsAttachments: Bool
        @Binding var pasted: PastedMedia?
        @Binding var vcardSheet: VCardSheetTarget?
        @Binding var vcardError: String?
        @Binding var confirmsBlock: Bool
        @Binding var forwarding: ForwardBatch?
        @Binding var showingOriginal: ChatMessage?
        @Binding var quickLookURL: URL?
        @Binding var mapFocus: LocationMapFocus?
        @Binding var composerMode: ComposerMode?
        @Binding var captionSent: String?
        let onExitSelection: () -> Void
        let onShowForwardToast: (ForwardToast) -> Void

        func body(content: Content) -> some View {
            content
                .addingSticker(
                    $addingSticker, previewingPack: $previewingPack, browsingCatalog: $browsingCatalog,
                    session: session, actions: actions
                )
                .sheet(isPresented: $showsAttachments) {
                    AttachmentSheet(
                        library: attachmentLibrary, initialTab: attachmentInitialTab, caption: attachmentCaption,
                        locationChat: LocationSharing.ChatKey(accountId: store.accountId, chatId: store.chatId),
                        onSendLocation: { coordinate in
                            let sent = await store.sendLocation(
                                latitude: coordinate.latitude, longitude: coordinate.longitude, quoting: replyTarget)
                            if sent { composerMode = nil }
                            return sent
                        },
                        appsAccountId: store.accountId, appsChatName: store.chat?.name ?? "",
                        contactsClient: session.client,
                        ownProfile: model.profiles.profiles.first { $0.id == store.accountId },
                        makeVCard: { [store] contactId in try await store.makeVCard(contactIds: [contactId]) },
                        loadRecentApps: { await store.appsInChats() },
                        fetchApp: { [store] url, maxBytes in try await store.fetch(url, maxBytes: maxBytes) },
                        onSendPoll: { attachment, draft in
                            let sent = await store.sendPoll(attachment, draft: draft, quoting: replyTarget)
                            if sent { composerMode = nil }
                            return sent
                        }
                    ) { items, caption in
                        let unsent = await store.send(items, caption: caption, quoting: replyTarget)
                        // The reply went with the first attachment; keep it while nothing was sent.
                        if unsent.count < items.count {
                            composerMode = nil
                            // Without a caption (an app, or one the user erased) the composer keeps its draft.
                            if caption != nil { captionSent = attachmentCaption }
                        }
                        return unsent
                    }
                }
                .fullScreenCover(isPresented: $showsCamera, onDismiss: onCameraDismiss) {
                    CameraPicker(onFinish: onCameraResult).ignoresSafeArea()
                }
                .fullScreenCover(item: $preparedMedia) { review in
                    PastedMediaSheet(prepared: review.items, caption: review.caption, fromCamera: review.fromCamera) {
                        items, caption in
                        let unsent = await store.send(items, caption: caption, quoting: replyTarget)
                        if unsent.count < items.count {
                            composerMode = nil
                            if caption != nil { captionSent = review.caption }
                        }
                        return unsent
                    }
                }
                .alert(
                    "Couldn't Prepare Media",
                    isPresented: Binding(get: { mediaError != nil }, set: { if !$0 { mediaError = nil } })
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(mediaError ?? "")
                }
                .fullScreenCover(item: $pasted) { media in
                    PastedMediaSheet(providers: media.providers, caption: media.caption) { items, caption in
                        let unsent = await store.send(items, caption: caption, quoting: replyTarget)
                        if unsent.count < items.count {
                            composerMode = nil
                            captionSent = media.caption
                        }
                        return unsent
                    }
                }
                .modifier(
                    VCardPresentationModifier(
                        client: session.client, accountId: store.accountId, sheet: $vcardSheet, error: $vcardError,
                        onImported: { [weak store] messageId in await store?.refreshVCardStatus(for: messageId) },
                        onOpenContact: { contactId in actions.openContact(contactId) },
                        onOpenProfile: { contactId in actions.openSenderProfile(contactId) })
                )
                .onDrop(of: [.image], isTargeted: nil) { providers in
                    guard store.chat?.canSend == true, !showsAttachments else { return false }
                    pasted = PastedMedia(providers: providers)
                    return true
                }
                .alert(String(localized: "Block \(store.chat?.name ?? "")?"), isPresented: $confirmsBlock) {
                    Button("Block and Delete", role: .destructive) {
                        Task { if await store.block() { tabRouter?.pop() } }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("You will no longer receive messages from this contact, and the chat will be deleted.")
                }
                .sheet(item: $forwarding) { batch in
                    ChatPicker(client: session.client, accountId: store.accountId, profiles: model.profiles.profiles) {
                        accountId, chat in
                        let ids = batch.messageIds
                        onExitSelection()
                        Task {
                            let ok = await store.forward(ids, to: chat.id, in: accountId)
                            guard ok else { return }
                            onShowForwardToast(
                                ForwardToast(
                                    accountId: accountId,
                                    chatId: chat.id,
                                    chatName: chat.name,
                                    isSavedMessages: chat.isSelfTalk,
                                    messageCount: ids.count
                                ))
                        }
                    }
                }
                .sheet(item: $showingOriginal) { OriginalMessageSheet(message: $0) }
                .quickLookPreview($quickLookURL)
                .sheet(item: $mapFocus) { focus in
                    LocationMapScreen(locations: locations, focus: focus, messages: store.messages)
                }
        }
    }

    private struct ChatLifecycleModifier: ViewModifier {
        let session: CoreSession
        let store: ChatStore
        let model: AppModel
        let locations: ChatLocations
        let theme: DiguesTheme
        let presentsList: Bool
        let search: ChatSearch?
        let searchRetry: Int
        let photoRequest: PhotoRequest
        @Binding var appeared: Bool
        @Binding var newestAtAppOpen: Int?
        @Binding var dateTarget: Int?
        @Binding var jumpTarget: Int?
        @Binding var pinnedShown: Int?
        @Binding var searchJump: ChatHistoryView.SearchJump?
        @Binding var composerMode: ComposerMode?
        let onBindActions: () -> Void
        let onAnimateResultList: (Bool) -> Void
        let currentSearch: () -> ChatSearch?
        let onContactsChanged: () -> Void
        let onSyncMembers: () -> Void
        let onUpdateBotCommands: () -> Void
        let onPreparePhoto: (PhotoRequest) async -> Void
        let onDisappearCleanup: () -> Void

        func body(content: Content) -> some View {
            content
                .onChange(of: theme, initial: true) { onBindActions() }
                .onChange(of: model.screens.webxdcDock.presented == nil, initial: true) { _, closed in
                    if !closed {
                        newestAtAppOpen = store.newestId
                    } else if let opened = newestAtAppOpen, store.newestId != opened {
                        store.scrollToNewest()
                    }
                }
                .onChange(of: presentsList) { _, visible in onAnimateResultList(visible) }
                .onChange(of: search?.filter) { dateTarget = nil }
                .onChange(of: jumpTarget, initial: true) { _, id in if let id { store.include(id) } }
                // A new newest pin shows first, wherever the bar was.
                .onChange(of: store.pinned.last?.id) { pinnedShown = nil }
                .task(id: SearchRequest(filter: search?.filter, revision: search?.revision, retry: searchRetry)) {
                    guard let search = currentSearch() else { return }
                    let previous = search.selected
                    if let id = await search.resolve(
                        session.client, accountId: store.accountId, chatId: store.chatId, knownMessages: store.messages),
                        !Task.isCancelled, currentSearch() === search, !search.showsList, id != previous
                    {
                        searchJump = .init(id: id, towardOlder: previous.map { id < $0 } ?? true)
                        jumpTarget = id
                    }
                }
                // A draft read after the push (slow preload) still restores its reply.
                .onChange(of: store.draftReply?.id) {
                    if composerMode == nil, let reply = store.draftReply { composerMode = .reply(reply) }
                }
                .coreEvents(session.events) { event in
                    store.handle(event)
                    locations.handle(event)
                    currentSearch()?.handle(event, accountId: store.accountId, chatId: store.chatId)
                    // A bot's status carries its commands and can change at any message.
                    if event.contextId == store.accountId, event.kind == .unknown("ContactsChanged") {
                        onContactsChanged()
                    }
                }
                // The notification extension may have fetched into this chat from its own process, without events here.
                .onChange(of: model.scenePhase) { _, phase in
                    store.isVisible = appeared && phase == .active
                    if phase == .active { store.reload() }
                }
                .onAppear {
                    appeared = true
                    store.isVisible = model.scenePhase == .active
                    // Webxdc notifications don't increment fresh count, so core may not emit `MsgsNoticed` on open.
                    model.clearDeliveredNotifications(accountId: store.accountId, chatId: store.chatId)
                }
                .task { locations.reload() }
                .onChange(of: store.members, initial: true) { onSyncMembers() }
                .onChange(of: store.messages.last?.id) { onUpdateBotCommands() }
                .task(id: photoRequest) { await onPreparePhoto(photoRequest) }
                .task {
                    // A chat that arrived loaded (ChatPreload) reloads after the push: re-rendering it mid-push holds the
                    // main thread and the bar morph waits. The reload still catches earlier events and marks it noticed.
                    if store.chat != nil {
                        do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                    }
                    store.reload()
                }
                .onDisappear { onDisappearCleanup() }
        }
    }

    private func dismissStickerToast() {
        stickerToastDismissal?.cancel()
        stickerToastDismissal = nil
        withAnimation(DiguesMotion.standardSpring) { stickerToast = nil }
    }

    private func showForwardToast(_ toast: ForwardToast) {
        guard appeared else { return }
        DiguesHaptics.success()
        stickerToastDismissal?.cancel()
        stickerToastDismissal = nil
        forwardToastDismissal?.cancel()
        withAnimation(DiguesMotion.standardSpring) {
            stickerToast = nil
            forwardToast = toast
        }
        forwardToastDismissal = Task {
            // Let the forward sheet finish dismissing so its screen-changed notification doesn't cut off VoiceOver.
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            if appeared {
                UIAccessibility.post(notification: .announcement, argument: toast.announcement)
            }
            do { try await Task.sleep(for: .milliseconds(2600)) } catch { return }
            withAnimation(DiguesMotion.standardSpring) {
                if forwardToast?.id == toast.id {
                    forwardToast = nil
                }
            }
        }
    }

    private func dismissForwardToast() {
        forwardToastDismissal?.cancel()
        forwardToastDismissal = nil
        withAnimation(DiguesMotion.standardSpring) { forwardToast = nil }
    }

    private enum ResultListPhase {
        case hidden, appearing, visible, disappearing
        var inFront: Bool { self == .appearing || self == .visible }
    }

    private var presentsList: Bool {
        guard let search, search.showsList, !search.filter.isEmpty else { return false }
        return search.listReady || listPhase.inFront
    }

    /// The chat's bars and history fade on the sticker panel's curve while it slides.
    private var panelFade: Animation? {
        reduceMotion || !PowerSaving.shared.allows(.interfaceEffects) ? nil : DiguesMotion.panelExpansion
    }

    private var searchSideInset: CGFloat { horizontalSizeClass == .compact && !keyboardHold.isPresented ? 26 : 8 }

    private func animateResultList(_ visible: Bool) {
        let next: ResultListPhase = visible ? .appearing : .disappearing
        withAnimation(reduceMotion ? nil : .easeOut(duration: visible ? 0.2 : 0.3)) {
            listPhase = next
        } completion: {
            guard listPhase == next else { return }
            listPhase = visible ? .visible : .hidden
            if !visible { departingSearch = nil }
        }
    }

    private struct SearchRequest: Equatable {
        let filter: ChatSearch.Filter?
        let revision: Int?
        let retry: Int
    }

    private var historyTarget: Binding<Int?> {
        Binding(
            get: { jumpTarget },
            set: { target in
                if target == nil, let id = jumpTarget {
                    search?.didShowMessage(id)
                    if id == dateTarget { closeSearch() }
                    searchJump = nil
                }
                jumpTarget = target
            })
    }

    private func searchField(_ search: ChatSearch) -> some View {
        @Bindable var search = search
        return SearchPill(
            query: $search.query,
            isActive: Binding(get: { self.search != nil }, set: { if !$0 { closeSearch() } }),
            placeholder: "Search this chat",
            token: search.sender.map { $0.id == 1 ? String(localized: "You") : $0.displayName },
            removeToken: { search.sender = nil }, focusReady: searchFocusReady, clearTint: theme.chrome.navBarPrimaryText)
    }

    private func openSearch(focusReady: Bool = true) {
        searchFocusReady = focusReady
        departingSearch = nil
        listPhase = .hidden
        UIApplication.shared.dismissKeyboard()
        search = ChatSearch()
    }

    private func closeSearch() {
        guard let closing = search else { return }
        UIApplication.shared.dismissKeyboard()
        dateTarget = nil
        searchJump = nil
        jumpTarget = nil
        departingSearch = closing
        withAnimation(reduceMotion ? nil : DiguesMotion.standardSpring, completionCriteria: .removed) {
            search = nil
        } completion: {
            if departingSearch === closing { departingSearch = nil }
        }
    }

    private func chooseMatch(_ index: Int) {
        guard let search else { return }
        let previous = search.index
        guard let id = search.choose(index) else { return }
        if search.showsList {
            UIApplication.shared.dismissKeyboard()
            searchJump = nil
        } else {
            searchJump = .init(id: id, towardOlder: index > previous)
        }
        if jumpTarget == id, store.error != nil { store.reload() }
        jumpTarget = id
    }

    private var effectiveMentions: MentionRoster {
        guard store.chat?.chatType == "Group" else { return MentionRoster() }
        if !mentions.members.isEmpty { return mentions }
        guard !store.members.isEmpty else { return MentionRoster() }
        let me = model.profiles.name(of: store.accountId)
        return MentionRoster(members: store.members.map { MentionRoster.Member($0, name: $0.id == 1 ? me : nil) })
    }

    private func syncMembersFromStore() {
        if store.chat?.chatType == "Group" {
            let me = model.profiles.name(of: store.accountId)
            mentions = MentionRoster(members: store.members.map { MentionRoster.Member($0, name: $0.id == 1 ? me : nil) })
        } else {
            mentions = MentionRoster()
        }
        bots = store.members.filter(\.isBot)
        updateBotCommands()
    }

    /// A failed read keeps the bots already loaded.
    private func loadBots() async {
        botsGeneration += 1
        let generation = botsGeneration
        guard let contacts = try? await session.client.chatMembers(accountId: store.accountId, chatId: store.chatId),
            !Task.isCancelled, generation == botsGeneration
        else { return }
        bots = contacts.filter(\.isBot)
        updateBotCommands()
    }

    private func updateBotCommands() {
        guard let first = bots.first else {
            botCommands = []
            return
        }
        let status = bots.flatMap { BotCommands.parse(status: $0.status, bot: MentionRoster.Member($0)) }
        let seen = BotCommands.seen(in: store.messages, botIds: Set(bots.map(\.id)))
        // shortcut: commands seen in a group with several bots show the first bot's avatar, track the sender if it matters.
        botCommands = BotCommands.merge(status: status, seen: seen, bot: MentionRoster.Member(first))
    }

    private var replyTarget: ChatMessage? {
        if case .reply(let message) = composerMode { message } else { nil }
    }

    private var suggestedEmojiStickers: [Sticker] {
        guard search == nil, panelLift == 0, selectedMessageIds == nil, let query = emojiSuggestionQuery else { return [] }
        return StickerLibrary.shared.stickers(matching: query)
    }

    private func sendSuggestedSticker(_ sticker: Sticker) {
        let query = emojiSuggestionQuery
        let quoting = replyTarget
        let context = composerMode
        let file = URL(fileURLWithPath: StickerLibrary.shared.path(sticker))
        let launch = actions.stickerFlight.latestLaunch(for: file.path)
        StickerLibrary.shared.noteSent(sticker)
        if let query { emojiStickerEvent = .clear(query) }
        Task {
            let sent = await store.send(
                [OutgoingAttachment(url: file, viewtype: "Sticker", filename: sticker.fileName)],
                caption: nil, quoting: quoting
            ).isEmpty
            if sent {
                if case .reply = context, composerMode == context { composerMode = nil }
            } else {
                if let launch { actions.stickerFlight.cancel(launch) }
                if let query { emojiStickerEvent = .restore(query) }
            }
        }
    }

    /// The closures live as long as the screen, so they hold bindings and a weak store, never the view: a view copy
    /// holds `actions` itself. Runs again when the theme changes, which the media viewer copies.
    private func bindActions() {
        let (mode, forwarding, quickLook, jump, addingSticker) = (
            $composerMode, $forwarding, $quickLookURL, $jumpTarget, $addingSticker
        )
        actions.reply = { [weak store] in if store?.hasReadDraft == true { mode.wrappedValue = .reply($0) } }
        actions.canReplyPrivately = { [weak store] message in
            guard let chatType = store?.chat?.chatType,
                chatType == "Group" || chatType == "InBroadcast"
            else { return false }
            return !message.isOutgoing && !message.isInfo && message.id > 0 && message.fromId > 9
        }
        actions.replyPrivately = { [session, model, navigationTask, accountId = store.accountId] message in
            guard !message.isOutgoing, !message.isInfo, message.id > 0, message.fromId > 9 else { return }
            navigationTask.replace {
                // Errors leave the user on the chat they were reading.
                guard
                    let privateChatId = try? await session.client.request(
                        "create_chat_by_contact_id", [accountId, message.fromId], as: Int.self),
                    !Task.isCancelled
                else { return }
                guard
                    await ChatStore.preparePrivateReplyDraft(
                        client: session.client, accountId: accountId, privateChatId: privateChatId,
                        quotedMessageId: message.id),
                    !Task.isCancelled
                else { return }
                await model.openChat(accountId: accountId, chatId: privateChatId)
            }
        }
        actions.openSenderProfile = { [session, model, tabRouter, navigationTask, accountId = store.accountId] contactId in
            navigationTask.replace {
                await PeerInfoScreen.pushProfile(
                    contactId: contactId, session: session, accountId: accountId, router: tabRouter, model: model)
            }
        }
        actions.react = { [weak store] message, emoji in
            if let emoji { ReactionUsage.noteUsed(emoji) }
            Task { await store?.react(message, emoji) }
        }
        actions.edit = { [weak store] in if store?.hasReadDraft == true { mode.wrappedValue = .edit($0) } }
        actions.forward = {
            UIApplication.shared.dismissKeyboard()
            forwarding.wrappedValue = ForwardBatch(messageIds: [$0.id])
        }
        let selected = $selectedMessageIds
        let search = $search
        let reduceMotion = reduceMotion
        actions.select = { message in
            UIApplication.shared.dismissKeyboard()
            search.wrappedValue = nil
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                selected.wrappedValue = [message.id]
            }
        }
        actions.copy = { message in
            let cleans = UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
            MessageMarkup.copy(PastedLinkCleaner.cleanedReceived(message, enabled: cleans) ?? message.text)
        }
        let showingOriginal = $showingOriginal
        actions.showOriginal = {
            UIApplication.shared.dismissKeyboard(); showingOriginal.wrappedValue = $0
        }
        actions.deleteForMe = { [weak store] message in Task { await store?.delete([message.id], forAll: false) } }
        actions.deleteForAll = { [weak store] message in Task { await store?.delete([message.id], forAll: true) } }
        // The viewer grows out of the bubble itself, so the cover must not slide up.
        actions.openMedia = { [weak store, theme] message in
            guard let store else { return }
            MediaViewerPresenter.present { close in
                MediaViewer(
                    messages: store.messages.filter(\.isViewerMedia), initialId: message.id,
                    source: .history, onClose: close
                )
                .environment(\.diguesTheme, theme)
            }
        }
        actions.openFile = { message in
            UIApplication.shared.dismissKeyboard()
            quickLook.wrappedValue = message.file.map(URL.init(fileURLWithPath:))
        }
        actions.accountId = store.accountId
        actions.selfName = { [profiles = model.profiles, accountId = store.accountId] in profiles.name(of: accountId) }
        if let session = model.session, let client = model.client {
            WebxdcStore.shared.attach(client: client, events: session.events)
            PollStore.shared.attach(client: client, events: session.events)
        }
        let webxdcDock = model.screens.webxdcDock
        actions.openWebxdc = { [weak store, weak webxdcDock, model, theme] message in
            guard let store, let session = model.session, let client = model.client, let webxdcDock else { return }
            UIApplication.shared.dismissKeyboard()
            webxdcDock.open(
                client: client, events: session.events, accountId: store.accountId, messageId: message.id, href: nil,
                chatName: store.chat?.name ?? "", fallbackTitle: (message.fileName as NSString?)?.deletingPathExtension ?? "",
                theme: theme)
        }
        actions.webxdcInfoParent = { [weak store] messageId in
            guard let message = store?.messages.first(where: { $0.id == messageId }),
                message.systemMessageType == "WebxdcInfoMessage"
            else { return nil }
            return message.parentId
        }
        let webxdcInfoTask = $webxdcInfoTask
        actions.openWebxdcInfo = { [weak store, weak webxdcDock, model, theme] infoMsgId in
            guard let store, let session = model.session, let client = model.client, let webxdcDock,
                let info = store.messages.first(where: { $0.id == infoMsgId }),
                info.systemMessageType == "WebxdcInfoMessage", let parentId = info.parentId
            else { return }
            let accountId = store.accountId
            let chatId = store.chatId
            let chatName = store.chat?.name ?? ""
            webxdcInfoTask.wrappedValue?.cancel()
            webxdcInfoTask.wrappedValue = Task {
                let href = try? await client.request("get_webxdc_href", [accountId, infoMsgId], as: String?.self)
                let parent: ChatMessage?
                if let cached = store.messages.first(where: { $0.id == parentId }) {
                    parent = cached
                } else {
                    parent = try? await client.getMessage(accountId: accountId, messageId: parentId)
                }
                guard !Task.isCancelled, store.isVisible, model.phase == .ready(accountId: accountId),
                    let parent, parent.chatId == chatId, parent.viewType == "Webxdc"
                else { return }
                if parent.downloadState == "Available" || parent.downloadState == "Failure" {
                    await store.download(parent)
                    return
                }
                UIApplication.shared.dismissKeyboard()
                webxdcDock.open(
                    client: client, events: session.events, accountId: accountId, messageId: parent.id, href: href,
                    chatName: chatName, fallbackTitle: (parent.fileName as NSString?)?.deletingPathExtension ?? "",
                    theme: theme)
            }
        }
        actions.locations = locations
        let map = $mapFocus
        actions.openLocation = { message in
            UIApplication.shared.dismissKeyboard()
            map.wrappedValue = LocationMapFocus(message: message)
        }
        let commandBinding = $insertedCommand
        actions.sendCommand = { [weak store] command in
            if store?.chat?.chatType == "Single" {
                Task { _ = await store?.send(command) }
            } else {
                commandBinding.wrappedValue = command
            }
        }
        actions.openContact = { [session, model, accountId = store.accountId] contactId in
            guard contactId != 1 else { return }
            Task {
                // Errors leave the user on the chat they were reading.
                guard
                    let chatId = try? await session.client.request(
                        "create_chat_by_contact_id", [accountId, contactId], as: Int.self)
                else { return }
                await model.openChat(accountId: accountId, chatId: chatId)
            }
        }
        actions.isLatestLiveStart = { [weak store] message in
            store?.messages.last { $0.isLiveLocationStart && $0.fromId == message.fromId }?.id == message.id
        }
        actions.jumpTo = { jump.wrappedValue = $0 }
        actions.jumpToQuote = { [weak store, model, navigationTask] quote in
            guard let messageId = quote.messageId else { return }
            if let quoteChatId = quote.chatId, let store, quoteChatId != store.chatId {
                let accountId = store.accountId
                navigationTask.replace {
                    await model.openChat(accountId: accountId, chatId: quoteChatId, messageId: messageId)
                }
            } else {
                jump.wrappedValue = messageId
            }
        }
        actions.download = { [weak store] message in Task { await store?.download(message) } }
        actions.resend = { [weak store] message in Task { await store?.resend(message) } }
        actions.readReceipts = { [weak store, session] message in
            guard let store, message.isOutgoing, message.state == 28 else { return [] }
            // No receipts leaves the plain "Read" status.
            return
                (try? await session.client.request(
                    "get_message_read_receipts", [store.accountId, message.id], as: [MessageReadReceipt].self)) ?? []
        }
        actions.readReceiptCount = { [weak store, session] message in
            guard let store, message.isOutgoing, message.state >= 26 else { return nil }
            return try? await session.client.request(
                "get_message_read_receipt_count", [store.accountId, message.id], as: Int.self)
        }
        actions.isGroup = { [weak store] in store?.chat?.chatType == "Group" }
        actions.isMultiUser = { [weak store] in
            let type = store?.chat?.chatType
            return type == "Group" || type == "OutBroadcast"
        }
        actions.isSelfTalk = { [weak store] in store?.chat?.isSelfTalk == true }
        actions.saveLink = { [weak store] message in store?.saveLinks[message.id] }
        actions.toggleSave = { [weak store] message in
            guard let store else { return }
            let isSaved = store.saveLinks[message.id]?.savedMessageId != nil
            Task {
                if isSaved { await store.unsave(message) } else { await store.save(message) }
            }
        }
        actions.openOriginal = { [weak store, session, model, navigationTask] message in
            guard let store, let originalId = store.saveLinks[message.id]?.originalMsgId else { return }
            let accountId = store.accountId
            let currentChatId = store.chatId
            navigationTask.replace {
                // Errors leave the user in Saved Messages.
                guard let original = try? await session.client.getMessage(accountId: accountId, messageId: originalId),
                    !Task.isCancelled
                else { return }
                if original.chatId == currentChatId {
                    jump.wrappedValue = originalId
                } else {
                    await model.openChat(accountId: accountId, chatId: original.chatId, messageId: originalId)
                }
            }
        }
        let loadingMessageInfo = $loadingMessageInfo
        actions.info = { [weak store, weak actions, session, tabRouter] message in
            guard let store, let actions, !loadingMessageInfo.wrappedValue else { return }
            loadingMessageInfo.wrappedValue = true
            let accountId = store.accountId
            let chatType = store.chat?.chatType
            let isGroup = chatType == "Group"
            let isOutBroadcast = chatType == "OutBroadcast"
            Task {
                defer { loadingMessageInfo.wrappedValue = false }
                // A report core can't read leaves the user in the chat.
                guard
                    let details = try? await session.client.request(
                        "get_message_info", [accountId, message.id], as: String.self)
                else { return }
                async let infoObject = try? session.client.request(
                    "get_message_info_object", [accountId, message.id], as: MessageInfoObject.self)
                async let loadedCount: Int? =
                    (isGroup || isOutBroadcast) && message.isOutgoing && message.state >= 26
                    ? try? session.client.request("get_message_read_receipt_count", [accountId, message.id], as: Int.self)
                    : nil
                async let loadedReceipts: [MessageReadReceipt] =
                    !isOutBroadcast && message.isOutgoing && message.state == 28
                    ? (try? session.client.request(
                        "get_message_read_receipts", [accountId, message.id], as: [MessageReadReceipt].self)) ?? []
                    : []
                let object = await infoObject
                let count = await loadedCount
                let receipts = await loadedReceipts
                var readers: [MessageInfoView.Reader] = []
                if isGroup, !receipts.isEmpty {
                    // Unknown contacts drop out of the list; the count still has them.
                    let contacts =
                        (try? await session.client.request(
                            "get_contacts_by_ids", [accountId, receipts.map(\.contactId)], as: [String: PeerContact].self))
                        ?? [:]
                    readers = receipts.sorted { $0.timestamp < $1.timestamp }.compactMap { receipt in
                        contacts[String(receipt.contactId)].map {
                            MessageInfoView.Reader(contact: $0, timestamp: receipt.timestamp)
                        }
                    }
                }
                let readCount: Int? =
                    if isOutBroadcast {
                        count.flatMap { $0 > 0 ? $0 : nil }
                    } else if isGroup {
                        (count ?? (receipts.isEmpty ? nil : receipts.count)).flatMap { $0 > 0 ? $0 : nil }
                    } else {
                        nil
                    }
                guard !Task.isCancelled else { return }
                tabRouter?.push(
                    MessageInfoView(
                        message: message, details: details,
                        readAt: (isGroup || isOutBroadcast) ? nil : receipts.map(\.timestamp).max(),
                        readCount: readCount, readers: readers,
                        disappearsAt: object?.ephemeralTimestamp.flatMap { $0 > 0 ? $0 : nil }
                    )
                    .environment(\.chatActions, actions))
            }
        }
        actions.pin = { [weak store] message, pinned in Task { await store?.setPinned(message, pinned) } }
        actions.isPinned = { [weak store] message in store?.pinned.contains { $0.id == message.id } == true }
        actions.addSticker = { addingSticker.wrappedValue = $0 }
        actions.loadStickerPack = { [accountId = store.accountId] message in
            await StickerPackInstall.shared.load(
                accountId: accountId, chatId: message.chatId, messageId: message.id, file: message.file, library: .shared)
        }
        let previewingStickerPack = $previewingStickerPack
        let appearedBinding = $appeared
        let stickerToastBinding = $stickerToast
        let stickerToastDismissalBinding = $stickerToastDismissal
        let forwardToastBinding = $forwardToast
        let forwardToastDismissalBinding = $forwardToastDismissal
        let stickerInstallTasksBinding = $stickerInstallTasks
        let showStickerToast: (StickerPackToast) -> Void = { toast in
            // An add that finishes after leaving the chat would otherwise leave a stale toast for the return.
            guard appearedBinding.wrappedValue else { return }
            DiguesHaptics.success()
            forwardToastDismissalBinding.wrappedValue?.cancel()
            forwardToastDismissalBinding.wrappedValue = nil
            stickerToastDismissalBinding.wrappedValue?.cancel()
            withAnimation(DiguesMotion.standardSpring) {
                forwardToastBinding.wrappedValue = nil
                stickerToastBinding.wrappedValue = toast
            }
            stickerToastDismissalBinding.wrappedValue = Task {
                // Let any sheet dismissal finish so its screen-changed notification doesn't cut off VoiceOver.
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                if appearedBinding.wrappedValue {
                    UIAccessibility.post(notification: .announcement, argument: toast.announcement)
                }
                do { try await Task.sleep(for: .milliseconds(2600)) } catch { return }
                withAnimation(DiguesMotion.standardSpring) {
                    if stickerToastBinding.wrappedValue?.id == toast.id {
                        stickerToastBinding.wrappedValue = nil
                    }
                }
            }
        }
        actions.showStickerToast = showStickerToast
        actions.addStickerPack = { [accountId = store.accountId] message in
            guard
                let task = StickerPackInstall.shared.install(
                    accountId: accountId, chatId: message.chatId, messageId: message.id, file: message.file, into: .shared)
            else { return }
            stickerInstallTasksBinding.wrappedValue[message.id]?.task.cancel()
            let token = UUID()
            stickerInstallTasksBinding.wrappedValue[message.id] = (
                token,
                Task {
                    defer {
                        if stickerInstallTasksBinding.wrappedValue[message.id]?.id == token {
                            stickerInstallTasksBinding.wrappedValue[message.id] = nil
                        }
                    }
                    let outcome = await task.value
                    guard !Task.isCancelled, appearedBinding.wrappedValue else { return }
                    let displayTitle = WebxdcStore.shared.info(accountId: accountId, messageId: message.id)?.title
                    guard
                        let toast = StickerPackToast.make(
                            outcome: outcome, accountId: accountId, messageId: message.id, displayTitle: displayTitle)
                    else { return }
                    if previewingStickerPack.wrappedValue?.id == message.id {
                        previewingStickerPack.wrappedValue = nil
                    }
                    showStickerToast(toast)
                }
            )
        }
        actions.previewStickerPack = { previewingStickerPack.wrappedValue = $0 }
        actions.loadStickerCatalog = { [accountId = store.accountId] message in
            await StickerCatalogStore.shared.load(accountId: accountId, messageId: message.id, file: message.file)
        }
        let browsingStickerCatalog = $browsingStickerCatalog
        actions.openStickerCatalog = { message, catalog in
            browsingStickerCatalog.wrappedValue = StickerCatalogTarget(message: message, catalog: catalog)
        }
        actions.sendSticker = { [weak store] file, name in
            await store?.send([OutgoingAttachment(url: file, viewtype: "Sticker", filename: name)], caption: nil).isEmpty == true
        }
        actions.hidesLinkPreview = { [weak store] message in
            guard let store else { return false }
            return LinkPreviewStore.isHidden(accountId: store.accountId, messageId: message.id, in: store.linkPreviewDefaults)
        }
        actions.callInfo = { [weak store] message in store?.calls[message.id] }
        actions.vcard = { [weak store] message in store?.vcards[message.id] }
        let vcardSheetBinding = $vcardSheet
        let vcardErrorBinding = $vcardError
        let busyVCardsBinding = $busyVCardIds
        actions.messageVCard = { [weak store, session, model] message, vcard in
            guard let store, !busyVCardsBinding.wrappedValue.contains(message.id) else { return }
            busyVCardsBinding.wrappedValue.insert(message.id)
            let accountId = store.accountId
            Task {
                defer { busyVCardsBinding.wrappedValue.remove(message.id) }
                do {
                    switch try await store.resolveVCardContactId(for: message.id, vcard: vcard) {
                    case .unavailable:
                        return
                    case .noValidContacts:
                        vcardErrorBinding.wrappedValue = String(localized: "No valid contacts found in this card.")
                        return
                    case .contact(let contactId):
                        let chatId = try await session.client.request(
                            "create_chat_by_contact_id", [accountId, contactId], as: Int.self)
                        await model.openChat(accountId: accountId, chatId: chatId)
                    }
                } catch {
                    vcardErrorBinding.wrappedValue = error.localizedDescription
                }
            }
        }
        actions.openVCardProfile = { [weak store, session, model, tabRouter, navigationTask] message, vcard in
            guard let store, !busyVCardsBinding.wrappedValue.contains(message.id) else { return }
            busyVCardsBinding.wrappedValue.insert(message.id)
            let accountId = store.accountId
            navigationTask.replace {
                defer { busyVCardsBinding.wrappedValue.remove(message.id) }
                do {
                    switch try await store.resolveVCardContactId(for: message.id, vcard: vcard) {
                    case .unavailable:
                        return
                    case .noValidContacts:
                        guard !Task.isCancelled else { return }
                        vcardErrorBinding.wrappedValue = String(localized: "No valid contacts found in this card.")
                    case .contact(let contactId):
                        guard !Task.isCancelled else { return }
                        await PeerInfoScreen.pushProfile(
                            contactId: contactId, session: session, accountId: accountId, router: tabRouter, model: model)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    vcardErrorBinding.wrappedValue = error.localizedDescription
                }
            }
        }
        actions.viewVCardContacts = { message, vcard in
            UIApplication.shared.dismissKeyboard()
            vcardSheetBinding.wrappedValue = VCardSheetTarget(messageId: message.id, vcard: vcard)
        }
        actions.reactors = { [weak store] message in store?.reactors[message.id] }
        actions.call = { [weak store, model] message in
            guard let store, let chat = store.chat else { return }
            model.calls.start(accountId: store.accountId, chat: chat, video: store.calls[message.id]?.hasVideo ?? false)
        }
    }

    private struct VCardPresentationModifier: ViewModifier {
        let client: any CoreClient
        let accountId: Int
        @Binding var sheet: VCardSheetTarget?
        @Binding var error: String?
        let onImported: (Int) async -> Void
        let onOpenContact: (Int) -> Void
        let onOpenProfile: (Int) -> Void

        func body(content: Content) -> some View {
            content
                .sheet(item: $sheet) { target in
                    VCardContactsSheet(
                        client: client, accountId: accountId, messageId: target.messageId, vcard: target.vcard,
                        onImported: { await onImported(target.messageId) },
                        onOpenContact: onOpenContact,
                        onOpenProfile: onOpenProfile
                    )
                }
                .alert(
                    "Couldn't Import Contact",
                    isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(error ?? "")
                }
        }
    }

    private func historyEdgeEffects(insets: EdgeInsets) -> some View {
        let palette = theme.wallpaper
        return Group {
            switch palette.kind {
            case .solid:
                palette.baseBackground
            case .meshWithPattern where palette.patternIntensity < 0:
                Color.black
            case .meshWithPattern:
                ChatWallpaperView(wallpaper: withoutPattern(palette))
            case .gradient, .photo:
                ChatWallpaperView(wallpaper: palette)
            }
        }
        .mask {
            ZStack {
                if !isModern {
                    edgeMask(extent: insets.top + 34, ramp: 80, top: true)
                }
                edgeMask(extent: insets.bottom + 20, ramp: 60, top: false)
            }
        }
        .opacity(isModern ? 1.0 : (palette.kind == .solid ? 0.85 : 0.75))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func withoutPattern(_ palette: DiguesTheme.WallpaperPalette) -> DiguesTheme.WallpaperPalette {
        var palette = palette
        palette.kind = .gradient
        return palette
    }

    private func edgeMask(extent: CGFloat, ramp: CGFloat, top: Bool) -> some View {
        let height = max(100, extent)
        let direction: CGFloat = top ? -1 : 1
        return LinearGradient(
            stops: [
                .init(color: .white, location: 0), .init(color: .white.opacity(0.94), location: 0.2),
                .init(color: .white.opacity(0.78), location: 0.35), .init(color: .white.opacity(0.48), location: 0.5),
                .init(color: .white.opacity(0.20), location: 0.65), .init(color: .white.opacity(0.05), location: 0.8),
                .init(color: .clear, location: 1),
            ], startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top
        )
        .frame(height: ramp)
        .frame(height: height, alignment: top ? .bottom : .top)
        .background(alignment: top ? .top : .bottom) { Color.white.frame(height: height - ramp) }
        .offset(y: direction * (height - extent))
        .frame(maxHeight: .infinity, alignment: top ? .top : .bottom)
    }

    /// The title and status sit in their own glass capsule between the back and avatar buttons.
    private var header: some View {
        profileTap(headerLabel)
    }

    private func profileTap(_ label: some View) -> some View {
        label
            .gesture(
                LongPressGesture().exclusively(before: TapGesture()).onEnded { value in
                    switch value {
                    case .first: openSearch()
                    case .second: openInfo(fromAvatar: false)
                    }
                }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openInfo(fromAvatar: false) }
            .accessibilityAction(named: "Search") { openSearch() }
            .accessibilityHint("Opens the profile")
    }

    /// With photo access already granted, the grid's first screenful of thumbnails is decoded before the sheet
    /// rises, so no tile fills in while it slides up.
    private func openAttachments(initialTab: AttachmentSheet.Tab = .gallery) {
        UIApplication.shared.dismissKeyboard()
        attachmentInitialTab = initialTab
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard initialTab == .gallery, PhotoLibrary.hasUsageDescription, status == .authorized || status == .limited,
            let screen = UIApplication.shared.activeWindow?.windowScene?.screen
        else {
            attachmentLibrary = nil
            showsAttachments = true
            return
        }
        let library = PhotoLibrary()
        attachmentLibrary = library
        // Three columns with 1pt gaps across the sheet's width; the camera tile takes the first two rows' first column.
        let side = (screen.bounds.width - 2) / 3
        Task {
            await ChatPreload.run { await library.prepare(count: 16, side: side, scale: screen.scale) }
            showsAttachments = true
        }
    }

    private func openCamera(caption: String) {
        guard CameraPicker.isAvailable else {
            attachmentCaption = caption
            openAttachments(initialTab: .gallery)
            return
        }
        UIApplication.shared.dismissKeyboard()
        cameraCaption = caption
        showsCamera = true
    }

    private func finishCamera(_ result: CameraPicker.Result) {
        let caption = cameraCaption
        cameraExportTask?.cancel()
        cameraExportTask = Task {
            do {
                let item: OutgoingAttachment
                switch result {
                case .photo(let image):
                    item = try await AttachmentExport.write(image)
                case .video(let url):
                    let name = AttachmentExport.renamed(url.lastPathComponent, to: "mp4")
                    let output = try await AttachmentExport.compressVideo(AVURLAsset(url: url), filename: name)
                    item = OutgoingAttachment(url: output, viewtype: "Video", filename: name)
                }
                guard !Task.isCancelled, appeared else {
                    await AttachmentExport.discard([item])
                    return
                }
                preparedMedia = PreparedReview(items: [item], caption: caption, fromCamera: true)
            } catch {
                guard !Task.isCancelled else { return }
                mediaError = error.localizedDescription
            }
        }
    }

    /// A recent photo tapped in the composer's picker goes through the same review as a pasted one.
    private func openRecentPhoto(_ asset: PHAsset, caption: String) async -> Bool {
        do {
            let item = try await AttachmentExport.export(asset, asFile: false)
            guard !Task.isCancelled, appeared else {
                await AttachmentExport.discard([item])
                return false
            }
            preparedMedia = PreparedReview(items: [item], caption: caption, fromCamera: false)
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            mediaError = error.localizedDescription
            return false
        }
    }

    private func openInfo(fromAvatar: Bool) {
        guard let chat = store.chat, !loadingInfo else { return }
        let request = photoRequest
        let pendingPhoto = preparePhoto(request)
        if let infoStore, pendingPhoto == nil {
            showInfo(infoStore, photo: infoPhoto, fromAvatar: fromAvatar)
            return
        }
        loadingInfo = true
        let needsInfo = infoStore == nil
        let info = infoStore ?? PeerInfoStore(client: session.client, accountId: store.accountId, chatId: store.chatId)
        infoPreparation = Task {
            if needsInfo {
                let peerId = chat.chatType == "Single" && !chat.isSelfTalk && !chat.isDeviceChat ? store.peer?.id : nil
                let hasDescription =
                    chat.chatType == "Group" || chat.chatType == "OutBroadcast" || chat.chatType == "InBroadcast"
                await ChatPreload.run {
                    await info.loadNow(isGroup: chat.chatType == "Group", hasDescription: hasDescription, peerId: peerId)
                }
            }
            await pendingPhoto?.value
            if request != photoRequest, !Task.isCancelled { await preparePhoto(photoRequest)?.value }
            guard !Task.isCancelled else { return }
            infoStore = info
            loadingInfo = false
            showInfo(info, photo: infoPhoto?.path == photoRequest.path ? infoPhoto : nil, fromAvatar: fromAvatar)
        }
    }

    private struct PhotoRequest: Equatable {
        let accountId: Int
        let path: String?
        let width: CGFloat
    }

    private var photoRequest: PhotoRequest {
        PhotoRequest(
            accountId: store.accountId, path: PeerInfoPhoto.path(chat: store.chat, peer: store.peer),
            width: UIApplication.shared.activeWindow?.bounds.width ?? 0)
    }

    private func preparePhoto(_ request: PhotoRequest) -> Task<Void, Never>? {
        if let photoPreparation, photoPreparation.request == request { return photoPreparation.task }
        photoPreparation?.task.cancel()
        photoPreparation = nil
        if let infoPhoto, infoPhoto.path == request.path, infoPhoto.width == request.width { return nil }
        infoPhoto = nil
        guard let path = request.path, request.width > 0 else { return nil }
        let task = Task {
            let image = await PeerInfoPhoto.load(path: path, width: request.width)
            guard !Task.isCancelled, request == photoRequest else { return }
            infoPhoto = image
            photoPreparation = nil
        }
        photoPreparation = (request, task)
        return task
    }

    private func showInfo(_ info: PeerInfoStore, photo: PeerInfoPhoto?, fromAvatar: Bool) {
        tabRouter?.push(
            PeerInfoScreen(
                session: session, chatStore: store, store: info, photo: photo,
                onSearch: {
                    openSearch(focusReady: false)
                    tabRouter?.returnHere { searchFocusReady = true }
                }
            ) { id in
                jumpTarget = id
                tabRouter?.returnHere()
            }.environment(\.chatActions, actions)
                .appearanceTheme(chat: AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId)),
            zoomFrom: fromAvatar ? .avatar : .title, needsInitials: photo == nil)
    }

    @ViewBuilder private var headerLabel: some View {
        if usesCapsuleHeader {
            HStack(spacing: 8) {
                avatar(size: 40)
                    .background { ProfileZoomSource(router: tabRouter, kind: .avatar) }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Text(store.chat?.name ?? seed?.name ?? "")
                            .font(DiguesTypography.navTitle)
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                            .lineLimit(1)
                        if store.chat?.isDeviceChat ?? seed?.isDeviceTalk == true {
                            VerifiedBadgeView(kind: .deviceSystem, size: 15)
                        }
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(DiguesTypography.navSubtitleMedium)
                            .foregroundStyle(theme.chrome.navBarSecondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: max(120, 210 - CGFloat(resolvedHeaderActions.count) * 44), alignment: .leading)
            }
            .padding(.top, 2)
            .padding(.bottom, 2)
            .padding(.leading, 2)
            .padding(.trailing, 16)
            .frame(height: 44)
            .fixedSize()
            .contentShape(Capsule())
            .diguesGlassPill(.panel, interactive: true)
            .background { ProfileZoomSource(router: tabRouter, kind: .title) }
            .opacity(tabRouter?.profileSources.inFlight != true ? 1 : 0)
        } else {
            FlexibleMinWidthLayout(preferredMinWidth: 150) {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Text(store.chat?.name ?? seed?.name ?? "")
                            .font(DiguesTypography.navTitle)
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                            .lineLimit(1)
                        if store.chat?.isDeviceChat ?? seed?.isDeviceTalk == true {
                            VerifiedBadgeView(kind: .deviceSystem, size: 15)
                        }
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(DiguesTypography.navSubtitle)
                            .foregroundStyle(theme.chrome.navBarSecondaryText)
                            .lineLimit(1)
                    }
                }
            }
            // Title capsule: content at least 150pt wide when the bar has room, 44pt tall.
            .padding(.leading, 14)
            .padding(.trailing, 14)
            .frame(height: 44)
            .contentShape(Capsule())
            .diguesGlassPill(.panel, interactive: true)
            .background { ProfileZoomSource(router: tabRouter, kind: .title) }
            .opacity(tabRouter?.profileSources.inFlight != true ? 1 : 0)
        }
    }

    /// Unified centered header: 56pt portrait aligned with the top of the navigation bar buttons, overlapping the top
    /// edge of the floating glass title pill below it.
    private var centeredHeader: some View {
        VStack(spacing: -6) {
            centeredHeaderAvatar
                .zIndex(1)
            centeredHeaderPill
        }
        .padding(.top, -50)
        .padding(.horizontal, 16)
    }

    /// A 56pt portrait in the centered header; sits in front of the title pill.
    private var centeredHeaderAvatar: some View {
        Button {
            openInfo(fromAvatar: true)
        } label: {
            avatar(size: 56)
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
                .contentShape(Circle())
                .background { ProfileZoomSource(router: tabRouter, kind: .avatar) }
                .opacity(tabRouter?.profileSources.inFlight == true ? 0 : 1)
                .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.chat?.name ?? seed?.name ?? String(localized: "Profile"))
    }

    /// Fixed 48pt tall so the first frame matches the settled one.
    private var centeredHeaderPill: some View {
        profileTap(
            VStack(spacing: 1) {
                HStack(spacing: 3) {
                    Text(store.chat?.name ?? seed?.name ?? "")
                        .font(DiguesTypography.navTitle)
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .lineLimit(1)
                    if isDeviceChat {
                        VerifiedBadgeView(kind: .deviceSystem, size: 15)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .font(DiguesTypography.navSubtitleMedium)
                        .foregroundStyle(theme.chrome.navBarSecondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .frame(maxWidth: 220)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 110, minHeight: 48, maxHeight: 48)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .diguesGlass(.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
            .background { ProfileZoomSource(router: tabRouter, kind: .title) }
            .opacity(tabRouter?.profileSources.inFlight != true ? 1 : 0)
        )
        .fadedForPanel(panelLift > 0, pull: panelPull, animation: panelFade)
    }

    private var subtitle: String? {
        store.chat.flatMap { PeerStatus.subtitle(chat: $0, peer: store.peer, compact: isModern) }
    }

    /// The 38pt avatar sits 3pt inside a 44pt hit area.
    private var headerAvatar: some View {
        Button {
            openInfo(fromAvatar: true)
        } label: {
            avatar(size: 38).frame(width: 44, height: 44).contentShape(Circle())
                .background { ProfileZoomSource(router: tabRouter, kind: .avatar) }
                .opacity(tabRouter?.profileSources.inFlight == true ? 0 : 1)
                .diguesGlassCircle(.panel, interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.chat?.name ?? seed?.name ?? String(localized: "Profile"))
    }

    /// Someone streams here: this device until its chosen end, others while their points stay fresh.
    private var showsLiveBar: Bool {
        LocationSharing.shared.until(accountId: store.accountId, chatId: store.chatId) != nil
            || !locations.live(sharing: false).isEmpty
    }

    /// Bars docked under the header: voice playback, live location, then the pinned message.
    private struct ChatTopBarsView: View {
        let store: ChatStore
        let locations: ChatLocations
        let showsLiveBar: Bool
        var extraTopPadding: CGFloat = 0
        @Binding var pinnedShown: Int?
        @Binding var jumpTarget: Int?
        @Binding var mapFocus: LocationMapFocus?

        var body: some View {
            // Like voice playback, read-aloud keeps its bar in the profile's other chats.
            let speaking = MessageSpeech.shared.item?.accountId == store.accountId
            let playing = speaking || VoicePlayback.shared.messageID != nil && !VoicePlayback.shared.recording
            VStack(spacing: 8) {
                // Glass ignores the default fade, so the bars slide in from under the navigation bar instead of popping in.
                if playing {
                    ChatVoiceBar(messages: store.messages, speaking: speaking)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if showsLiveBar {
                    LiveLocationBar(locations: locations) { mapFocus = LocationMapFocus(message: nil) }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let historyError = store.historyReadError {
                    ChatHistoryErrorBar(message: historyError, retry: store.retryRead)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                let pins = store.pinned
                if let index = PinnedCycle.shown(pinnedShown, in: pins.map(\.id)) {
                    let message = pins[index]
                    ChatPinnedBar(message: message, number: index + 1, count: pins.count) {
                        jumpTarget = message.id
                        pinnedShown = PinnedCycle.previous(index).map { pins[$0].id }
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .padding(
                .top,
                playing || showsLiveBar || !store.pinned.isEmpty || store.historyReadError != nil
                    ? 12 + extraTopPadding : 0
            )
            .animation(.spring(duration: 0.3, bounce: 0), value: store.pinned.last?.id)
            .animation(.spring(duration: 0.3, bounce: 0), value: store.historyReadError)
            .animation(.spring(duration: 0.3, bounce: 0), value: showsLiveBar)
            .animation(.spring(duration: 0.3, bounce: 0), value: VoicePlayback.shared.messageID)
            .animation(.spring(duration: 0.3, bounce: 0), value: speaking)
        }
    }

    @ViewBuilder private func avatar(size: CGFloat) -> some View {
        if let chat = store.chat {
            avatar(
                id: chat.id, name: chat.name, coreColor: chat.avatarContactColor, image: chat.profileImage,
                device: chat.isDeviceChat, saved: chat.isSelfTalk, size: size)
        } else if let seed {
            avatar(
                id: seed.id, name: seed.name, coreColor: seed.avatarContactColor, image: seed.avatarPath,
                device: seed.isDeviceTalk, saved: seed.isSelfTalk, size: size)
        }
    }

    @ViewBuilder private func avatar(
        id: Int, name: String, coreColor: String?, image: String?, device: Bool, saved: Bool, size: CGFloat
    ) -> some View {
        if device {
            AvatarView(style: .deviceMessages, size: size)
        } else if saved {
            AvatarView(style: .savedMessages, size: size)
        } else {
            AvatarView(
                id: id, name: name, coreColor: coreColor,
                image: image.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }, size: size)
        }
    }

    /// Device chat is read-only: a glass pill shows where the composer would be.
    private func exitSelection() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            selectedMessageIds = nil
        }
    }

    private var selectedMessages: [ChatMessage] {
        guard let selectedMessageIds else { return [] }
        return MessageSelection.orderedMessages(ids: selectedMessageIds, in: store.messages)
    }

    private var canDeleteSelectedForAll: Bool {
        MessageSelection.canDeleteForAll(selectedMessages)
    }

    private var bulkDeleteTitle: String {
        let count = selectedMessageIds?.count ?? 0
        return count == 1 ? String(localized: "Delete Message?") : String(localized: "Delete \(count) Messages?")
    }

    private func deleteSelected(forAll: Bool) {
        guard let selected = selectedMessageIds, !selected.isEmpty else { return }
        let ids = Array(selected)
        exitSelection()
        Task { await store.delete(ids, forAll: forAll) }
    }

    private func shareSelected(_ items: [Any]) {
        guard !items.isEmpty, let presenter = UIApplication.shared.topViewController else { return }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            if completed { exitSelection() }
        }
        presenter.present(sheet, animated: true)
    }

    @ViewBuilder private var bottomBar: some View {
        if let selected = selectedMessageIds {
            let messages = MessageSelection.orderedMessages(ids: selected, in: store.messages)
            let cleans = UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
            let shareItems = MessageSelection.shareItems(for: messages, cleansReceivedLinks: cleans)
            ChatSelectionBar(
                canDelete: !selected.isEmpty,
                canDeleteForAll: canDeleteSelectedForAll,
                deleteTitle: bulkDeleteTitle,
                canShare: !shareItems.isEmpty,
                canForward: !selected.isEmpty,
                aboveMinimizedApp: !model.screens.webxdcDock.minimized.isEmpty,
                onDeleteForMe: { deleteSelected(forAll: false) },
                onDeleteForAll: { deleteSelected(forAll: true) },
                onShare: { shareSelected(shareItems) },
                onForward: {
                    let ids = messages.isEmpty ? Array(selected).sorted() : messages.map(\.id)
                    forwarding = ForwardBatch(messageIds: ids)
                })
        } else {
            switch ChatBottomBar.kind(
                for: store.chat, hasReadDraft: store.hasReadDraft, hasDraftError: store.draftReadError != nil,
                isSearching: search != nil)
            {
            case .deviceNotice:
                Text("Messages from Digues about your profile")
                    .font(DiguesTypography.servicePill)
                    .foregroundStyle(.primary.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    // 40pt at the default text size; wraps and grows at large sizes.
                    .frame(minHeight: 40)
                    .diguesGlassPill()
                    .padding(.bottom, 8)
            case .request:
                ChatRequestBar(
                    name: store.chat?.name ?? "", aboveMinimizedApp: !model.screens.webxdcDock.minimized.isEmpty,
                    accept: { Task { await store.acceptRequest() } }, block: { confirmsBlock = true })
            case .composer:
                // Its own layer, so the expanded sticker panel and the composer slide together.
                ComposerLift(
                    lift: panelLift, hold: keyboardHold, setLift: { panelLift = $0 },
                    pulled: { [panelPull] in panelPull.progress = $0 }
                ) {
                    ComposerBar(
                        mode: $composerMode, draft: store.draft ?? "", isSearching: search != nil,
                        keyboardPresented: keyboardHold.isPresented,
                        onSendText: { text, mode, hidesLinkPreview, linkPreview in
                            let sent = await store.send(
                                text, mode: mode, hidesLinkPreview: hidesLinkPreview, linkPreview: linkPreview)
                            if sent, case .edit = mode {
                            } else if sent {
                                let baseline = MentionUsage.history(in: store.messages, roster: mentions).counts
                                MentionUsage.noteMentions(
                                    in: text, roster: mentions, accountId: store.accountId, baseline: baseline,
                                    store.linkPreviewDefaults)
                            }
                            return sent
                        },
                        onAttach: {
                            attachmentCaption = $0; openAttachments()
                        },
                        onSendVoice: { url in
                            let quoting = replyTarget
                            return await store.send(
                                [
                                    OutgoingAttachment(
                                        url: url, viewtype: "Voice",
                                        filename: url.lastPathComponent)
                                ],
                                caption: nil, quoting: quoting
                            ).isEmpty
                        },
                        stickerFlight: actions.stickerFlight,
                        onSendSticker: { file, name in
                            await store.send(
                                [OutgoingAttachment(url: file, viewtype: "Sticker", filename: name)],
                                caption: nil, quoting: replyTarget
                            ).isEmpty
                        },
                        onSendInline: { result, kind in
                            let quoting = replyTarget
                            let file: URL
                            do { file = try await InlineSearch.download(result) } catch { return false }
                            defer { try? FileManager.default.removeItem(at: file) }
                            let sent = await store.send(
                                [
                                    OutgoingAttachment(
                                        url: file, viewtype: kind == .gif ? "Gif" : "Image", filename: file.lastPathComponent)
                                ],
                                caption: nil, quoting: quoting
                            ).isEmpty
                            if sent { MentionUsage.noteInline(kind, accountId: store.accountId, store.linkPreviewDefaults) }
                            return sent
                        },
                        onPasteMedia: { pasted = PastedMedia(providers: $0, caption: $1) },
                        captionSent: $captionSent, insertedCommand: $insertedCommand,
                        emojiSuggestionQuery: $emojiSuggestionQuery, emojiStickerEvent: $emojiStickerEvent,
                        panelLift: $panelLift,
                        holdKeyboardRoom: { [keyboardHold] in keyboardHold.pin($0, handover: $1) },
                        loadChatStickers: { await store.stickersInChats() },
                        newestMessageId: store.messages.last?.id, aboveMinimizedApp: !model.screens.webxdcDock.minimized.isEmpty,
                        mentions: mentions, botCommands: botCommands,
                        rankSuggestions: { items in
                            MentionUsage.rank(
                                items, accountId: store.accountId,
                                history: MentionUsage.history(in: store.messages, roster: mentions),
                                store.linkPreviewDefaults)
                        },
                        chrome: chatChrome,
                        supportsLocation: true,
                        supportsContacts: true,
                        supportsApps: true,
                        onOpenAttachments: { tab, caption in
                            attachmentCaption = caption
                            openAttachments(initialTab: tab)
                        },
                        onCamera: { caption in openCamera(caption: caption) },
                        onPickRecentPhoto: { asset, caption in await openRecentPhoto(asset, caption: caption) },
                        onLeave: { [store] text, mode in
                            let reply: ChatMessage? = if case .reply(let message) = mode { message } else { nil }
                            Task { await store.saveDraft(text, replyingTo: reply) }
                        })
                }
                .offset(y: -panelLift)
            case .draftError:
                HStack {
                    Text(store.draftReadError ?? "")
                        .font(DiguesTypography.servicePill)
                    Button("Retry", action: store.retryRead)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .diguesGlassPill()
                .padding(.bottom, 8)
            case .none:
                EmptyView()
            }
        }
    }
}

/// Shown when loading the chat history or an older/newer page fails, so the screen never looks empty in silence.
private struct ChatHistoryErrorBar: View {
    let message: String
    let retry: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.list.destructive)
                .accessibilityHidden(true)
            Text(message)
                .font(DiguesTypography.servicePill)
                .foregroundStyle(theme.chrome.navBarPrimaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry", action: retry)
                .font(DiguesTypography.servicePill)
                .fontWeight(.semibold)
                .foregroundStyle(theme.accent)
                .buttonStyle(.pressDim)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .diguesGlassPill(.panel, interactive: true)
        .accessibilityElement(children: .combine)
    }
}

/// Pinned-message panel: a glass capsule with an accent rule, "Pinned Message" and the text.
private struct ChatPinnedBar: View {
    let message: ChatMessage
    /// Its place among the pins, oldest first.
    let number: Int
    let count: Int
    let onTap: () -> Void
    @Environment(\.diguesTheme) private var theme
    @Environment(\.modernChat) private var modernChat

    var body: some View {
        let cleans = !message.isOutgoing && UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
        let summary = PastedLinkCleaner.cleanedShown(message.pinnedSummary, enabled: cleans) ?? message.pinnedSummary
        Button(action: onTap) {
            if modernChat {
                HStack(spacing: 10) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accent)
                    Text(summary)
                        .font(DiguesFont(size: 14))
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if count > 1 {
                        Text(verbatim: "\(number)/\(count)")
                            .font(DiguesFont(size: 12, weight: .medium, monospacedDigit: true))
                            .foregroundStyle(theme.chrome.navBarSecondaryText)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .contentShape(Capsule())
            } else {
                HStack(spacing: 10) {
                    Capsule().fill(theme.accent).frame(width: 2.5, height: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(count > 1 ? "Pinned Message #\(number)" : "Pinned Message")
                            .font(DiguesFont(size: 15, weight: .semibold, scalesWithDynamicType: false))
                            .foregroundStyle(theme.accent)
                        Text(summary)
                            .font(DiguesFont(size: 15, scalesWithDynamicType: false))
                            .foregroundStyle(.primary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "pin")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 18)
                .padding(.trailing, 16)
                .frame(height: 44)
                .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .diguesGlassPill(.panel, interactive: true)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityLabel(
            count > 1 ? Text("Pinned message \(number) of \(count): \(summary)") : Text("Pinned message: \(summary)")
        )
        .accessibilityHint(count > 1 ? Text("Shows the message and moves to the previous pin") : Text(verbatim: ""))
    }

}

/// Media playback panel: play/pause, who sent the voice message or the message read aloud, speed, close, and a progress
/// line.
private struct ChatVoiceBar: View {
    let messages: [ChatMessage]
    /// Read-aloud of a message in this profile; it and voice playback stop each other.
    let speaking: Bool
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let playback = VoicePlayback.shared
        let speech = MessageSpeech.shared
        // Ids repeat across profiles, so a message only matches with the same file.
        let message = messages.first { $0.id == playback.messageID && $0.file.map(URL.init(fileURLWithPath:)) == playback.url }
        let playing = speaking ? speech.playing : playback.playing
        let progress = speaking ? speech.progress : playback.duration > 0 ? playback.position / playback.duration : 0
        HStack(spacing: 0) {
            Button {
                if speaking {
                    speech.toggle()
                } else if let url = playback.url {
                    try? playback.toggle(url, messageID: playback.messageID)
                }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 40)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            VStack(spacing: 0) {
                Text(speaking ? speech.item?.sender ?? "" : playback.sender ?? message?.voiceSenderName ?? "")
                    .font(DiguesFont(size: 13, weight: .medium, scalesWithDynamicType: false))
                Text(speaking ? "Read Aloud" : "Voice Message")
                    .font(DiguesFont(size: 12, scalesWithDynamicType: false))
                    .foregroundStyle(theme.chrome.navBarSecondaryText)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            // Centred on the bar: as wide as the speed button on the other side.
            .padding(.leading, 44)
            Button {
                playback.cycleSpeed()
            } label: {
                Text(verbatim: "\(playback.speed.formatted())×")
                    .font(DiguesFont(size: 13, weight: .semibold, monospacedDigit: true, scalesWithDynamicType: false))
                    .frame(width: 44, height: 40)
            }
            .accessibilityLabel("Playback Speed")
            .accessibilityValue(Text(verbatim: "\(playback.speed.formatted())×"))
            Button {
                if speaking { speech.stop() } else { playback.stop() }
            } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Stop")
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.chrome.navBarPrimaryText)
        .frame(height: 40)
        .overlay(alignment: .bottomLeading) {
            GeometryReader { geometry in
                Capsule().fill(theme.accent)
                    .frame(width: geometry.size.width * progress, height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .padding(.horizontal, 20)
            .allowsHitTesting(false)
        }
        .diguesGlassPill(.panel)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Images pasted into the composer or dropped on the chat, waiting for the preview sheet.
private struct PastedMedia: Identifiable {
    let id = UUID()
    let providers: [NSItemProvider]
    var caption = ""
}

/// Holds one replaceable async navigation task so a newer tap or view dismissal cancels the previous one.
@MainActor private final class CancellableTask {
    private var task: Task<Void, Never>?

    func replace(_ work: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task { await work() }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

/// How far a drag on the sticker panel has expanded it, from 0 to 1, while the finger is down.
@MainActor @Observable private final class PanelPull {
    var progress: CGFloat?
}

/// Reads the drag in its own body, so a moving finger updates only the faded views and not the whole chat.
private struct PanelFade: ViewModifier {
    let hidden: Bool
    let pull: PanelPull
    let opacity: Double
    let animation: Animation?

    func body(content: Content) -> some View {
        let expanded = pull.progress ?? (hidden ? 1 : 0)
        content.opacity(1 - (1 - opacity) * expanded).animation(pull.progress == nil ? animation : nil, value: expanded)
    }
}

extension View {
    /// Fades the view out while the expanded sticker panel covers the chat, and with the finger while a drag moves it.
    fileprivate func fadedForPanel(_ hidden: Bool, pull: PanelPull, to opacity: Double = 0, animation: Animation?)
        -> some View
    {
        modifier(PanelFade(hidden: hidden, pull: pull, opacity: opacity, animation: animation))
    }
}

/// Keeps at least `preferredMinWidth` when the container offers that much, and shrinks to fit when it doesn't.
struct FlexibleMinWidthLayout: Layout {
    let preferredMinWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let limit = proposal.width
        let fitted = child.sizeThatFits(ProposedViewSize(width: limit, height: proposal.height))
        let minWidth = limit.map { min(preferredMinWidth, $0) } ?? preferredMinWidth
        let width = limit.map { min($0, max(minWidth, fitted.width)) } ?? max(minWidth, fitted.width)
        return CGSize(width: width, height: fitted.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        child.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
