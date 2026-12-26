import Chatmail
import PhotoCrop
import PhotosUI
import SwiftUI

/// The peer's profile: a 100pt avatar header that collapses into the bar title or, pulled down, expands into the full
/// photo; name and status, a row of action cards, an info card and the shared-media panes behind a sticky tab capsule.
struct PeerInfoScreen: View {
    let session: CoreSession
    let chatStore: ChatStore
    /// Pops back to the chat and scrolls to a message.
    let onJump: (Int) -> Void
    /// nil when the profile isn't the chat underneath: a message button takes the search slot.
    let onSearch: (() -> Void)?

    @State private var store: PeerInfoStore
    @State private var selectedPane: PeerInfoPane?
    @State private var offset: CGFloat = 0
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var isExpanded = false
    @State private var tabPinFraction: CGFloat = 0
    @State private var loadedPhoto: PeerInfoPhoto?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var viewerMessage: ChatMessage?
    @State private var spoilerViewerMessage: ChatMessage?
    @State private var spoilerPrompt = SpoilerPromptState()
    @State private var confirmation: Confirmation?
    @State private var choosingPhoto = false
    @State private var pickingPhoto = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var takingPhoto = false
    @State private var takenPhoto: UIImage?
    @State private var confirmingPhotoRemoval = false
    @State private var croppingPhoto: CropPhoto?
    @State private var addingMembers = false
    @State private var memberError: String?
    @State private var encryptionError: String?
    @State private var loadingEncryption = false
    @State private var bioExpanded = false
    @State private var bioHeights = (shown: CGFloat(0), full: CGFloat(0))
    @State private var editingGroup = false
    @State private var descriptionExpanded = false
    @State private var descriptionHeights = (shown: CGFloat(0), full: CGFloat(0))
    @State private var addressesExpanded = false
    @AccessibilityFocusState private var focusedAddress: String?
    @State private var showsPastMembers = false
    @State private var keyComparison: MessageKeyComparisonAlert?
    @State private var keyComparisonTask: Task<Void, Never>?
    @State private var openChatTask: Task<Void, Never>?
    @AppStorage(NotificationPreferences.silentChatsKey, store: NotificationPreferences.store) private var silentChats = ""
    @AppStorage(NotificationPreferences.enabledKey, store: NotificationPreferences.store) private var notificationsEnabled = true
    @AppStorage(ChatLockPreferences.lockedChatsKey, store: ChatLockPreferences.store) private var lockedChats = ""
    @State private var togglingLock = false
    @Environment(\.tabRouter) private var router
    @Environment(\.diguesTheme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model

    private enum Confirmation: Identifiable, Hashable {
        case clear, block, leave, remove(PeerContact)
        var id: Self { self }
    }

    private struct CropPhoto: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    /// `store` is the profile's store when the chat already loaded it (pushed complete from the first frame).
    init(
        session: CoreSession, chatStore: ChatStore, store: PeerInfoStore? = nil, photo: PeerInfoPhoto? = nil,
        onSearch: (() -> Void)?, onJump: @escaping (Int) -> Void
    ) {
        self.session = session
        let currentPhoto = photo.flatMap { $0.path == PeerInfoPhoto.path(chat: chatStore.chat, peer: chatStore.peer) ? $0 : nil }
        _loadedPhoto = State(initialValue: currentPhoto)
        self.chatStore = chatStore
        self.onJump = onJump
        self.onSearch = onSearch
        _store = State(
            initialValue: store
                ?? PeerInfoStore(
                    client: session.client, accountId: chatStore.accountId,
                    chatId: chatStore.chatId, events: session.events))
    }

    private var chat: ChatInfo? { chatStore.chat }
    private var peer: PeerContact? { chatStore.peer }
    private var isGroup: Bool { chat?.chatType == "Group" }
    private var hasDescription: Bool {
        let type = chat?.chatType
        return type == "Group" || type == "OutBroadcast" || type == "InBroadcast"
    }
    private var shownDescription: String? {
        guard hasDescription, let text = store.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }
    private var isSilent: Bool {
        NotificationPreferences.silentChatKeys(from: silentChats)
            .contains(NotificationPreferences.silentChatKey(accountId: chatStore.accountId, chatId: chatStore.chatId))
    }
    private var isLocked: Bool {
        ChatLockPreferences.lockedChatKeys(from: lockedChats)
            .contains(ChatLockPreferences.chatKey(accountId: chatStore.accountId, chatId: chatStore.chatId))
    }
    /// The contact whose shared groups the Groups tab lists.
    private var sharedGroupsPeer: Int? {
        guard let chat, chat.chatType == "Single", !chat.isSelfTalk, !chat.isDeviceChat else { return nil }
        return peer?.id
    }
    private var canEditGroup: Bool {
        guard let chat else { return false }
        return (chat.chatType == "Group" || chat.chatType == "OutBroadcast") && chat.canSend != false
    }
    private var groupInvite: (() async throws -> String)? {
        store.inviteQR
    }
    /// Members have their own card above the tabs.
    private var mediaPanes: [PeerInfoPane] { store.panes.filter { $0 != .members } }
    private var pane: PeerInfoPane? {
        let panes = mediaPanes
        return selectedPane.flatMap { panes.contains($0) ? $0 : nil } ?? panes.first
    }

    private var photoPath: String? { PeerInfoPhoto.path(chat: chat, peer: peer) }

    /// A changed photo keeps the previous one until the new one is decoded, so the header doesn't flash the initials.
    private var photo: PeerInfoPhoto? {
        guard photoPath != nil else { return nil }
        return loadedPhoto
    }

    var body: some View {
        GeometryReader { safe in
            GeometryReader { viewport in
                // Only the top edge extends: the height difference is the native bar inset, even during a navigation zoom.
                let navInset = max(safe.safeAreaInsets.top, viewport.size.height - safe.size.height)
                let safeTop = UIApplication.shared.activeWindow?.safeAreaInsets.top ?? max(0, navInset - 44)
                let statusBar = safeTop >= 59 ? safeTop - 8 : safeTop
                let screenHeight = viewport.size.height + viewport.safeAreaInsets.bottom
                let base = PeerInfoHeaderLayout(
                    width: viewport.size.width, screenHeight: screenHeight, statusBar: statusBar, offset: offset,
                    expansion: 0, hasSubtitle: chat?.isSelfTalk == false,
                    titleHeight: ceil(DiguesTypography.peerInfoName.pointSize(for: typeSize) * 34 / 28),
                    subtitleHeight: ceil(DiguesTypography.peerInfoSubtitle.pointSize(for: typeSize) * 20 / 17),
                    actionHeight: max(58, 45 + ceil(DiguesTypography.peerActionLabel.pointSize(for: typeSize) * 1.18)),
                    photoButtonHeight: canEditGroup
                        ? ceil(DiguesTypography.peerPhotoButton.pointSize(for: typeSize) * 20 / 15) + 8 : 0)
                ProfileExpansion(fraction: isExpanded && base.expansionFits && photo != nil && store.photoChange == nil ? 1 : 0) {
                    fraction in
                    var layout = base
                    layout.expansion = fraction
                    return profile(layout, navInset: navInset, height: viewport.size.height)
                }
                .task(id: PhotoRequest(path: photoPath, width: viewport.size.width)) {
                    let path = photoPath, width = viewport.size.width
                    guard loadedPhoto?.path != path || loadedPhoto?.width != width else { return }
                    let image = await PeerInfoPhoto.load(path: path, width: width)
                    guard !Task.isCancelled, path == photoPath else { return }
                    loadedPhoto = image
                    if image == nil { isExpanded = false }
                    store.settlePhotoChange(path: path, loadedPath: path)
                }
                .onChange(of: base.expansionFits) { if !base.expansionFits { isExpanded = false } }
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(isExpanded ? .dark : nil, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar {
            if let peer, let chat, chat.chatType == "Single", !chat.isSelfTalk, !chat.isDeviceChat {
                ToolbarItem(placement: .topBarTrailing) {
                    PeerInfoEditButton(
                        client: session.client, accountId: chatStore.accountId, peer: peer, onSave: chatStore.reload)
                }
            } else if canEditGroup, chat != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { editingGroup = true }
                }
            }
        }
        .sheet(isPresented: $editingGroup) {
            if let chat {
                GroupEditSheet(store: store, chat: chat, onSave: chatStore.reload)
            }
        }
        .diguesAlert(photoDialogTitle, isPresented: $choosingPhoto, layout: .vertical) {
            var actions: [DiguesAlertAction] = [
                DiguesAlertAction("Choose from Library") { pickingPhoto = true }
            ]
            if CameraPicker.isAvailable {
                actions.append(DiguesAlertAction("Take Photo") { takingPhoto = true })
            }
            if chat?.profileImage != nil {
                actions.append(DiguesAlertAction("Remove Photo", style: .destructive) { confirmingPhotoRemoval = true })
            }
            actions.append(.cancel())
            return actions
        }
        .alert("Remove Photo?", isPresented: $confirmingPhotoRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { savePhoto(nil) }
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task {
                // An unreadable pick is dropped, as in Settings.
                guard let data = try? await item.loadTransferable(type: Data.self), let image = await Self.photo(data) else {
                    return
                }
                croppingPhoto = CropPhoto(image: image)
            }
        }
        // The crop opens once the camera has gone; two covers can't swap in one pass.
        .fullScreenCover(isPresented: $takingPhoto) {
            if let takenPhoto { croppingPhoto = CropPhoto(image: takenPhoto) }
            takenPhoto = nil
        } content: {
            CameraPicker(photosOnly: true) { result in
                if case .photo(let image) = result { takenPhoto = image }
                takingPhoto = false
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $croppingPhoto) { item in
            PhotoCropScreen(
                image: item.image, initial: mediaCropApplyingLockedRatio(1, to: MediaCropState(originalSize: item.image.size)),
                round: true
            ) { cropped, _ in
                savePhoto(cropped)
            }
        }
        .onChange(of: photoPath) { store.settlePhotoChange(path: photoPath, loadedPath: loadedPhoto?.path) }
        .fullScreenCover(item: $viewerMessage) { message in
            let visible = MediaSpoilerState.shared.visibleViewerMessages(
                from: (store.media[.media] ?? []).reversed(), accountId: chatStore.accountId)
            MediaViewer(messages: visible, initialId: message.id)
        }
        .fullScreenCover(item: $spoilerViewerMessage) { message in
            MediaViewer(
                messages: [message], initialId: message.id,
                onClose: {
                    spoilerViewerMessage = nil
                    MediaSpoilerState.purgeLocalCaches(for: message.file)
                    Task { await chatStore.delete([message.id], forAll: false) }
                })
        }
        .modifier(
            SpoilerRevealAlertModifier(prompt: spoilerPrompt) { message in
                MediaSpoilerState.shared.markViewed(accountId: chatStore.accountId, messageId: message.id)
                DiguesHaptics.impact(.soft)
                spoilerViewerMessage = message
            }
        )
        .diguesAlert(item: $confirmation) { kind in
            DiguesAlertModel(
                title: confirmationTitle,
                message: confirmationMessage(kind),
                layout: .automatic,
                actions: [
                    .cancel(),
                    DiguesAlertAction(verbatim: confirmationAction(kind), style: .defaultDestructive) { perform(kind) },
                ]
            )
        }
        .sheet(isPresented: $addingMembers) {
            AddMembersSheet(
                session: session, accountId: chatStore.accountId, members: Set(store.members.map(\.id)),
                chatName: chat?.name ?? "", inviteQR: groupInvite
            ) {
                addMembers($0)
            }
        }
        .compareMessageKeysAlert($keyComparison)
        .alert("Members", isPresented: Binding(get: { memberError != nil }, set: { if !$0 { memberError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(memberError ?? "")
        }
        .alert("Encryption", isPresented: Binding(get: { encryptionError != nil }, set: { if !$0 { encryptionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(encryptionError ?? "")
        }
        .modifier(LiveUpdates(events: session.events, store: store))
        .onAppear { store.reload(isGroup: isGroup, hasDescription: hasDescription, peerId: sharedGroupsPeer) }
        .onChange(of: isGroup) { store.reload(isGroup: isGroup, hasDescription: hasDescription, peerId: sharedGroupsPeer) }
        .onChange(of: hasDescription) { store.reload(isGroup: isGroup, hasDescription: hasDescription, peerId: sharedGroupsPeer) }
        .onChange(of: sharedGroupsPeer) {
            store.reload(isGroup: isGroup, hasDescription: hasDescription, peerId: sharedGroupsPeer)
        }
        .onDisappear {
            openChatTask?.cancel()
            keyComparisonTask?.cancel()
        }
    }

    /// Its own modifier, to keep `body` from growing.
    private struct LiveUpdates: ViewModifier {
        let events: EventDispatcher
        let store: PeerInfoStore

        func body(content: Content) -> some View {
            content
                .coreEvents(events) { [store] in store.handle($0) }
                // The store dropped its kept messages on the same notification; this shows them read again.
                .onReceive(NotificationCenter.default.publisher(for: AppModel.networkStarted, object: events)) { _ in
                    store.reload()
                }
        }
    }

    private var subtitle: String? { chat.flatMap { PeerStatus.subtitle(chat: $0, peer: peer) } }

    // MARK: - Header

    private struct PhotoRequest: Equatable { let path: String?; let width: CGFloat }

    private func profile(_ layout: PeerInfoHeaderLayout, navInset: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            avatarLayer(layout, navInset: navInset)
            ProfileArrivalCanvas().allowsHitTesting(false).accessibilityHidden(true)
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: max(0, layout.buttonsTop - navInset))
                        .overlay(alignment: .top) {
                            if canEditGroup {
                                photoButtons(layout, navInset: navInset)
                            } else if photo != nil, layout.expansionFits, !isExpanded {
                                Button {
                                    setExpanded(true)
                                } label: {
                                    Color.clear.frame(width: 100, height: 100).contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Avatar")
                                .offset(y: layout.statusBar + 22 - navInset)
                            }
                        }
                    bio(layout)
                    actionButtons(expansion: layout.expansion, height: layout.actionHeight, width: layout.width)
                    infoCard
                    settingsCard
                    membersCard
                    if !mediaPanes.isEmpty {
                        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                            Section {
                                paneContent
                            } header: {
                                tabs.padding(.vertical, 16)
                                    .background { theme.list.blocksBackground.padding(.top, -navInset * tabPinFraction) }
                                    .onGeometryChange(for: CGFloat.self) {
                                        max(0, min(1, 1 - ($0.frame(in: .named("peerInfoScreen")).minY - navInset) / 32))
                                    } action: {
                                        tabPinFraction = $0
                                    }
                            }
                        }
                        .frame(minHeight: max(0, height - navInset), alignment: .top)
                    }
                }
                .padding(.bottom, 24)
                .frame(minHeight: max(0, height - navInset) + PeerInfoHeaderLayout.snapDistance, alignment: .top)
            }
            .safeAreaPadding(.top, navInset)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(HeaderSnapBehavior())
            .scrollEdgeEffectHidden(true, for: .top)
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentOffset.y + $0.contentInsets.top
            } action: { _, value in
                offset = value
                if scrollPhase == .interacting, value <= PeerInfoHeaderLayout.expandOffset, layout.expansionFits, photo != nil {
                    setExpanded(true)
                } else if value >= PeerInfoHeaderLayout.collapseOffset {
                    setExpanded(false)
                }
            }
            .onScrollPhaseChange { _, phase in scrollPhase = phase }
            headerEdge(layout, navInset: navInset)
            titleLayer(layout)
        }
        .coordinateSpace(name: "peerInfoScreen")
        .background { theme.list.blocksBackground.ignoresSafeArea() }
    }

    private func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        if expanded { DiguesHaptics.impact(.medium) } else { DiguesHaptics.tap() }
        withAnimation(reduceMotion ? nil : .timingCurve(0.38, 0.7, 0.125, 1, duration: 0.35)) {
            isExpanded = expanded
        }
    }

    private func avatarLayer(_ layout: PeerInfoHeaderLayout, navInset: CGFloat) -> some View {
        let frame = layout.portraitFrame
        return Group {
            if let change = store.photoChange {
                Group {
                    if let image = change.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        avatar.scaleEffect(layout.avatarScale)
                    }
                }
                .overlay {
                    if !change.isSaved {
                        Color.black.opacity(0.4)
                        ProgressView().tint(.white)
                    }
                }
            } else if let photo {
                Color.clear
                    .overlay {
                        Image(uiImage: photo.image).resizable().scaledToFill()
                        Image(uiImage: photo.shadedImage).resizable().scaledToFill().opacity(layout.expansion)
                    }
                    .overlay { photoShadows(height: frame.height, topShade: navInset + 20).opacity(layout.expansion) }
            } else {
                avatar
                    .scaleEffect(layout.avatarScale)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .clipShape(RoundedRectangle(cornerRadius: layout.portraitRadius, style: .circular))
        .profileArrivalElement(.avatar, image: photo?.image, landingImage: photo?.shadedImage)
        .position(x: frame.midX, y: frame.midY)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .mask(alignment: .top) {
            Rectangle().padding(.top, layout.statusBar >= 54 ? (layout.statusBar - 7) * (1 - layout.expansion) : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func photoShadows(height: CGFloat, topShade: CGFloat) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: min(height, topShade))
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.32)], startPoint: .top, endPoint: .bottom)
                .frame(height: min(height, PeerInfoHeaderLayout.bottomShade))
        }
    }

    /// Blurs and fades the list scrolled under the bar: solid page colour down to 60pt above the bar's bottom + 18pt,
    /// fading out over those 60pt. It fades in only once the avatar has scrolled away, so it never covers it.
    private func headerEdge(_ layout: PeerInfoHeaderLayout, navInset: CGFloat) -> some View {
        let height = navInset + 18
        let mask = LinearGradient(
            stops: [
                .init(color: .black, location: 0), .init(color: .black, location: (height - 60) / height),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        return ZStack {
            Rectangle().fill(.ultraThinMaterial)
            theme.list.blocksBackground.opacity(0.85)
        }
        .mask(mask)
        .frame(height: height)
        .opacity((1 - layout.expansion) * max(0, min(1, (layout.offset - 120) / 30)))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Name and status: centred under the avatar and locking into the bar as the list scrolls up, or at the expanded
    /// photo's lower left.
    private func titleLayer(_ layout: PeerInfoHeaderLayout) -> some View {
        ProfileLabelLayout(header: layout) {
            Text(chat?.name ?? "")
                .font(DiguesTypography.peerInfoName)
                .foregroundStyle(theme.list.primaryText.mix(with: .white, by: layout.expansion))
                .lineLimit(1)
                .scaleEffect(layout.titleScale)
                .profileArrivalElement(.name, text: chat?.name)
            if let subtitle {
                Text(subtitle)
                    .font(DiguesTypography.peerInfoSubtitle)
                    .foregroundStyle(theme.list.secondaryText.mix(with: .white, by: layout.expansion))
                    .lineLimit(1)
                    .scaleEffect(layout.subtitleScale)
                    .profileArrivalElement(.status, text: subtitle)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var avatar: some View {
        if let chat {
            if chat.isDeviceChat {
                AvatarView(style: .deviceMessages, size: 100)
            } else if chat.isSelfTalk {
                AvatarView(style: .savedMessages, size: 100)
            } else {
                AvatarView(
                    id: chat.id, name: chat.name, coreColor: chat.avatarContactColor, size: PeerInfoHeaderLayout.avatarSize)
            }
        }
    }

    // MARK: - Action buttons

    private func actionButtons(expansion: CGFloat, height: CGFloat, width: CGFloat) -> some View {
        let narrow = width < 375
        return HStack(spacing: narrow ? 4 : 8) {
            if let chat, chat.chatType == "Single", !chat.isSelfTalk, !chat.isDeviceChat, peer?.isBlocked != true {
                actionButton(String(localized: "call"), icon: "phone.fill", expansion: expansion, height: height) {
                    model.calls.start(accountId: chatStore.accountId, chat: chat, video: false)
                }
                .disabled(model.calls.call != nil)
                actionButton(String(localized: "video"), icon: "video.fill", expansion: expansion, height: height) {
                    model.calls.start(accountId: chatStore.accountId, chat: chat, video: true)
                }
                .disabled(model.calls.call != nil)
            }
            if let chat, !chat.isSelfTalk, !chat.isDeviceChat {
                if chat.isMuted {
                    actionButton(String(localized: "unmute"), icon: "bell.slash.fill", expansion: expansion, height: height) {
                        Task {
                            await store.setMuted(seconds: 0)
                            chatStore.reload()
                        }
                    }
                } else {
                    Menu {
                        Section {
                            if isSilent {
                                Button("Turn Sound On", systemImage: "speaker.wave.2") {
                                    NotificationPreferences.setSilent(
                                        false, accountId: chatStore.accountId, chatId: chatStore.chatId)
                                }
                            } else {
                                Button("Turn Sound Off", systemImage: "speaker.slash") {
                                    NotificationPreferences.setSilent(
                                        true, accountId: chatStore.accountId, chatId: chatStore.chatId)
                                }
                            }
                        }
                        Section {
                            Button("Mute for 1 Hour", systemImage: "clock") { mute(3600) }
                            Button("Mute for 8 Hours", systemImage: "moon") { mute(8 * 3600) }
                            Button("Mute for 2 Days", systemImage: "calendar") { mute(2 * 86400) }
                            Button("Mute Forever", systemImage: "bell.slash") { mute(nil) }
                        }
                    } label: {
                        actionLabel(
                            String(localized: "mute"),
                            icon: isSilent ? "speaker.slash.fill" : "bell.fill",
                            expansion: expansion, height: height)
                    }
                    .buttonStyle(.pressDim)
                }
            }
            if let onSearch {
                actionButton(
                    String(localized: "search"), icon: "magnifyingglass", expansion: expansion, height: height, action: onSearch)
            } else {
                actionButton(
                    String(localized: "Message").localizedLowercase, icon: "bubble.left.fill", expansion: expansion,
                    height: height
                ) {
                    Task { await model.openChat(accountId: chatStore.accountId, chatId: chatStore.chatId) }
                }
            }
            if let chat {
                Menu {
                    if !chat.isDeviceChat {
                        Button("Chat Theme", systemImage: "paintbrush") {
                            let key = AppearanceSettings.chatKey(accountId: chatStore.accountId, chatId: chatStore.chatId)
                            router?.push(ChatThemeView(chat: key))
                        }
                    }
                    if isGroup {
                        Button("Duplicate Group", systemImage: "rectangle.portrait.on.rectangle.portrait") { cloneChat() }
                    }
                    Button("Clear Messages", systemImage: "eraser") { confirmation = .clear }
                    if isGroup {
                        Button("Leave Group", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            confirmation = .leave
                        }
                    } else if !chat.isSelfTalk, !chat.isDeviceChat, let peer {
                        if peer.isBlocked {
                            Button("Unblock Contact", systemImage: "hand.raised.slash") {
                                Task {
                                    await store.setBlocked(peer, false); chatStore.reload()
                                }
                            }
                        } else {
                            Button("Block Contact", systemImage: "hand.raised", role: .destructive) { confirmation = .block }
                        }
                    }
                } label: {
                    actionLabel(String(localized: "more"), icon: "ellipsis", expansion: expansion, height: height)
                }
                .buttonStyle(.pressDim)
            }
        }
        .padding(.horizontal, narrow ? 12 : 16)
    }

    // MARK: - Group photo

    private var photoDialogTitle: LocalizedStringResource {
        (store.photoChange.map { $0.image != nil } ?? (chat?.profileImage != nil)) ? "Change Photo" : "Set Photo"
    }

    private var photoButtonTitle: LocalizedStringKey {
        (store.photoChange.map { $0.image != nil } ?? (chat?.profileImage != nil)) ? "Change Photo" : "Set Photo"
    }

    /// The avatar and the accent button under it both open the photo choices.
    private func photoButtons(_ layout: PeerInfoHeaderLayout, navInset: CGFloat) -> some View {
        let busy = store.photoChange != nil
        let tapHeight = max(44, layout.photoButtonHeight)
        return ZStack(alignment: .top) {
            if !isExpanded {
                Button {
                    choosingPhoto = true
                } label: {
                    Color.clear.frame(width: 100, height: 100).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(photoButtonTitle)
                .offset(y: layout.statusBar + 22 - navInset)
            }
            Button(photoButtonTitle) { choosingPhoto = true }
                .font(DiguesTypography.peerPhotoButton)
                .foregroundStyle(theme.accent)
                .buttonStyle(.pressDim)
                .frame(height: tapHeight)
                .offset(y: layout.photoButtonCenterY + layout.offset - tapHeight / 2 - navInset)
                .opacity(1 - layout.expansion)
                .allowsHitTesting(layout.expansion == 0)
        }
        .disabled(busy)
    }

    /// nil removes the photo. The header shows the change at once; a failure brings the old avatar back with the error.
    private func savePhoto(_ image: UIImage?) {
        let cgImage = image?.cgImage
        guard image == nil || cgImage != nil else { return }
        model.run(
            LinkPrompt.Action(title: "") { [store, chatStore] in
                var file: URL?
                if let image {
                    guard let url = await SettingsView.writeAvatar(image) else { return }
                    file = url
                }
                do {
                    try await store.changePhoto(cgImage, path: file?.path)
                    if let file { await SettingsView.remove(file) }
                } catch {
                    if let file { await SettingsView.remove(file) }
                    throw error
                }
                await chatStore.loadNow()
                store.settlePhotoChange(path: photoPath, loadedPath: loadedPhoto?.path)
            })
    }

    /// The picked photo, at most 2048 px, turned upright.
    @concurrent private static func photo(_ data: Data) async -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }

    private func mute(_ seconds: Int64?) {
        Task {
            await store.setMuted(seconds: seconds); chatStore.reload()
        }
    }

    private func actionButton(_ title: String, icon: String, expansion: CGFloat, height: CGFloat, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) { actionLabel(title, icon: icon, expansion: expansion, height: height) }
            .buttonStyle(.pressDim)
    }

    /// Header action card: 58pt card, 16pt radius, 40pt icon box at the top, 11pt lowercase label.
    private func actionLabel(_ title: String, icon: String, expansion: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .medium))
                .frame(width: 40, height: 40)
                .padding(.top, 1)
            Text(title)
                .font(DiguesTypography.peerActionLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 9)
        }
        .foregroundStyle(theme.accent.mix(with: .white, by: expansion))
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background {
            // The portrait beneath the cards already has the progressive lower blur.
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            shape.fill(.white.opacity(0.1 * expansion))
            shape.fill(theme.list.blockCardBackground).opacity(1 - expansion)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.localizedCapitalized)
        // The card keeps its size at large text sizes; touch and hold shows it enlarged.
        .accessibilityShowsLargeContentViewer { Label(title.localizedCapitalized, systemImage: icon) }
    }

    // MARK: - Bio

    /// The peer's bio under the status line, as in Settings. It scrolls away with the cards and gives its height back
    /// as the photo expands, so the cards land where they always did.
    @ViewBuilder private func bio(_ layout: PeerInfoHeaderLayout) -> some View {
        if let peer, !isGroup, !peer.status.isEmpty {
            let text = Text(MessageLinks.attributed(peer.status))
            let gap = layout.labelsToButtons
            ExpansionCollapse(fraction: layout.expansion) {
                text
                    .lineLimit(bioExpanded ? nil : 6)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        bioHeights.shown = $0
                    }
                    .background(alignment: .top) {
                        text.fixedSize(horizontal: false, vertical: true).hidden()
                            .onGeometryChange(for: CGFloat.self) {
                                $0.size.height
                            } action: {
                                bioHeights.full = $0
                            }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !bioExpanded, bioHeights.full > bioHeights.shown + 1 {
                            Button("more") { bioExpanded = true }
                                .buttonStyle(.plain)
                                .foregroundStyle(theme.accent)
                                .padding(.leading, 40)
                                .background {
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0),
                                            .init(color: theme.list.blocksBackground, location: 0.6),
                                        ],
                                        startPoint: .leading, endPoint: .trailing)
                                }
                        }
                    }
                    .font(DiguesTypography.peerInfoSubtitle)
                    .foregroundStyle(theme.list.primaryText)
                    .tint(theme.accent)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = peer.status }
                    }
                    .opacity(1 - layout.expansion)
                    .padding(.top, 8 - gap)
                    .padding(.bottom, gap)
            }
        }
    }

    // MARK: - Info card

    @ViewBuilder private var infoCard: some View {
        let addresses = peerAddresses
        let description = shownDescription
        if !addresses.isEmpty || description != nil {
            VStack(spacing: 0) {
                if !addresses.isEmpty {
                    addressesRow(addresses)
                }
                if let description {
                    if !addresses.isEmpty { Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 16) }
                    descriptionRow(description)
                }
            }
            .background(
                theme.list.blockCardBackground,
                in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous)
            )
            .padding(.horizontal, 16)
            .padding(.top, 32)
        }
    }

    private func copyAddress(_ address: String) {
        UIPasteboard.general.string = address
        DiguesHaptics.tap()
    }

    @ViewBuilder private func addressesRow(_ addresses: [String]) -> some View {
        let primary = addresses[0]
        let extra = Array(addresses.dropFirst())
        let fieldLabel = String(localized: "address")
        if extra.isEmpty {
            let copy = { copyAddress(primary) }
            VStack(alignment: .leading, spacing: 2) {
                Text(fieldLabel).font(DiguesTypography.chatListPreview).foregroundStyle(theme.list.primaryText)
                Text(verbatim: primary)
                    .font(DiguesTypography.peerInfoSubtitle)
                    .foregroundStyle(theme.accent)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture(perform: copy)
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc", action: copy)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, copy)
            .accessibilityHint(Text("Copies the \(fieldLabel)", comment: "The value is a profile field: address or bio"))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    "addresses",
                    comment: "Lowercase field label in contact profile info card when a contact has multiple addresses"
                )
                .font(DiguesTypography.chatListPreview)
                .foregroundStyle(theme.list.primaryText)
                addressButton(primary, fieldLabel: fieldLabel)
                if addressesExpanded {
                    ForEach(extra, id: \.self) { address in
                        addressButton(address, fieldLabel: fieldLabel)
                            .accessibilityFocused($focusedAddress, equals: address)
                            .transition(.opacity)
                    }
                } else {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                            addressesExpanded = true
                        }
                    } label: {
                        Text(
                            "and \(extra.count) more",
                            comment: "Button under a contact's primary email address that reveals the remaining addresses"
                        )
                        .font(DiguesTypography.chatListPreview)
                        .foregroundStyle(theme.list.secondaryText)
                        .padding(.top, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .onChange(of: addressesExpanded) { _, expanded in
                if expanded { focusedAddress = extra.first }
            }
        }
    }

    private func addressButton(_ address: String, fieldLabel: String) -> some View {
        let copy = { copyAddress(address) }
        return Button(action: copy) {
            Text(verbatim: address)
                .font(DiguesTypography.peerInfoSubtitle)
                .foregroundStyle(theme.accent)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc", action: copy)
        }
        .accessibilityLabel(Text(verbatim: "\(fieldLabel), \(address)"))
        .accessibilityHint(Text("Copies the \(fieldLabel)", comment: "The value is a profile field: address or bio"))
    }

    private func descriptionRow(_ description: String) -> some View {
        let text = Text(MessageLinks.attributed(description))
        return VStack(alignment: .leading, spacing: 2) {
            Text("description", comment: "Lowercase field label in group/channel profile info card (matches 'address')")
                .font(DiguesTypography.chatListPreview).foregroundStyle(theme.list.primaryText)
            text
                .lineLimit(descriptionExpanded ? nil : 6)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    descriptionHeights.shown = $0
                }
                .background(alignment: .top) {
                    text.fixedSize(horizontal: false, vertical: true).hidden()
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            descriptionHeights.full = $0
                        }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !descriptionExpanded, descriptionHeights.full > descriptionHeights.shown + 1 {
                        Button("more") { descriptionExpanded = true }
                            .buttonStyle(.plain)
                            .foregroundStyle(theme.accent)
                            .padding(.leading, 40)
                            .background {
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0),
                                        .init(color: theme.list.blockCardBackground, location: 0.6),
                                    ],
                                    startPoint: .leading, endPoint: .trailing)
                            }
                    }
                }
                .font(DiguesTypography.peerInfoSubtitle)
                .foregroundStyle(theme.list.primaryText)
                .tint(theme.accent)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = description
                DiguesHaptics.tap()
            }
            if canEditGroup {
                Button("Edit Description", systemImage: "pencil") { editingGroup = true }
            }
        }
        .onChange(of: description) { descriptionExpanded = false }
    }

    private var peerAddresses: [String] {
        guard let peer, !isGroup else { return [] }
        return store.addresses(primary: peer.address)
    }

    // MARK: - Chat settings

    /// Notifications, disappearing messages in chats that can send, lock, and encryption for contacts and groups.
    @ViewBuilder private var settingsCard: some View {
        if let chat, !chat.isDeviceChat {
            let showsNotifications = !chat.isSelfTalk
            let timer = chat.canSend != false ? store.ephemeralTimer : nil
            let showsEncryption = isGroup || sharedGroupsPeer != nil
            let notificationValue: String =
                if !notificationsEnabled {
                    String(localized: "Off in Settings")
                } else if chat.isMuted {
                    String(localized: "Muted")
                } else if isSilent {
                    String(localized: "No Sound")
                } else {
                    String(localized: "On")
                }
            VStack(spacing: 0) {
                if showsNotifications {
                    settingsRow("Notifications", value: notificationValue) {
                        router?.push(ChatNotificationsView(store: store, chatStore: chatStore))
                    }
                }
                if let timer {
                    if showsNotifications {
                        Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 16)
                    }
                    settingsRow("Disappearing Messages", value: DisappearingTimer.label(timer)) {
                        router?.push(DisappearingMessagesView(store: store, events: session.events))
                    }
                }
                if showsNotifications || timer != nil {
                    Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 16)
                }
                lockChatRow
                if showsEncryption {
                    Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 16)
                    settingsRow("Encryption", value: "") {
                        showEncryption()
                    }
                }
                if sharedGroupsPeer != nil {
                    Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 16)
                    settingsRow("Compare Message Keys", value: "") {
                        compareMessageKeys()
                    }
                }
            }
            .background(
                theme.list.blockCardBackground,
                in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous)
            )
            .padding(.horizontal, 16)
            .padding(.top, peerAddresses.isEmpty && shownDescription == nil ? 32 : 16)
        }
    }

    private var lockChatRow: some View {
        Toggle(
            isOn: Binding(
                get: { isLocked },
                set: { toggleLock($0) }
            )
        ) {
            SettingsRowText("Lock Chat", detail: "Require Face ID or passcode and hide messages in the chat list")
        }
        .tint(theme.list.switchOn)
        .disabled(togglingLock)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
    }

    private func toggleLock(_ locked: Bool) {
        guard !togglingLock, locked != isLocked else { return }
        togglingLock = true
        let accountId = chatStore.accountId
        let chatId = chatStore.chatId
        Task {
            defer { togglingLock = false }
            if await model.setChatLocked(locked, accountId: accountId, chatId: chatId) {
                if locked {
                    PrivacyCover.markLockedChatOpen(accountId: accountId, chatId: chatId)
                } else {
                    PrivacyCover.unmarkLockedChat(accountId: accountId, chatId: chatId)
                }
                DiguesHaptics.tap()
            }
        }
    }

    private func settingsRow(_ title: LocalizedStringKey, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                Spacer(minLength: 0)
                Text(value).font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.list.secondaryText.opacity(0.6))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
    }

    /// Opens once core's report is in, so the screen never arrives empty.
    private func showEncryption() {
        guard !loadingEncryption else { return }
        loadingEncryption = true
        let contactId = isGroup ? nil : sharedGroupsPeer
        Task {
            defer { loadingEncryption = false }
            do {
                let details = try await store.encryptionInfo(contactId: contactId)
                router?.push(EncryptionInfoView(details: details))
            } catch {
                encryptionError = error.localizedDescription
            }
        }
    }

    /// Duplicate Group: a new group with this one's name and members, named and created on the New Group screen.
    private func cloneChat() {
        let members = Set(store.members.filter { $0.id != 1 })
        let accountId = chatStore.accountId
        router?.push(
            NewGroupNameView(
                client: session.client, accountId: accountId, members: members, name: chat?.name ?? "",
                photo: chat?.profileImage
            ) { [model] chatId in
                Task { await model.openChat(accountId: accountId, chatId: chatId) }
            })
    }

    // MARK: - Panes

    private var tabs: some View {
        let height = max(40, 22 + ceil(DiguesTypography.peerPaneTab.pointSize(for: typeSize) * 1.2))
        return ViewThatFits(in: .horizontal) {
            tabItems(height: height).fixedSize(horizontal: true, vertical: false)
            ScrollView(.horizontal) { tabItems(height: height) }
                .scrollIndicators(.hidden)
        }
        .frame(height: height)
        .diguesGlassPill()
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }

    private func tabItems(height: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(mediaPanes) { item in
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { selectedPane = item }
                } label: {
                    Text(item.title)
                        .font(DiguesTypography.peerPaneTab)
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 16)
                        .frame(height: height - 6)
                        .background {
                            if mediaPanes.count > 1, pane == item {
                                Capsule().fill(Color.black.opacity(theme.isDark ? 0.45 : 0.08))
                                    .matchedGeometryEffect(id: "tab", in: tabSpace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(pane == item ? .isSelected : [])
            }
        }
        .padding(3)
    }

    @Namespace private var tabSpace

    @ViewBuilder private var paneContent: some View {
        switch pane {
        case .media: mediaGrid
        case .links: linksList
        case .files, .music, .voice, .apps: fileList(pane.flatMap { store.media[$0] } ?? [])
        case .groups: groupsList
        case .members, nil: EmptyView()
        }
    }

    private var mediaGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 3), spacing: 1) {
            ForEach(store.media[.media] ?? []) { message in
                let concealment = message.mediaConcealment
                let isRevealed =
                    concealment == .spoiler
                    && MediaSpoilerState.shared.isRevealed(accountId: chatStore.accountId, messageId: message.id)
                let isViewed =
                    concealment == .viewOnce
                    && MediaSpoilerState.shared.isViewed(accountId: chatStore.accountId, messageId: message.id)
                PeerInfoMediaCell(message: message, isRevealed: isRevealed, isViewed: isViewed)
                    .onTapGesture {
                        switch concealment {
                        case .none:
                            viewerMessage = message
                        case .spoiler:
                            if !isRevealed {
                                DiguesHaptics.impact(.soft)
                                MediaSpoilerState.shared.reveal(accountId: chatStore.accountId, messageId: message.id)
                            } else {
                                viewerMessage = message
                            }
                        case .viewOnce:
                            guard !isViewed else { return }
                            let accountId = chatStore.accountId
                            Task {
                                if await MediaSpoilerState.shared.requestReveal(message, accountId: accountId) {
                                    spoilerPrompt.pending = message
                                }
                            }
                        }
                    }
            }
        }
    }

    @ViewBuilder private var membersCard: some View {
        if isGroup, !store.members.isEmpty || !store.pastMembers.isEmpty {
            VStack(spacing: 0) {
                if canEditGroup {
                    Button {
                        addingMembers = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.badge.plus").font(DiguesFont(size: 21)).frame(width: 40)
                            Text("Add Member").font(DiguesTypography.listRowTitle)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 16)
                        .frame(height: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                }
                ForEach(store.members, id: \.id) { member in
                    if canEditGroup || member.id != store.members.first?.id { memberSeparator }
                    Button {
                        openProfile(contactId: member.id)
                    } label: {
                        memberRow(member)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if canEditGroup, member.id != 1 {
                            Button("Remove from Group", systemImage: "person.badge.minus", role: .destructive) {
                                confirmation = .remove(member)
                            }
                        }
                    }
                }
                if !store.pastMembers.isEmpty {
                    if canEditGroup || !store.members.isEmpty { memberSeparator }
                    Button {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { showsPastMembers.toggle() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(DiguesFont(size: 20))
                                .foregroundStyle(theme.list.secondaryText)
                                .frame(width: 40)
                            Text("Past Members")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                            Spacer(minLength: 8)
                            Text(store.pastMembers.count.formatted())
                                .font(DiguesTypography.listRowDetail)
                                .foregroundStyle(theme.list.secondaryText)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(theme.list.secondaryText.opacity(0.6))
                                .rotationEffect(.degrees(showsPastMembers ? 180 : 0))
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                    .accessibilityAddTraits(showsPastMembers ? .isSelected : [])
                    if showsPastMembers {
                        ForEach(store.pastMembers, id: \.id) { member in
                            memberSeparator
                            Button {
                                openProfile(contactId: member.id)
                            } label: {
                                memberRow(member, isPast: true)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Send Message", systemImage: "bubble.left") {
                                    openPrivateChat(contactId: member.id)
                                }
                                if canEditGroup {
                                    Button("Add Back to Group", systemImage: "person.badge.plus") {
                                        addMembers([member])
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .background(
                theme.list.blockCardBackground,
                in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous)
            )
            .padding(.horizontal, 16)
            .padding(.top, 32)
        }
    }

    private var groupsList: some View {
        VStack(spacing: 0) {
            ForEach(store.commonGroups) { group in
                Button {
                    Task { await model.openChat(accountId: chatStore.accountId, chatId: group.id) }
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(
                            id: group.id, name: group.name, coreColor: group.avatarContactColor,
                            image: group.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                            size: 40)
                        Text(group.name)
                            .font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .overlay(alignment: .bottom) { memberSeparator }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var memberSeparator: some View {
        Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 68)
    }

    private func memberRow(_ member: PeerContact, isPast: Bool = false) -> some View {
        HStack(spacing: 12) {
            AvatarView(
                id: member.id, name: member.displayName, coreColor: member.color,
                image: member.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                size: 40
            )
            .opacity(isPast ? 0.7 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(member.id == 1 ? String(localized: "You") : member.displayName)
                    .font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText).lineLimit(1)
                Text(member.id == 1 ? String(localized: "online") : PeerStatus.lastSeen(member.lastSeen))
                    .font(DiguesTypography.listRowDetail)
                    .foregroundStyle(member.id == 1 ? theme.accent : theme.list.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(theme.list.blockCardBackground)
        .accessibilityElement(children: .combine)
    }

    private func compareMessageKeys() {
        guard let contactId = sharedGroupsPeer, keyComparisonTask == nil else { return }
        keyComparisonTask = Task {
            defer { keyComparisonTask = nil }
            let details = try? await store.encryptionInfo(contactId: contactId)
            guard !Task.isCancelled else { return }
            keyComparison = MessageKeyComparisonAlert(details.flatMap(MessageKeyComparison.result(fromEncryptionInfo:)))
        }
    }

    private func openProfile(contactId: Int) {
        openChatTask?.cancel()
        openChatTask = Task {
            await Self.pushProfile(
                contactId: contactId, session: session, accountId: chatStore.accountId, router: router, model: model)
        }
    }

    /// Pushes a contact's own profile. The header reads name and photo from the chat store, so it gets that 1:1 chat's.
    static func pushProfile(contactId: Int, session: CoreSession, accountId: Int, router: TabRouter?, model: AppModel) async {
        // Ids up to 9 are core's own contacts, the user included. Errors leave the user where they were.
        guard contactId > 9,
            let chatId = try? await session.client.request("create_chat_by_contact_id", [accountId, contactId], as: Int.self),
            !Task.isCancelled
        else { return }
        let isLocked = ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId)
        if isLocked {
            do {
                try await DeviceOwner.confirm(String(localized: "Unlock this chat"))
            } catch {
                // Cancelled or failed authentication leaves the profile closed.
                return
            }
            guard !Task.isCancelled else { return }
        }
        let chatStore = await ChatPreload.load(session.client, accountId: accountId, chatId: chatId)
        let info = PeerInfoStore(
            client: session.client, accountId: accountId, chatId: chatId, events: session.events)
        let peerId = chatStore.peer?.id
        await ChatPreload.run { await info.loadNow(isGroup: false, peerId: peerId) }
        let photo = await PeerInfoPhoto.load(
            path: PeerInfoPhoto.path(chat: chatStore.chat, peer: chatStore.peer),
            width: UIApplication.shared.activeWindow?.bounds.width ?? 0)
        guard !Task.isCancelled else { return }
        if isLocked || ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId) {
            guard model.scenePhase != .background else { return }
            PrivacyCover.markLockedChatOpen(accountId: accountId, chatId: chatId)
        }
        let key = AppearanceSettings.chatKey(accountId: accountId, chatId: chatId)
        router?.push(
            PeerInfoScreen(session: session, chatStore: chatStore, store: info, photo: photo, onSearch: nil) { messageId in
                Task { await model.openChat(accountId: accountId, chatId: chatId, messageId: messageId) }
            }
            .coreEvents(session.events) { chatStore.handle($0) }
            .appearanceTheme(chat: key))
    }

    private func openPrivateChat(contactId: Int) {
        guard contactId != 1 else { return }
        let accountId = chatStore.accountId
        openChatTask?.cancel()
        openChatTask = Task {
            // Errors leave the user on the group profile.
            guard
                let chatId = try? await session.client.request(
                    "create_chat_by_contact_id", [accountId, contactId], as: Int.self),
                !Task.isCancelled
            else { return }
            await model.openChat(accountId: accountId, chatId: chatId)
        }
    }

    /// One task adds them in turn; a failure stops there and says why, the ones already added stay.
    private func addMembers(_ contacts: Set<PeerContact>) {
        Task {
            do {
                for contact in contacts.sorted(by: { $0.displayName < $1.displayName }) {
                    try await store.addMember(contact.id)
                }
            } catch {
                memberError = error.localizedDescription
            }
            chatStore.reload()
        }
    }

    private func fileList(_ messages: [ChatMessage]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(messages) { message in
                Button {
                    open(message)
                } label: {
                    row(
                        icon: message.viewType == "Voice" ? "waveform" : message.viewType == "Audio" ? "music.note" : "doc.fill",
                        title: message.viewType == "Voice"
                            ? message.sender.displayName : (message.fileName ?? String(localized: "File")),
                        detail: fileDetail(message))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var linksList: some View {
        LazyVStack(spacing: 0) {
            ForEach(store.links, id: \.id) { link in
                Button {
                    openURL(link.url)
                } label: {
                    row(
                        letter: String((link.url.host() ?? "?").replacingOccurrences(of: "www.", with: "").prefix(1))
                            .uppercased(),
                        title: link.url.host() ?? link.url.absoluteString, detail: link.url.absoluteString, detailAccent: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func row(
        icon: String? = nil, letter: String? = nil, title: String, detail: String,
        detailAccent: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: icon == nil ? 6 : 20, style: .continuous).fill(theme.accentFill)
                if let icon { Image(systemName: icon).font(.system(size: 18, weight: .medium)) }
                if let letter { Text(letter).font(DiguesSystemFont.font(size: 20, weight: .medium)) }
            }
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DiguesSystemFont.font(size: 16, weight: .semibold)).foregroundStyle(theme.list.primaryText)
                    .lineLimit(1)
                Text(detail).font(DiguesSystemFont.font(size: 14))
                    .foregroundStyle(detailAccent ? theme.accent : theme.list.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 60)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 68)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func fileDetail(_ message: ChatMessage) -> String {
        let date = message.date.formatted(date: .abbreviated, time: .omitted)
        if message.viewType == "Voice", let duration = message.duration, duration > 0 {
            return "\(BubbleFormat.duration(seconds: duration / 1000)) · \(date)"
        }
        guard let bytes = message.fileBytes else { return date }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " · " + date
    }

    private func open(_ message: ChatMessage) {
        guard let file = message.file else { return }
        if message.viewType == "Voice" || message.viewType == "Audio" {
            try? VoicePlayback.shared.toggle(URL(fileURLWithPath: file), messageID: message.id)
        } else {
            onJump(message.id)
        }
    }

    // MARK: - Confirmations

    private var confirmationTitle: String {
        switch confirmation {
        case .clear: String(localized: "Delete all messages in this chat?")
        case .block:
            chat.map { String(localized: "Block \($0.name)?") } ?? String(localized: "Block this user?")
        case .leave: String(localized: "Leave this group?")
        case .remove(let member): String(localized: "Remove \(member.displayName) from this group?")
        case nil: ""
        }
    }

    private func confirmationMessage(_ kind: Confirmation) -> String? {
        switch kind {
        case .clear: String(localized: "Deletes all messages in this chat on all your devices. You can't undo this.")
        case .block: String(localized: "You won't get their messages or calls. They aren't told.")
        case .leave, .remove: nil
        }
    }

    private func confirmationAction(_ kind: Confirmation) -> String {
        switch kind {
        case .clear: String(localized: "Clear Messages")
        case .block: String(localized: "Block Contact")
        case .leave: String(localized: "Leave Group")
        case .remove: String(localized: "Remove")
        }
    }

    private func perform(_ kind: Confirmation) {
        Task {
            switch kind {
            case .clear: await store.clearHistory()
            case .block: if let peer { await store.setBlocked(peer, true) }
            case .leave: await store.leaveGroup()
            case .remove(let member):
                do { try await store.removeMember(member.id) } catch { memberError = error.localizedDescription }
            }
            chatStore.reload()
        }
    }
}

private struct ProfileExpansion<Content: View>: View, Animatable {
    nonisolated var fraction: CGFloat
    let content: (CGFloat) -> Content

    nonisolated var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View { content(fraction) }
}

/// Place the actual text bounds: the same title can move from a centered label to the photo's leading inset.
private struct ProfileLabelLayout: Layout {
    let header: PeerInfoHeaderLayout

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, label) in subviews.enumerated() {
            let scale = index == 0 ? header.titleScale : header.subtitleScale
            let limit = max(1, header.width - 32 - 96 * header.collapseFraction * (1 - header.expansion))
            let size = label.sizeThatFits(ProposedViewSize(width: limit / scale, height: nil))
            label.place(
                at: CGPoint(
                    x: bounds.minX + header.labelCenterX(width: size.width, scale: scale),
                    y: bounds.minY + (index == 0 ? header.titleCenterY : header.subtitleCenterY)),
                anchor: .center, proposal: ProposedViewSize(size))
        }
    }
}

/// Reports its content's height scaled down by `1 - fraction`, the content itself keeping its full layout.
private struct ExpansionCollapse: Layout {
    let fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: size.width, height: size.height * (1 - fraction))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private extension DiguesTypography {
    static let peerActionLabel = DiguesFont(size: 11)
    static let peerPaneTab = DiguesFont(size: 15, weight: .medium)
    static let peerPhotoButton = DiguesFont(size: 15)
}

/// A drag released near the top settles at the top or with the title in the bar, never in between.
private struct HeaderSnapBehavior: ScrollTargetBehavior {
    /// The target is measured from the list's resting position.
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.y = PeerInfoHeaderLayout.settledOffset(target.rect.origin.y)
    }
}

/// A square shared-media thumbnail; videos show their length bottom-right.
private struct PeerInfoMediaCell: View {
    let message: ChatMessage
    let isRevealed: Bool
    let isViewed: Bool
    @State private var entry: BubbleImageCache.Entry?
    /// The file `entry` shows; the old picture stays until a replacement has decoded.
    @State private var entryFile: String?

    init(message: ChatMessage, isRevealed: Bool, isViewed: Bool) {
        self.message = message
        self.isRevealed = isRevealed
        self.isViewed = isViewed
        let cached = message.file.flatMap(BubbleImageCache.cached)
        _entry = State(initialValue: cached)
        _entryFile = State(initialValue: cached == nil ? nil : message.file)
    }

    var body: some View {
        let concealment = message.mediaConcealment
        let covered = concealment == .viewOnce || (concealment == .spoiler && !isRevealed)
        Color.gray.opacity(0.15)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if !covered, let image = entry?.image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
                if concealment.isHidden {
                    MediaSpoilerCover(
                        file: message.file, isVideo: message.viewType == "Video",
                        concealment: concealment, isRevealed: isRevealed, isViewed: isViewed,
                        needsDownload: false, showsViewedPill: false, animatesDust: false,
                        iconSize: 32, symbolSize: 15
                    )
                    .id(message.id)
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if message.viewType == "Video", let seconds = entry?.durationSeconds {
                    Text(BubbleFormat.duration(seconds: seconds))
                        .font(DiguesSystemFont.font(size: 11, weight: .semibold, monospacedDigit: true))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
            .task(id: message.file) {
                guard let file = message.file, file != entryFile else { return }
                let loaded = await BubbleImageCache.load(file, isVideo: message.viewType == "Video")
                guard !Task.isCancelled else { return }
                entry = loaded
                entryFile = loaded == nil ? nil : file
            }
            .accessibilityElement()
            .accessibilityLabel(message.viewType == "Video" ? "Video" : "Photo")
            .accessibilityValue(
                concealment == .viewOnce
                    ? (isViewed ? String(localized: "Viewed") : String(localized: "View Once"))
                    : (covered ? String(localized: "Spoiler") : "")
            )
            .accessibilityAddTraits(isViewed ? [] : .isButton)
    }
}

/// Add Member: the contacts not yet in the group, several at a time.
private struct AddMembersSheet: View {
    let members: Set<Int>
    let chatName: String
    let inviteQR: (() async throws -> String)?
    let add: (Set<PeerContact>) -> Void
    @State private var store: ContactsStore
    @State private var invitingViaLink = false
    @Environment(\.dismiss) private var dismiss

    init(
        session: CoreSession, accountId: Int, members: Set<Int>, chatName: String,
        inviteQR: (() async throws -> String)?, add: @escaping (Set<PeerContact>) -> Void
    ) {
        self.members = members
        self.chatName = chatName
        self.inviteQR = inviteQR
        self.add = add
        _store = State(initialValue: ContactsStore(client: session.client, accountId: accountId))
    }

    var body: some View {
        NavigationStack {
            NewGroupMembersView(
                store: store, title: "Add Member", confirm: "Add", excluding: members,
                inviteViaLink: inviteQR.map { _ in { invitingViaLink = true } }
            ) {
                add($0)
                dismiss()
            }
            .navigationDestination(isPresented: $invitingViaLink) {
                if let inviteQR { GroupInviteView(chatName: chatName, load: inviteQR) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(role: .close) { dismiss() } }
            }
        }
        .onAppear { store.reload() }
    }
}
