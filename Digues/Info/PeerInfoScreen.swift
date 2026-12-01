import Chatmail
import SwiftUI

/// The peer's profile: a 100pt avatar header that collapses into the bar title or, pulled down, expands into the full
/// photo; name and status, a row of action cards, an info card and the shared-media panes behind a sticky tab capsule.
struct PeerInfoScreen: View {
    let session: CoreSession
    let chatStore: ChatStore
    /// Pops back to the chat and scrolls to a message.
    let onJump: (Int) -> Void

    @State private var store: PeerInfoStore
    @State private var selectedPane: PeerInfoPane?
    /// The list's offset from rest (negative while pulled down), its top inset and size.
    @State private var scroll = ScrollMetrics()
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var isExpanded: Bool
    @State private var tabsPinned = false
    @State private var loadedPhoto: (path: String, image: UIImage)?
    @State private var viewerMessage: ChatMessage?
    @State private var showsSearch = false
    @State private var confirmation: Confirmation?
    @Environment(\.tabRouter) private var router
    @Environment(\.diguesTheme) private var theme
    @Environment(\.openURL) private var openURL

    private enum Confirmation: Identifiable {
        case clear, block, leave
        var id: Self { self }
    }

    /// `expandAvatar` opens with the photo already expanded (the chat's avatar button does that).
    /// `store` is the profile's store when the chat already loaded it (pushed complete from the first frame).
    init(
        session: CoreSession, chatStore: ChatStore, store: PeerInfoStore? = nil, expandAvatar: Bool = false,
        onJump: @escaping (Int) -> Void
    ) {
        self.session = session
        _isExpanded = State(initialValue: expandAvatar && chatStore.chat.map(Self.hasPhoto) == true)
        _loadedPhoto = State(initialValue: Self.loadPhoto(chatStore.chat?.profileImage))
        self.chatStore = chatStore
        self.onJump = onJump
        _store = State(
            initialValue: store
                ?? PeerInfoStore(
                    client: session.client, accountId: chatStore.accountId,
                    chatId: chatStore.chatId))
    }

    private var chat: ChatInfo? { chatStore.chat }
    private var peer: PeerContact? { chatStore.peer }
    private var isGroup: Bool { chat?.chatType == "Group" }
    private var pane: PeerInfoPane? {
        let panes = store.panes
        return selectedPane.flatMap { panes.contains($0) ? $0 : nil } ?? panes.first
    }

    private static func loadPhoto(_ path: String?) -> (path: String, image: UIImage)? {
        path.flatMap { path in UIImage.downsampled(contentsOfFile: path, maxPixelSize: 1200).map { (path, $0) } }
    }

    private static func hasPhoto(_ chat: ChatInfo) -> Bool {
        chat.profileImage != nil && !chat.isSelfTalk && !chat.isDeviceChat
    }

    /// The peer's photo, if it has one. Loaded once per file: a new UIImage on every render would make SwiftUI
    /// crossfade the photo while it grows.
    private var photo: UIImage? {
        guard let chat, Self.hasPhoto(chat), loadedPhoto?.path == chat.profileImage else { return nil }
        return loadedPhoto?.image
    }

    private var layout: PeerInfoHeaderLayout {
        PeerInfoHeaderLayout(
            width: scroll.size.width, screenHeight: scroll.screenHeight, statusBar: Self.statusBar,
            offset: scroll.offset, isExpanded: isExpanded, hasSubtitle: subtitle != nil)
    }

    /// The header lays out under the status bar band of Dynamic Island iPhones (54pt) rather than the 62pt safe area.
    /// shortcut: derived from the window's safe area, revisit if a device reports a band this misses.
    private static var statusBar: CGFloat {
        let top = UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 20
        return top >= 59 ? top - 8 : top
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Color.clear.frame(height: max(0, layout.buttonsTop - scroll.inset))
                actionButtons
                infoCard
                if !store.panes.isEmpty {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            paneContent
                        } header: {
                            tabs.padding(.vertical, 16)
                                // Pinned under the bar, the tabs hide the panes scrolling on above them.
                                .background { theme.list.blocksBackground.padding(.top, tabsPinned ? -scroll.inset : 0) }
                                .onGeometryChange(for: Bool.self) { [inset = scroll.inset] in
                                    $0.frame(in: .global).minY <= inset + 0.5
                                } action: {
                                    tabsPinned = $0
                                }
                        }
                    }
                    // The panes fill the height under the bar, so the list can always scroll the tabs up to it.
                    .frame(minHeight: scroll.size.height, alignment: .top)
                    .padding(.top, 1)
                }
            }
            .padding(.bottom, 24)
            // With no panes the header can still collapse into the bar.
            .frame(minHeight: scroll.size.height + PeerInfoHeaderLayout.snapDistance, alignment: .top)
        }
        .scrollTargetBehavior(HeaderSnapBehavior())
        .onScrollGeometryChange(for: ScrollMetrics.self) {
            ScrollMetrics(
                offset: $0.contentOffset.y + $0.contentInsets.top, inset: $0.contentInsets.top,
                screenHeight: $0.containerSize.height + $0.contentInsets.top + $0.contentInsets.bottom,
                size: $0.containerSize)
        } action: { _, metrics in
            scroll = metrics
            updateExpansion()
        }
        .onScrollPhaseChange { _, phase in scrollPhase = phase }
        // The header draws its own edge under the title (headerEdge).
        .scrollEdgeEffectHidden(true, for: .top)
        .background {
            ZStack(alignment: .topLeading) {
                theme.list.blocksBackground
                if scroll.size.width > 0 { avatarLayer }
            }
            .ignoresSafeArea()
        }
        .overlay {
            if scroll.size.width > 0 {
                ZStack(alignment: .top) {
                    headerEdge
                    titleLayer
                }
                .ignoresSafeArea()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(isExpanded ? .dark : nil, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .tabBar)
        .fullScreenCover(item: $viewerMessage) { message in
            MediaViewer(messages: (store.media[.media] ?? []).reversed(), initialId: message.id)
        }
        .sheet(isPresented: $showsSearch) {
            PeerInfoSearch(store: store) { id in
                showsSearch = false
                onJump(id)
            }
        }
        .confirmationDialog(
            confirmationTitle, isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            titleVisibility: .visible, presenting: confirmation
        ) { kind in
            Button(confirmationAction(kind), role: .destructive) { perform(kind) }
        }
        .coreEvents(session.events) { [store] in store.handle($0) }
        .onAppear { store.reload(isGroup: isGroup) }
        .onChange(of: isGroup) { store.reload(isGroup: isGroup) }
        .onChange(of: chat?.profileImage) { _, path in loadedPhoto = Self.loadPhoto(path) }
    }

    private var subtitle: String? { chat.flatMap { PeerStatus.subtitle(chat: $0, peer: peer) } }

    // MARK: - Header

    /// Expands the photo when the list is pulled 32pt past the top while the finger is down, and collapses it as soon
    /// as the list scrolls up again. Without a photo the pull just rubber-bands.
    private func updateExpansion() {
        let expand: Bool
        if scroll.offset <= PeerInfoHeaderLayout.expandOffset, scrollPhase == .interacting, photo != nil {
            expand = true
        } else if scroll.offset >= PeerInfoHeaderLayout.collapseOffset {
            expand = false
        } else {
            return
        }
        guard expand != isExpanded else { return }
        if expand { DiguesHaptics.impact(.medium) } else { DiguesHaptics.tap() }
        withAnimation(DiguesMotion.legacySlideSpring) { isExpanded = expand }
    }

    /// The round avatar, or the photo it grows into, drawn behind the list so the action buttons sit on the photo.
    @ViewBuilder private var avatarLayer: some View {
        let layout = layout
        let size = PeerInfoHeaderLayout.avatarSize
        Group {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: isExpanded ? layout.width : size, height: isExpanded ? layout.photoHeight : size)
                    .overlay { photoShadows(height: layout.photoHeight).opacity(isExpanded ? 1 : 0) }
                    .clipShape(RoundedRectangle(cornerRadius: isExpanded ? 0 : size / 2, style: .circular))
                    .scaleEffect(isExpanded ? 1 : layout.avatarScale)
                    .position(
                        isExpanded
                            ? CGPoint(x: layout.width / 2, y: layout.photoHeight / 2)
                            : CGPoint(x: layout.avatarCenterRest.x, y: layout.avatarCenterY))
            } else {
                avatar
                    .frame(width: size, height: size)
                    .scaleEffect(layout.avatarScale)
                    .position(x: layout.avatarCenterRest.x, y: layout.avatarCenterY)
            }
        }
        // The shrinking avatar slides up under the Dynamic Island and is cut off just above it.
        .mask(alignment: .top) {
            Rectangle().padding(.top, isExpanded || Self.statusBar < 54 ? 0 : Self.statusBar - 7)
        }
        .accessibilityHidden(true)
    }

    /// The expanded photo's shading: 40% black fading down over the top 88pt and up over the bottom 188pt, laid out as
    /// fractions of the frame so it scales with the photo while it grows. (No blur under the title: a blur rasterises at
    /// the old size while the frame animates and leaves a ghost of the small avatar.)
    private func photoShadows(height: CGFloat) -> some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.4), location: 0), .init(color: .clear, location: min(1, 88 / height)),
                .init(color: .clear, location: max(0, 1 - 188 / height)), .init(color: .black.opacity(0.4), location: 1),
            ],
            startPoint: .top, endPoint: .bottom)
    }

    /// Blurs and fades the list scrolled under the bar: solid page colour down to 60pt above the bar's bottom + 18pt,
    /// fading out over those 60pt. It fades in only once the avatar has scrolled away, so it never covers it.
    private var headerEdge: some View {
        let height = Self.statusBar + 44 + 18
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
        .opacity(isExpanded ? 0 : max(0, min(1, (scroll.offset - 120) / 30)))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Name and status: centred under the avatar and locking into the bar as the list scrolls up, or at the expanded
    /// photo's lower left.
    private var titleLayer: some View {
        let layout = layout
        let anchor: UnitPoint = isExpanded ? .leading : .center
        let alignment: Alignment = isExpanded ? .leading : .center
        return ZStack(alignment: .topLeading) {
            Text(chat?.name ?? "")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(isExpanded ? .white : theme.list.primaryText)
                .lineLimit(1)
                .frame(width: layout.width - 32, height: PeerInfoHeaderLayout.titleHeight, alignment: alignment)
                .scaleEffect(layout.titleScale, anchor: anchor)
                .position(x: layout.width / 2, y: layout.titleCenterY)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 17))
                    .foregroundStyle(isExpanded ? .white : theme.list.secondaryText)
                    .lineLimit(1)
                    .frame(width: layout.width - 32, height: PeerInfoHeaderLayout.subtitleHeight, alignment: alignment)
                    .scaleEffect(layout.subtitleScale, anchor: anchor)
                    .position(x: layout.width / 2, y: layout.subtitleCenterY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    id: chat.id, name: chat.name,
                    image: chat.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }, size: 100)
            }
        }
    }

    // MARK: - Action buttons

    private var actionButtons: some View {
        HStack(spacing: 8) {
            if let chat, !chat.isSelfTalk, !chat.isDeviceChat {
                if chat.isMuted {
                    actionButton(String(localized: "unmute"), icon: "bell.slash.fill") {
                        Task {
                            await store.setMuted(seconds: 0); chatStore.reload()
                        }
                    }
                } else {
                    Menu {
                        Button("Mute for 1 Hour", systemImage: "bell.badge") { mute(3600) }
                        Button("Mute for 8 Hours", systemImage: "moon") { mute(8 * 3600) }
                        Button("Mute for 2 Days", systemImage: "calendar") { mute(2 * 86400) }
                        Button("Mute Forever", systemImage: "bell.slash", role: .destructive) { mute(nil) }
                    } label: {
                        actionLabel(String(localized: "mute"), icon: "bell.fill")
                    }
                    .buttonStyle(.pressDim)
                }
            }
            actionButton(String(localized: "search"), icon: "magnifyingglass") { showsSearch = true }
            if let chat, !chat.isDeviceChat, !chat.isSelfTalk {
                Menu {
                    Button("Change Background", systemImage: "paintbrush") {
                        let chat = AppearanceSettings.chatKey(accountId: chatStore.accountId, chatId: chatStore.chatId)
                        router?.push(ChatBackgroundView(chat: chat).appearanceTheme(chat: chat))
                    }
                    Button("Clear Messages", systemImage: "eraser") { confirmation = .clear }
                    if isGroup {
                        Button("Leave Group", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            confirmation = .leave
                        }
                    } else if let peer {
                        if peer.isBlocked {
                            Button("Unblock User", systemImage: "hand.raised.slash") {
                                Task {
                                    await store.setBlocked(peer, false); chatStore.reload()
                                }
                            }
                        } else {
                            Button("Block User", systemImage: "hand.raised", role: .destructive) { confirmation = .block }
                        }
                    }
                } label: {
                    actionLabel(String(localized: "more"), icon: "ellipsis")
                }
                .buttonStyle(.pressDim)
            }
        }
        .padding(.horizontal, 16)
    }

    private func mute(_ seconds: Int64?) {
        Task {
            await store.setMuted(seconds: seconds); chatStore.reload()
        }
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title, icon: icon) }
            .buttonStyle(.pressDim)
    }

    /// Header action card: 58pt card, 16pt radius, 40pt icon box at the top, 11pt lowercase label.
    private func actionLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .medium))
                .frame(width: 40, height: 40)
                .padding(.top, 1)
            Text(title)
                .font(.system(size: 11))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isExpanded ? .white : theme.accent)
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .background {
            // On the expanded photo the cards turn to a 10% white tint over a blur of the photo.
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                shape.fill(.white.opacity(0.1))
            }
            .opacity(isExpanded ? 1 : 0)
            shape.fill(theme.list.blockCardBackground).opacity(isExpanded ? 0 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.localizedCapitalized)
    }

    // MARK: - Info card

    @ViewBuilder private var infoCard: some View {
        let rows = infoRows
        if !rows.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(theme.list.separator).frame(height: 1 / 3).padding(.leading, 16) }
                    let copy = {
                        UIPasteboard.general.string = row.value
                        DiguesHaptics.tap()
                    }
                    // A tap gesture rather than a Button, so links in the bio stay tappable.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.label).font(.system(size: 15)).foregroundStyle(theme.list.primaryText)
                        Text(row.accent ? AttributedString(row.value) : MessageLinks.attributed(row.value))
                            .font(.system(size: 17))
                            .foregroundStyle(row.accent ? theme.accent : theme.list.primaryText)
                            .tint(theme.accent)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: copy)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, copy)
                    .accessibilityHint(Text("Copies the \(row.label)", comment: "The value is a profile field: address or bio"))
                }
            }
            .background(
                theme.list.blockCardBackground,
                in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous)
            )
            .padding(.horizontal, 16)
            .padding(.top, 35)
        }
    }

    private var infoRows: [(label: String, value: String, accent: Bool)] {
        var rows: [(String, String, Bool)] = []
        if let peer, !isGroup {
            rows.append((String(localized: "address"), peer.address, true))
            if !peer.status.isEmpty { rows.append((String(localized: "bio"), peer.status, false)) }
        }
        return rows
    }

    // MARK: - Panes

    /// Pane tab strip: a 40pt glass capsule, selected item on a lighter inner capsule.
    private var tabs: some View {
        // The strip spreads the items over the capsule when they fit, otherwise it scrolls.
        ViewThatFits(in: .horizontal) {
            tabItems(fill: true)
            ScrollView(.horizontal) { tabItems(fill: false) }
                .scrollIndicators(.hidden)
        }
        .frame(height: 40)
        .diguesGlassPill()
        .padding(.horizontal, 16)
    }

    private func tabItems(fill: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(store.panes) { item in
                Button {
                    withAnimation(.spring(duration: 0.4, bounce: 0)) { selectedPane = item }
                } label: {
                    Text(item.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fill ? .infinity : nil)
                        .frame(height: 32)
                        .background {
                            if pane == item {
                                Capsule().fill(theme.list.primaryText.opacity(theme.isDark ? 0.1 : 0.08))
                                    .matchedGeometryEffect(id: "tab", in: tabSpace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(pane == item ? .isSelected : [])
            }
        }
        .padding(4)
    }

    @Namespace private var tabSpace

    @ViewBuilder private var paneContent: some View {
        switch pane {
        case .members: membersList
        case .media: mediaGrid
        case .links: linksList
        case .files, .music, .voice: fileList(store.media[pane!] ?? [])
        case nil: EmptyView()
        }
    }

    private var mediaGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 3), spacing: 1) {
            ForEach(store.media[.media] ?? []) { message in
                PeerInfoMediaCell(message: message)
                    .onTapGesture { viewerMessage = message }
            }
        }
    }

    private var membersList: some View {
        VStack(spacing: 0) {
            ForEach(store.members, id: \.id) { member in
                HStack(spacing: 12) {
                    AvatarView(
                        id: member.id, name: member.displayName,
                        image: member.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                        size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(member.id == 1 ? String(localized: "You") : member.displayName)
                            .font(.system(size: 17, weight: .medium)).foregroundStyle(theme.list.primaryText).lineLimit(1)
                        Text(member.id == 1 ? String(localized: "online") : PeerStatus.lastSeen(member.lastSeen))
                            .font(.system(size: 15))
                            .foregroundStyle(member.id == 1 ? theme.accent : theme.list.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(height: 56)
                .accessibilityElement(children: .combine)
            }
        }
        .background(
            theme.list.blockCardBackground,
            in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous)
        )
        .padding(.horizontal, 16)
    }

    private func fileList(_ messages: [ChatMessage]) -> some View {
        VStack(spacing: 0) {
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
        VStack(spacing: 0) {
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
                RoundedRectangle(cornerRadius: icon == nil ? 6 : 20, style: .continuous).fill(theme.accent)
                if let icon { Image(systemName: icon).font(.system(size: 18, weight: .medium)) }
                if let letter { Text(letter).font(.system(size: 20, weight: .medium)) }
            }
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.list.primaryText).lineLimit(1)
                Text(detail).font(.system(size: 14))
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
        case nil: ""
        }
    }

    private func confirmationAction(_ kind: Confirmation) -> String {
        switch kind {
        case .clear: String(localized: "Clear Messages")
        case .block: String(localized: "Block User")
        case .leave: String(localized: "Leave Group")
        }
    }

    private func perform(_ kind: Confirmation) {
        Task {
            switch kind {
            case .clear: await store.clearHistory()
            case .block: if let peer { await store.setBlocked(peer, true) }
            case .leave: await store.leaveGroup()
            }
            chatStore.reload()
        }
    }
}

private struct ScrollMetrics: Equatable {
    var offset: CGFloat = 0
    var inset: CGFloat = 0
    var screenHeight: CGFloat = 0
    /// The visible size between the bars.
    var size: CGSize = .zero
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
    @State private var entry: BubbleImageCache.Entry?
    /// The file `entry` shows; the old picture stays until a replacement has decoded.
    @State private var entryFile: String?

    init(message: ChatMessage) {
        self.message = message
        let cached = message.file.flatMap(BubbleImageCache.cached)
        _entry = State(initialValue: cached)
        _entryFile = State(initialValue: cached == nil ? nil : message.file)
    }

    var body: some View {
        Color.gray.opacity(0.15)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = entry?.image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if message.viewType == "Video", let seconds = entry?.durationSeconds {
                    Text(BubbleFormat.duration(seconds: seconds))
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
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
            .accessibilityAddTraits(.isButton)
    }
}

/// The search button searches the chat: it lists core's matches and jumps to the one tapped.
private struct PeerInfoSearch: View {
    let store: PeerInfoStore
    let onSelect: (Int) -> Void
    @State private var query = ""
    @State private var results: [ChatMessage] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        NavigationStack {
            List(results) { message in
                Button {
                    onSelect(message.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(message.isOutgoing ? String(localized: "You") : message.sender.displayName)
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.list.primaryText)
                            Spacer()
                            Text(message.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: 14)).foregroundStyle(theme.list.secondaryText)
                        }
                        Text(message.text).font(.system(size: 15)).foregroundStyle(theme.list.secondaryText).lineLimit(2)
                    }
                }
            }
            .listStyle(.plain)
            .overlay {
                if !query.isEmpty && results.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search messages")
            .task(id: query) {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                let found = await store.search(query)
                if !Task.isCancelled { results = found }  // a newer query cancels this one
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
