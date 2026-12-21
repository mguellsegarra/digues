import Chatmail
import SwiftUI

enum ChatListRoute {
    case chat(Int)
    case search(ChatListItem, messageId: Int?)
    case contact(PeerContact)
    case address(String)
    case archive
}

struct ChatListView: View {
    let session: CoreSession
    let store: ChatListStore
    let contacts: ContactsStore
    let folderStore: ChatFolderStore
    var interactionBridge: ChatListInteractionBridge? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.tabRouter) private var router
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    @State private var showsNewMessage = false
    @State private var searchActive = false
    @State private var search: ChatListSearch
    @State private var openingSearchResult: Task<Void, Never>?
    @State private var openError: String?
    @State private var pendingDelete: [Int] = []
    @State private var openingArchive = false
    @State private var swipeResetToken = 0
    /// The profile menu's pictures: a menu shows images, not views.
    @State private var menuAvatars: [Int: UIImage] = [:]
    @Environment(\.diguesTheme) private var theme

    init(
        session: CoreSession, store: ChatListStore, contacts: ContactsStore, folderStore: ChatFolderStore,
        interactionBridge: ChatListInteractionBridge? = nil
    ) {
        self.session = session
        self.store = store
        self.contacts = contacts
        self.folderStore = folderStore
        self.interactionBridge = interactionBridge
        _search = State(initialValue: ChatListSearch(client: store.client, accountId: store.accountId))
    }

    private var isEditing: Bool { editMode.isEditing }

    var body: some View {
        ChatListContent(
            store: store, session: session, selection: $selection, pendingDelete: $pendingDelete,
            searchActive: $searchActive, search: search, folderStore: folderStore,
            selfName: model.profiles.name(of: store.accountId),
            swipeResetToken: swipeResetToken, interactionBridge: interactionBridge, open: open
        )
        .environment(\.editMode, $editMode)
        .navigationTitle("Chats")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .background { NavigationBarPassthrough(isActive: searchActive) }
        .rootTabBarHidden(isEditing || searchActive)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if isEditing {
                editBar.transition(.move(edge: .bottom).combined(with: .opacity))
            } else if SyncPause.shared.isOn, !searchActive {
                SyncPausedBar()
            }
        }
        .onChange(of: search.term) { openingSearchResult?.cancel() }
        .onChange(of: searchActive, initial: true) { _, active in
            interactionBridge?.isSearching = active
            if active {
                swipeResetToken += 1
            } else {
                openingSearchResult?.cancel()
                search.scope = .all
            }
        }
        .onChange(of: isEditing, initial: true) { _, editing in
            interactionBridge?.isEditing = editing
            if editing { swipeResetToken += 1 }
        }
        .onChange(of: showsNewMessage) { _, presented in
            if presented { swipeResetToken += 1 }
        }
        .onChange(of: model.addProfile != nil) { _, presented in
            if presented { swipeResetToken += 1 }
        }
        .task(id: search.revision) {
            if search.term.isEmpty { await search.loadRecentItems() }
        }
        .onDisappear {
            openingSearchResult?.cancel()
            swipeResetToken += 1
        }
        .alert("Search", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
            Button("OK") { openError = nil }
        } message: {
            Text(openError ?? "")
        }
        .sheet(isPresented: $showsNewMessage) {
            NewMessageView(
                session: session, accountId: store.accountId,
                addContact: {
                    showsNewMessage = false
                    router?.push(AddContactView(client: session.client, accountId: store.accountId))
                }
            ) { chatId in
                showsNewMessage = false
                open(.chat(chatId))
            }
        }
        .task(id: model.profiles.profiles) { renderMenuAvatars() }
        .onChange(of: model.chatToOpen) { _, chat in
            guard chat != nil else { return }
            swipeResetToken += 1
            showsNewMessage = false
            if isEditing { setEditing(false) }
        }
    }

    private func titleLayer(visible: Bool, @ViewBuilder content: () -> some View) -> some View {
        content().opacity(visible ? 1 : 0).accessibilityHidden(!visible)
    }

    private var title: some View {
        // Every state stays laid out and swaps in place, so the title keeps one width and the bar never re-centres it;
        // no crossfade, which would overlap "Chats" and the status mid-way.
        let paused = SyncPause.shared.isOn
        return ZStack {
            titleLayer(visible: !paused && store.connection == nil) { Text("Chats") }
            ForEach(ChatListStore.Connection.allCases, id: \.self) { connection in
                titleLayer(visible: !paused && store.connection == connection) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(theme.chrome.navBarPrimaryText)
                        Text(connection.title)
                    }
                }
            }
            titleLayer(visible: paused) { Text("Offline") }
        }
        .font(DiguesTypography.navTitle)
        .lineLimit(1)
    }

    /// The profiles in core's order: a checkmark on the one shown, and the unread count of another.
    @ViewBuilder private func profileMenu(_ profiles: [Profile]) -> some View {
        // Toggles reserve the checkmark column on every row, so the names line up.
        ForEach(profiles) { profile in
            let isActive = profile.id == store.accountId
            Toggle(isOn: Binding(get: { isActive }, set: { if $0 { model.selectProfile(profile.id) } })) {
                Label {
                    Text(profile.name)
                } icon: {
                    if let image = menuAvatars[profile.id] { Image(uiImage: image) }
                }
                // No address: menus ignore line limits, and a long one wraps.
                if !isActive, profile.unread > 0 { Text("\(profile.unread) unread messages") }
            }
        }
        Divider()
        Button("Select Chats", systemImage: "checkmark.circle") { setEditing(true) }
            .disabled(store.rows.isEmpty)
        if SyncPause.shared.isOn {
            Button("Go Online", systemImage: "airplane") { SyncPause.shared.isOn = false }
        } else {
            Button("Go Offline", systemImage: "airplane") { SyncPause.shared.isOn = true }
        }
    }

    private func renderMenuAvatars() {
        var images: [Int: UIImage] = [:]
        for profile in model.profiles.profiles {
            let renderer = ImageRenderer(
                content: AvatarView(
                    id: profile.id, name: profile.name, coreColor: profile.color,
                    image: profile.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120) }, size: 28
                )
                .environment(\.diguesTheme, theme))
            renderer.scale = 3
            images[profile.id] = renderer.uiImage?.withRenderingMode(.alwaysOriginal)
        }
        menuAvatars = images
    }

    /// The active profile's picture in the leading slot; it opens the profiles, Select Chats and the sync pause.
    private func profileButton(_ profiles: [Profile]) -> some View {
        let active = profiles.first { $0.id == store.accountId }
        let otherUnread = model.profiles.unread(outside: store.accountId)
        return Menu {
            profileMenu(profiles)
        } label: {
            AvatarView(
                id: store.accountId, name: active?.name ?? "", coreColor: active?.color,
                image: active?.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120) }, size: 36
            )
            .frame(width: 44, height: 44)
            .diguesGlassCircle(.panel, interactive: true)
            // On the rim, as an overlay, so the slot keeps its size.
            .overlay(alignment: .topTrailing) {
                if otherUnread > 0 {
                    Circle().fill(theme.chatList.unreadBadgeActiveBackground)
                        .frame(width: 10, height: 10)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3, bounce: 0), value: otherUnread > 0)
        }
        .accessibilityLabel(Text("Switch Profile"))
        .accessibilityValue(otherUnread > 0 ? Text("\(otherUnread) unread messages") : Text(verbatim: ""))
    }

    /// Searching empties the bar (the field moves up into it) instead of hiding it: hiding the bar changes the list's
    /// safe area without animation and the rows jump. The items draw their own glass so they leave without an empty
    /// capsule fading behind.
    /// The bar's items sit 2pt lower than the system puts them, as in the reference.
    private static let barDrop: CGFloat = 2

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            title
                .foregroundStyle(theme.chrome.navBarPrimaryText)
                .accessibilityAddTraits(.isHeader)
                .offset(y: Self.barDrop)
                .opacity(searchActive ? 0 : 1)
                .animation(.easeOut(duration: searchActive ? 0.14 : 0.3), value: searchActive)
                .accessibilityHidden(searchActive)
        }
        if !searchActive {
            ToolbarItem(placement: .topBarLeading) {
                let profiles = model.profiles.profiles
                // Profiles load before the first screen, so this never flips after it appears.
                Group {
                    if profiles.count > 1, !isEditing {
                        profileButton(profiles)
                    } else {
                        editButton
                    }
                }
                .offset(y: Self.barDrop)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if !isEditing, !searchActive {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsNewMessage = true
                } label: {
                    Image("ChatListCompose")
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .diguesGlassCircle(.tinted(theme.accent), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New Message")
                .offset(y: Self.barDrop)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    private var editButton: some View {
        Button {
            setEditing(!isEditing)
        } label: {
            Group { if isEditing { Text("Done") } else { Text("Edit") } }
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(theme.chrome.navBarPrimaryText)
                .fixedSize()
                .padding(.horizontal, 12.5)
                .frame(height: 44)
                .diguesGlassPill(.panel, interactive: true)
        }
        .buttonStyle(.plain)
        .disabled(store.rows.isEmpty && !isEditing)
    }

    private func open(_ route: ChatListRoute, clearSelection: (@MainActor () -> Void)? = nil) {
        switch route {
        case .chat(let id):
            Task {
                let pushed =
                    await router?.openChat(id, session: session, accountId: store.accountId, seed: store.item(id)) ?? false
                if !pushed { clearSelection?() }
            }
        case .search(let item, let messageId):
            guard openingSearchResult == nil else {
                clearSelection?()
                return
            }
            if let messageId, !search.hits.contains(where: { $0.id == messageId && $0.chat.id == item.id }) {
                clearSelection?()
                return
            }
            search.remember(item)
            openingSearchResult = Task {
                defer { openingSearchResult = nil }
                let pushed =
                    await router?.openChat(
                        item.id, session: session, accountId: store.accountId, seed: item, messageId: messageId)
                    ?? false
                if !pushed { clearSelection?() }
            }
        case .contact(let contact):
            guard openingSearchResult == nil, search.contacts.contains(where: { $0.id == contact.id }) else {
                clearSelection?()
                return
            }
            openPeerChat { try await contacts.chatId(for: contact) }
        case .address(let address):
            guard openingSearchResult == nil, search.newAddress == address else {
                clearSelection?()
                return
            }
            openPeerChat { try await contacts.chatId(forAddress: address) }
        case .archive:
            guard !openingArchive else {
                clearSelection?()
                return
            }
            openingArchive = true
            Task {
                let archive = ChatListStore(client: session.client, accountId: store.accountId, archived: true)
                await archive.load()
                openingArchive = false
                let pushed = router?.push(ArchivedChatsView(session: session, store: archive)) ?? false
                if !pushed { clearSelection?() }
            }
        }
    }

    private func openPeerChat(_ chatId: @escaping () async throws -> Int?) {
        openingSearchResult = Task {
            defer { openingSearchResult = nil }
            do {
                guard let id = try await chatId() else { return }
                guard !Task.isCancelled, case .ready(let activeAccount) = model.phase, activeAccount == store.accountId else {
                    return
                }
                search.remember(id)
                await router?.openChat(id, session: session, accountId: store.accountId, seed: store.item(id))
            } catch {
                if !Task.isCancelled { openError = error.localizedDescription }
            }
        }
    }

    private func setEditing(_ editing: Bool) {
        // Checkmarks leave with the selection circles instead of clearing before they slide out.
        withAnimation(DiguesMotion.standardSpring) {
            editMode = editing ? .active : .inactive
        } completion: {
            if !isEditing { selection = [] }
        }
    }

    private var selectedChatIds: [Int] {
        store.rows.compactMap { row in row.chat.flatMap { selection.contains(row.id) ? $0.id : nil } }
    }

    /// Edit toolbar: three separate glass capsules where the tab bar was.
    private var editBar: some View {
        HStack {
            Button {
                if selection.isEmpty { store.markAllRead() } else { store.markRead(selectedChatIds) }
                setEditing(false)
            } label: {
                StableTitle(
                    selection.isEmpty ? String(localized: "Read All") : String(localized: "Read"),
                    among: [String(localized: "Read All"), String(localized: "Read")])
            }
            .disabled(
                !selection.isEmpty
                    && !store.rows.contains { selection.contains($0.id) && ($0.chat?.freshMessageCounter ?? 0) > 0 })
            Spacer()
            Button("Archive") {
                store.setArchived(selectedChatIds, true)
                setEditing(false)
            }
            .disabled(selection.isEmpty)
            Spacer()
            Button("Delete") { pendingDelete = selectedChatIds }
                .foregroundStyle(selection.isEmpty ? Color.secondary : theme.list.destructive)
                .disabled(selection.isEmpty)
        }
        .font(.system(size: 17))
        .buttonStyle(.glass)
        .controlSize(.extraLarge)
        .padding(.horizontal, DiguesMetrics.TabBar.sideMargin)
        .padding(.bottom, -17)
        .onChange(of: pendingDelete) { if pendingDelete.isEmpty, isEditing, selectedChatIds.isEmpty { setEditing(false) } }
    }
}

/// The list shared by Chats and Archived Chats: rows, swipe actions, long-press preview and menu.
struct ChatListContent: View {
    let store: ChatListStore
    let session: CoreSession
    @Binding var selection: Set<String>
    @Binding var pendingDelete: [Int]
    /// Non-nil shows the search band above the rows.
    var searchActive: Binding<Bool>? = nil
    var search: ChatListSearch? = nil
    /// Non-nil enables the folder tab bar, horizontal paging, folder tags, and folder context actions.
    var folderStore: ChatFolderStore? = nil
    /// The profile's own name for `/me` previews; core calls the self contact "Me".
    var selfName: String? = nil
    var swipeResetToken = 0
    var interactionBridge: ChatListInteractionBridge? = nil
    let open: (ChatListRoute, (@MainActor () -> Void)?) -> Void
    @Environment(\.tabRouter) private var router
    @Environment(\.editMode) private var editMode
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Distance scrolled from the top of the content (0 at rest, negative while pulled down).
    @State private var scrollOffset: CGFloat = 0
    /// The list's top safe area (status bar + navigation bar), to pin the active field under the status bar.
    @State private var safeTop: CGFloat = 0
    @State private var keyboardHold = KeyboardHold()
    /// A hidden archive shows after a pull past the top, until it scrolls out of sight.
    @State private var archiveRevealed = false
    @State private var toast: ArchiveToast?
    @State private var toastDismissal: Task<Void, Never>?
    @State private var pendingBlock: ChatListItem?
    @State private var pager = ChatFolderPagerState()
    @State private var editingFolder: ChatFolder?
    @State private var sheetResetToken = 0

    private static let archiveRevealPull: CGFloat = 60

    /// A hidden archive is left out of the rows until a pull reveals it.
    private var archiveCollapsed: Bool { store.archiveHidden && !archiveRevealed }
    private var showsFolderBar: Bool { folderStore?.hasFolders == true && !store.archived }
    private var combinedSwipeResetToken: Int { swipeResetToken + sheetResetToken }

    var body: some View {
        ZStack {
            if searchActive?.wrappedValue == true, let search {
                ChatListSearchResults(search: search, home: store, open: { open($0, nil) })
                    .coreEvents(session.events) { [search] in search.handle($0) }
                    .onAppear { if search.finished { search.restart() } }
                    // The field crosses the first row as it rises; let it clear the avatars before they appear.
                    .transition(
                        reduceMotion
                            ? .identity
                            : .asymmetric(
                                insertion: .opacity.animation(.easeOut(duration: 0.1).delay(0.12)),
                                removal: .opacity.animation(.easeOut(duration: 0.12))))
            } else {
                list
                    .transition(
                        reduceMotion
                            ? .identity
                            : .asymmetric(
                                insertion: .opacity,
                                removal: .opacity.animation(.easeOut(duration: 0.16))))
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.safeAreaInsets.top
        } action: {
            safeTop = $0
        }
        .overlay(alignment: .top) {
            if let searchActive, let search { searchBand(searchActive, search: search) }
        }
        .overlay(alignment: .top) {
            if let folderStore, showsFolderBar, searchActive?.wrappedValue != true {
                folderBarOverlay(folderStore)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if searchActive?.wrappedValue != true, let toast {
                ArchiveToastView(toast: toast)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .safeAreaPadding(.bottom, keyboardHold.held ?? 0)
        .ignoresSafeArea(.keyboard, edges: keyboardHold.held == nil ? [] : .bottom)
        .onChange(of: folderStore?.orderedTabs ?? []) { _, tabs in
            pager.syncSelection(tabs: tabs)
        }
        .onChange(of: editingFolder != nil) { _, presented in
            if presented { sheetResetToken += 1 }
        }
        .onAppear {
            let scrollOffset = $scrollOffset
            router?.onReselect = { [pager, folderStore] in
                let tabs = folderStore?.hasFolders == true ? folderStore?.orderedTabs ?? [] : []
                switch ChatListReselect.action(
                    isSettling: pager.isSettling,
                    scrollOffset: scrollOffset.wrappedValue,
                    searchBandHeight: SearchPill.bandHeight,
                    selectedTab: pager.selectedTab,
                    tabs: tabs
                ) {
                case .ignore:
                    return true
                case .selectFirstFolder(let first):
                    pager.select(first, tabs: tabs)
                    return true
                case .scrollToTop:
                    return false
                }
            }
        }
        .sheet(item: $editingFolder) { folder in
            if let folderStore {
                ChatFolderEditorSheet(folderStore: folderStore, chatListStore: store, editing: folder)
            }
        }
    }

    private func folderBarOverlay(_ folderStore: ChatFolderStore) -> some View {
        let tabs = folderStore.orderedTabs
        return ChatFolderTabBar(
            tabs: tabs,
            folderStore: folderStore,
            rows: store.rows,
            archivedChats: store.archivedChats,
            pager: pager,
            onEditFolder: { editingFolder = $0 },
            onReorderFolders: {
                router?.push(ChatFoldersSettingsView(folderStore: folderStore, chatListStore: store, startEditing: true))
            },
            onDeleteFolder: { folder in
                withAnimation(DiguesMotion.standardSpring) {
                    folderStore.delete(folder.id)
                }
            }
        )
        .offset(y: ChatFolderTabBar.top(scrollOffset: scrollOffset))
        .opacity(editMode?.wrappedValue.isEditing == true ? 0.5 : 1)
        .allowsHitTesting(editMode?.wrappedValue.isEditing != true)
    }

    private func searchBand(_ active: Binding<Bool>, search: ChatListSearch) -> some View {
        @Bindable var search = search
        let layout = SearchPillScroll.layout(offset: active.wrappedValue ? 0 : scrollOffset)
        return SearchPill(
            query: $search.query, isActive: active, visibleHeight: active.wrappedValue ? SearchPill.fieldHeight : layout.height,
            isEnabled: editMode?.wrappedValue.isEditing != true
        )
        .offset(y: active.wrappedValue ? activeTop : layout.top)
        .allowsHitTesting(layout.height > 0)
    }

    /// The active field sits 8pt under the status bar, inside the emptied navigation bar.
    private var activeTop: CGFloat {
        let statusBar = UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 0
        return statusBar + SearchPill.activeTopInset - safeTop
    }

    private var list: some View {
        let baseRows = archiveCollapsed ? store.rows.filter { $0.chat != nil } : store.rows
        let tagsProvider: (ChatListItem) -> [ChatFolder] = { item in
            folderStore?.tags(for: item) ?? []
        }
        let mediaPreviewProvider: (ChatListItem) -> ChatListMediaPreview? = { item in
            store.mediaPreview(for: item.id)
        }
        return Group {
            if let folderStore, showsFolderBar {
                ChatFolderPager(
                    tabs: folderStore.orderedTabs,
                    rowsForTab: { tab in
                        folderStore.filteredRows(from: baseRows, archivedChats: store.archivedChats, for: tab)
                    },
                    showsSearchBand: searchActive != nil,
                    extraTopBandHeight: ChatFolderTabBar.bandHeight,
                    archiveHidden: store.archiveHidden,
                    isEditing: editMode?.wrappedValue.isEditing == true,
                    tagsProvider: tagsProvider,
                    mediaPreviewProvider: mediaPreviewProvider,
                    swipeResetToken: combinedSwipeResetToken,
                    interactionBridge: interactionBridge,
                    selection: $selection,
                    pager: pager,
                    actionsForTab: { tab in rowActions(for: tab) },
                    onActiveScrollOffset: { offset, dragging in
                        scrollOffset = offset
                        updateArchiveReveal(offset: offset, dragging: dragging)
                    }
                )
            } else {
                ChatListCollection(
                    rows: baseRows, showsSearchBand: searchActive != nil, archiveHidden: store.archiveHidden,
                    isEditing: editMode?.wrappedValue.isEditing == true, tagsProvider: tagsProvider,
                    mediaPreviewProvider: mediaPreviewProvider,
                    swipeResetToken: combinedSwipeResetToken,
                    interactionBridge: interactionBridge,
                    selection: $selection, actions: rowActions(for: .allChats)
                )
            }
        }
        .ignoresSafeArea(.container, edges: .vertical)
        .scrollEdgeEffectHidden(true, for: .top)
        .background(theme.chatList.background)
        .overlay {
            if !store.isLoaded, store.error != nil {
                ContentUnavailableView {
                    Label("Couldn't load chats", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Retry") { store.reload() }
                }
            } else if store.isLoaded, baseRows.isEmpty, !showsFolderBar || pager.selectedTab == .allChats {
                if store.archived {
                    ContentUnavailableView("No archived chats", systemImage: "archivebox")
                } else {
                    InviteEmptyState(title: "No chats yet", systemImage: "bubble.left.and.bubble.right") {
                        router?.push(AddContactView(client: session.client, accountId: store.accountId))
                    }
                }
            }
        }
        .alert(
            String(localized: "Block \(pendingBlock?.name ?? "")?"),
            isPresented: Binding(
                get: { pendingBlock != nil },
                set: { if !$0 { pendingBlock = nil } })
        ) {
            Button("Block and Delete", role: .destructive) {
                if let pendingBlock { store.blockChat(pendingBlock.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You will no longer receive messages from this contact, and the chat will be deleted.")
        }
        .alert(
            deleteTitle,
            isPresented: Binding(
                get: { !pendingDelete.isEmpty },
                set: { if !$0 { pendingDelete = [] } })
        ) {
            Button(pendingDelete.count > 1 ? "Delete \(pendingDelete.count) Chats" : "Delete Chat", role: .destructive) {
                store.delete(pendingDelete)
                selection = []
                pendingDelete = []
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                pendingDelete.count > 1
                    ? "These chats and their messages will be deleted from this device, your other devices and the server. This can't be undone."
                    : "The chat and its messages will be deleted from this device, your other devices and the server. This can't be undone."
            )
        }
    }

    private var deleteTitle: String {
        if pendingDelete.count == 1, let chat = store.rows.lazy.compactMap(\.chat).first(where: { $0.id == pendingDelete[0] }) {
            return String(localized: "Delete the chat with \(chat.name)?")
        }
        return String(localized: "Delete \(pendingDelete.count) chats?")
    }

    /// Full-width separators go under a hidden Archived Chats row, the last pinned row (a shown archive counts as
    /// pinned) and the last row.
    static func fullWidthSeparator(rows: [ChatListStore.Row], index: Int, archiveHidden: Bool) -> Bool {
        guard index + 1 < rows.count else { return true }
        let nextIsPinned = rows[index + 1].chat?.isPinned == true
        switch rows[index] {
        case .archive: return archiveHidden || !nextIsPinned
        case .chat(let item): return item.isPinned && !nextIsPinned
        }
    }

    private func rowActions(for tab: ChatFolderTabId) -> ChatListRowActions {
        ChatListRowActions(
            accountId: store.accountId,
            selfName: selfName,
            open: { row, clearSelection in
                switch row {
                case .chat(let item): open(.chat(item.id), clearSelection)
                case .archive: open(.archive, clearSelection)
                }
            },
            leading: { row in row.chat.map(leadingSwipes) ?? [] },
            trailing: { row in
                switch row {
                case .chat(let item): return trailingSwipes(item)
                case .archive:
                    let hidden = store.archiveHidden
                    return [
                        RowSwipeAction(
                            title: hidden ? String(localized: "Pin") : String(localized: "Hide"),
                            systemImage: hidden ? "arrow.down.to.line" : "arrow.up.to.line",
                            tint: hidden ? theme.chatList.swipePin : theme.chatList.swipeArchive
                        ) { setArchiveHidden(!hidden) }
                    ]
                }
            },
            menu: { row in
                switch row {
                case .chat(let item): rowMenu(item, activeTab: tab)
                case .archive(let unread, _): archiveMenu(unread: unread)
                }
            },
            scrolled: { offset, dragging in
                scrollOffset = offset
                updateArchiveReveal(offset: offset, dragging: dragging)
            },
            archiveScrolledAway: { if archiveRevealed { archiveRevealed = false } },
            reorderPinned: { store.reorderPinned($0) })
    }

    private func leadingSwipes(_ item: ChatListItem) -> [RowSwipeAction] {
        let unread = item.freshMessageCounter > 0
        return [
            RowSwipeAction(
                title: unread ? String(localized: "Read") : String(localized: "Unread"),
                systemImage: unread ? "checkmark.message.fill" : "message.badge.fill", tint: theme.chatList.swipeUnread
            ) { store.toggleRead(item) },
            RowSwipeAction(
                title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                systemImage: item.isPinned ? "pin.slash.fill" : "pin.fill", tint: theme.chatList.swipePin
            ) { store.setPinned(item, !item.isPinned) },
        ]
    }

    private func trailingSwipes(_ item: ChatListItem) -> [RowSwipeAction] {
        [
            RowSwipeAction(
                title: store.archived ? String(localized: "Unarchive") : String(localized: "Archive"),
                systemImage: store.archived ? "archivebox.circle.fill" : "archivebox.fill", tint: theme.chatList.swipeArchive
            ) { store.setArchived(item.id, !store.archived) },
            RowSwipeAction(title: String(localized: "Delete"), systemImage: "trash.fill", tint: theme.chatList.swipeDelete) {
                pendingDelete = [item.id]
            },
            RowSwipeAction(
                title: item.isMuted ? String(localized: "Unmute") : String(localized: "Mute"),
                systemImage: item.isMuted ? "bell.fill" : "bell.slash.fill", tint: theme.chatList.swipeMute
            ) { store.setMuted(item, !item.isMuted) },
        ]
    }

    /// Long-press: the chat's latest messages over a menu; tapping the preview opens the chat.
    private func rowMenu(_ item: ChatListItem, activeTab: ChatFolderTabId) -> RowContextMenu {
        let unread = item.freshMessageCounter > 0
        let store = store, session = session, open = open, pendingDelete = $pendingDelete, pendingBlock = $pendingBlock
        let folderStore = folderStore
        let folderElements: [UIMenuElement]
        if let folderStore, folderStore.hasFolders, !store.archived {
            switch activeTab {
            case .allChats:
                let folderActions = folderStore.orderedTabs.compactMap { tab -> UIAction? in
                    guard case .folder(let id) = tab, let folder = folderStore.folder(id: id) else { return nil }
                    let included = folder.matches(item)
                    return UIAction(
                        title: folder.title,
                        image: UIImage(systemName: "folder"),
                        state: included ? .on : .off
                    ) { _ in
                        folderStore.toggleChat(item, in: id)
                    }
                }
                folderElements =
                    folderActions.isEmpty
                    ? []
                    : [
                        UIMenu(
                            title: String(localized: "Add to Folder"),
                            image: UIImage(systemName: "folder.badge.plus"),
                            children: folderActions
                        )
                    ]
            case .folder(let folderId):
                folderElements = [
                    UIAction(
                        title: String(localized: "Remove from Folder"),
                        image: UIImage(systemName: "folder.badge.minus")
                    ) { _ in
                        folderStore.removeChat(item, from: folderId)
                    }
                ]
            }
        } else {
            folderElements = []
        }
        let request: [UIMenuElement] =
            item.isContactRequest
            ? [
                UIAction(title: String(localized: "Accept"), image: UIImage(systemName: "checkmark.bubble")) { _ in
                    store.acceptContactRequest(item.id)
                },
                UIAction(title: String(localized: "Block"), image: UIImage(systemName: "hand.raised"), attributes: .destructive) {
                    _ in pendingBlock.wrappedValue = item
                },
            ] : []
        return RowContextMenu(
            menu: {
                let notificationMenu: [UIMenuElement]
                if !item.isSelfTalk && !item.isDeviceTalk {
                    let silent = NotificationPreferences.isSilent(accountId: store.accountId, chatId: item.id)
                    var sections: [UIMenuElement] = []
                    if item.isMuted {
                        sections.append(
                            UIAction(title: String(localized: "Unmute"), image: UIImage(systemName: "bell")) { _ in
                                store.setMuted(item, seconds: 0)
                            })
                    } else {
                        let soundAction =
                            silent
                            ? UIAction(
                                title: String(localized: "Turn Sound On"), image: UIImage(systemName: "speaker.wave.2")
                            ) { _ in
                                NotificationPreferences.setSilent(false, accountId: store.accountId, chatId: item.id)
                            }
                            : UIAction(
                                title: String(localized: "Turn Sound Off"), image: UIImage(systemName: "speaker.slash")
                            ) { _ in
                                NotificationPreferences.setSilent(true, accountId: store.accountId, chatId: item.id)
                            }
                        sections.append(UIMenu(options: .displayInline, children: [soundAction]))
                    }
                    let durations = UIMenu(
                        options: .displayInline,
                        children: [
                            UIAction(
                                title: String(localized: "Mute for 1 Hour"), image: UIImage(systemName: "clock")
                            ) { _ in
                                store.setMuted(item, seconds: 3600)
                            },
                            UIAction(title: String(localized: "Mute for 8 Hours"), image: UIImage(systemName: "moon")) { _ in
                                store.setMuted(item, seconds: 8 * 3600)
                            },
                            UIAction(
                                title: String(localized: "Mute for 2 Days"), image: UIImage(systemName: "calendar")
                            ) { _ in
                                store.setMuted(item, seconds: 2 * 86400)
                            },
                            UIAction(
                                title: String(localized: "Mute Forever"),
                                image: UIImage(systemName: "bell.slash")
                            ) { _ in
                                store.setMuted(item, seconds: nil)
                            },
                        ])
                    sections.append(durations)
                    let menuIcon = item.isMuted ? "bell.slash" : (silent ? "speaker.slash" : "bell")
                    notificationMenu = [
                        UIMenu(
                            title: String(localized: "Notifications"),
                            image: UIImage(systemName: menuIcon),
                            children: sections)
                    ]
                } else {
                    notificationMenu = []
                }
                return UIMenu(
                    children: folderElements + request + [
                        UIAction(
                            title: unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread"),
                            image: UIImage(systemName: unread ? "checkmark.message" : "message.badge")
                        ) { _ in store.toggleRead(item) },
                        UIAction(
                            title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                            image: UIImage(systemName: item.isPinned ? "pin.slash" : "pin")
                        ) { _ in store.setPinned(item, !item.isPinned) },
                    ] + notificationMenu + [
                        UIAction(
                            title: store.archived ? String(localized: "Unarchive") : String(localized: "Archive"),
                            image: UIImage(systemName: "archivebox")
                        ) { _ in store.setArchived(item.id, !store.archived) },
                        UIAction(
                            title: String(localized: "Delete"), image: UIImage(systemName: "trash"), attributes: .destructive
                        ) {
                            _ in
                            pendingDelete.wrappedValue = [item.id]
                        },
                    ])
            },
            preview: { environment, onReady in
                let card = ChatPreviewCard(
                    session: session, accountId: store.accountId, chatId: item.id, title: item.name, onReady: onReady)
                let controller = UIHostingController(rootView: card.environment(\.self, environment))
                controller.view.backgroundColor = .clear
                return controller
            }, waitsForReady: true, preferredPreviewHeight: nil, commit: { open(.chat(item.id), nil) })
    }

    /// Long-press: the newest archived chats over Mark All as Read and Hide / Pin.
    private func archiveMenu(unread: Int) -> RowContextMenu {
        let store = store, open = open, hidden = store.archiveHidden
        let setHidden = { (hidden: Bool) in setArchiveHidden(hidden) }
        return RowContextMenu(
            menu: {
                UIMenu(children: [
                    UIAction(
                        title: String(localized: "Mark All as Read"), image: UIImage(systemName: "checkmark.message"),
                        attributes: unread == 0 ? .disabled : []
                    ) { _ in store.markArchiveRead() },
                    UIAction(
                        title: hidden ? String(localized: "Pin in Chat List") : String(localized: "Hide from Chat List"),
                        image: UIImage(systemName: hidden ? "pin" : "pin.slash")
                    ) { _ in setHidden(!hidden) },
                ])
            },
            preview: { environment, onReady in
                let card = ArchivePreviewCard(items: store.archivedTop, mediaPreviews: store.mediaPreviews)
                let controller = UIHostingController(rootView: card.environment(\.self, environment))
                controller.view.backgroundColor = .clear
                onReady()
                return controller
            }, waitsForReady: false, preferredPreviewHeight: ArchivePreviewCard.height(forCount: store.archivedTop.count),
            commit: { open(.archive, nil) })
    }

    private func setArchiveHidden(_ hidden: Bool) {
        withAnimation(DiguesMotion.standardSpring) {
            store.archiveHidden = hidden
            archiveRevealed = false
        }
        showToast(hidden ? .hidden : .pinned)
    }

    /// Pulling a hidden archive into view inserts its row; scrolling it out of sight hides it again.
    private func updateArchiveReveal(offset: CGFloat, dragging: Bool) {
        guard store.archiveHidden, searchActive?.wrappedValue == false, case .archive? = store.rows.first else { return }
        if !archiveRevealed, dragging, offset < -Self.archiveRevealPull, editMode?.wrappedValue.isEditing != true {
            DiguesHaptics.impact(.medium)
            withAnimation(DiguesMotion.standardSpring) { archiveRevealed = true }
        }
    }

    private func showToast(_ kind: ArchiveToast) {
        toastDismissal?.cancel()
        withAnimation(DiguesMotion.standardSpring) { toast = kind }
        toastDismissal = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            withAnimation(DiguesMotion.standardSpring) { toast = nil }
        }
    }
}

enum ArchiveToast {
    case pinned, hidden
}

enum ChatListReselect {
    enum Action: Equatable {
        case ignore
        case selectFirstFolder(ChatFolderTabId)
        case scrollToTop
    }

    /// Re-tapping the Chats tab ignores taps mid-transition, switches to the first folder when already at or near
    /// the top (including with the search pill folded), and otherwise scrolls the current folder to the top.
    nonisolated static func action(
        isSettling: Bool,
        scrollOffset: CGFloat,
        searchBandHeight: CGFloat,
        selectedTab: ChatFolderTabId,
        tabs: [ChatFolderTabId]
    ) -> Action {
        if isSettling { return .ignore }
        if scrollOffset <= searchBandHeight + 1, let first = tabs.first, selectedTab != first {
            return .selectFirstFolder(first)
        }
        return .scrollToTop
    }
}

/// Glass note over the tab bar after the archive is pinned or hidden, saying how to undo it.
struct ArchiveToastView: View {
    let toast: ArchiveToast

    var body: some View {
        ToastView(
            title: toast == .pinned ? "Archive pinned" : "Archive hidden",
            subtitle: Text(toast == .pinned ? "Swipe left on the archive to hide it." : "Pull down to see the archive.")
        ) {
            Image(systemName: toast == .pinned ? "info.circle" : "archivebox")
                .font(.system(size: 22))
                .frame(width: 28)
        }
        .padding(.horizontal, DiguesMetrics.TabBar.sideMargin - 13)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Long-press peek of the archive: its newest chats under an "Archived Chats" title.
struct ArchivePreviewCard: View {
    let items: [ChatListItem]
    var mediaPreviews: [Int: ChatListMediaPreview] = [:]
    @Environment(\.diguesTheme) private var theme

    private static let titleHeight: CGFloat = 56

    static func height(forCount count: Int) -> CGFloat {
        Self.titleHeight + CGFloat(max(count, 1)) * DiguesMetrics.ChatList.rowHeight
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Archived Chats")
                .font(DiguesTypography.navTitle)
                .foregroundStyle(theme.chatList.titleText)
                .frame(height: Self.titleHeight)
            ForEach(items, id: \.id) { ChatListRow(item: $0, mediaPreview: mediaPreviews[$0.id]) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.chatList.background)
    }
}

struct ArchivedChatsView: View {
    let session: CoreSession
    let store: ChatListStore
    @Environment(\.tabRouter) private var router
    @State private var selection = Set<String>()
    @State private var pendingDelete: [Int] = []

    var body: some View {
        ChatListContent(store: store, session: session, selection: $selection, pendingDelete: $pendingDelete) {
            route, clearSelection in
            guard case .chat(let id) = route else {
                clearSelection?()
                return
            }
            Task {
                let pushed =
                    await router?.openChat(id, session: session, accountId: store.accountId, seed: store.item(id)) ?? false
                if !pushed { clearSelection?() }
            }
        }
        .navigationTitle("Archived Chats")
        .navigationBarTitleDisplayMode(.inline)
        .coreEvents(session.events) { [store] in store.handle($0) }
        .onAppear { store.reload() }
    }
}

/// Long-press peek: the chat's newest messages over its wallpaper. Never marks them read (ChatStore stays invisible).
struct ChatPreviewCard: View {
    let title: String
    let onReady: () -> Void
    @State private var store: ChatStore
    @State private var signaledReady = false

    init(session: CoreSession, accountId: Int, chatId: Int, title: String, onReady: @escaping () -> Void = {}) {
        self.title = title
        self.onReady = onReady
        let store = ChatStore(client: session.client, accountId: accountId, chatId: chatId)
        store.reload()
        _store = State(initialValue: store)
    }

    private var isLoaded: Bool {
        store.chat != nil || !store.messages.isEmpty || store.error != nil
    }

    private var subtitle: String? {
        store.chat.flatMap { PeerStatus.subtitle(chat: $0, peer: store.peer) }
    }

    var body: some View {
        ChatHistoryView(
            items: HistoryItem.build(store.messages, isGroup: store.chat?.chatType == "Group"),
            topInset: 60, bottomInset: 8, actions: ChatActions(), jumpTarget: .constant(nil)
        )
        .background { ChatWallpaperView() }
        .overlay(alignment: .top) {
            VStack(spacing: 1) {
                Text(title)
                    .font(DiguesTypography.navTitle)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DiguesTypography.navSubtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: 40)
            .diguesGlassPill(.panel)
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appearanceTheme(chat: chat)
        .onAppear { notifyReadyIfLoaded() }
        .onChange(of: isLoaded) { notifyReadyIfLoaded() }
    }

    private func notifyReadyIfLoaded() {
        guard !signaledReady, isLoaded else { return }
        signaledReady = true
        onReady()
    }

    private var chat: String { AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId) }
}

extension ChatListItem {
    /// Saved Messages keeps one title across the list and search, whatever the core calls it.
    var displayName: String { isSelfTalk ? String(localized: "Saved Messages") : name }
}

struct ChatListRow: View {
    @AppStorage(PastedLinkCleaner.receivedKey) private var cleansReceivedLinks = false
    @AppStorage(NotificationPreferences.silentChatsKey, store: NotificationPreferences.store) private var silentChats = ""
    let item: ChatListItem
    var accountId: Int? = nil
    var selfName: String? = nil
    var folderTags: [ChatFolder] = []
    var mediaPreview: ChatListMediaPreview? = nil
    @Environment(\.diguesTheme) private var theme

    private var isSilent: Bool {
        guard let accountId, !item.isMuted, !item.isSelfTalk, !item.isDeviceTalk else { return false }
        return NotificationPreferences.silentChatKeys(from: silentChats)
            .contains(NotificationPreferences.silentChatKey(accountId: accountId, chatId: item.id))
    }

    var body: some View {
        ChatListRowLayout(
            avatar: { ChatListAvatar(item: item) },
            title: {
                HStack(spacing: 3) {
                    Text(item.displayName)
                        .font(DiguesTypography.chatListTitle)
                        .foregroundStyle(theme.chatList.titleText)
                        .lineLimit(1)
                    if item.isDeviceTalk { VerifiedBadgeView(kind: .deviceSystem, size: 15) }
                    if item.isContactRequest {
                        Text("Request")
                            .font(DiguesTypography.contactSubtitle)
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 6)
                            .background(theme.accent.opacity(0.12), in: .capsule)
                    }
                    if item.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(height: 0)
                            .foregroundStyle(theme.chatList.mutedIcon)
                            .accessibilityHidden(true)
                    } else if isSilent {
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(height: 0)
                            .foregroundStyle(theme.chatList.mutedIcon)
                            .accessibilityHidden(true)
                    }
                }
            },
            accessory: {
                HStack(spacing: 0) {
                    // Saved Messages never shows receipts, only the sending clock.
                    if let status = MessageDeliveryStatus(coreState: item.summaryStatus), !item.isSelfTalk || status == .sending {
                        CheckmarksView(status: status, context: .chatList)
                    }
                    if let date = item.lastUpdatedDate {
                        Text(ChatListDate.format(date))
                            .font(DiguesTypography.chatListTimestamp)
                            .foregroundStyle(theme.chatList.timestampText)
                    }
                }
            }, preview: { preview },
            badge: {
                if item.freshMessageCounter > 0 {
                    UnreadBadgeView(count: item.freshMessageCounter, isMuted: item.isMuted)
                        .transition(.scale.combined(with: .opacity))
                } else if item.isPinned {
                    Image(decorative: "ChatListPinned").resizable().frame(width: 20, height: 20)
                        .foregroundStyle(theme.chatList.pinnedIcon)
                }
            }
        )
        .animation(DiguesMotion.standardSpring, value: item.freshMessageCounter)
    }

    private var previewText: String {
        let received = !(20...28).contains(item.summaryStatus)  // DC_STATE_OUT_*
        let cleans = received && cleansReceivedLinks
        return MessageMarkup.summaryPreview(
            PastedLinkCleaner.cleanedShown(item.summaryText2, enabled: cleans) ?? item.summaryText2)
    }

    @ViewBuilder private var preview: some View {
        // Core puts its translated "Draft" (or the group sender) in summaryText1, so the state tells a draft apart.
        let isDraft = item.summaryStatus == 19  // DC_STATE_OUT_DRAFT
        // Core's prefix is "Me" for our own messages and empty for the peer's in a 1:1 chat.
        let isOutgoing = (20...28).contains(item.summaryStatus)  // DC_STATE_OUT_*
        let name = isOutgoing ? selfName ?? item.summaryText1 : item.summaryText1.isEmpty ? item.name : item.summaryText1
        let action = isDraft ? nil : MessageMarkup.actionPreview(item.summaryText2, by: name)
        // A draft, or a group's sender, gets a line of its own above a one-line message; a 1:1 chat shows the text bare.
        let header =
            action == nil && !item.summaryText1.isEmpty && (isDraft || item.chatType == "Group")
        let hasTags = !folderTags.isEmpty
        let inlineMedia = isDraft ? nil : mediaPreview
        if let action {
            VStack(alignment: .leading, spacing: 3) {
                Text(action).italic().foregroundStyle(theme.chatList.previewText)
                    .font(DiguesTypography.chatListPreview).lineSpacing(2).lineLimit(hasTags ? 1 : 2)
                if hasTags { ChatFolderTagsStrip(tags: folderTags) }
            }
        } else if header {
            VStack(alignment: .leading, spacing: 2) {
                if !hasTags {
                    Text(item.summaryText1)
                        .foregroundStyle(isDraft ? theme.chatList.draftText : theme.chatList.authorPrefixText)
                }
                ChatListPreviewLine(
                    prefix: hasTags ? "\(item.summaryText1): " : "",
                    text: previewText,
                    mediaPreview: inlineMedia,
                    lineLimit: 1,
                    lineSpacing: 0
                )
                .foregroundStyle(theme.chatList.previewText)
                if hasTags { ChatFolderTagsStrip(tags: folderTags) }
            }
            .font(DiguesTypography.chatListPreview)
            .lineLimit(1)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                ChatListPreviewLine(
                    text: previewText,
                    mediaPreview: inlineMedia,
                    lineLimit: hasTags ? 1 : 2,
                    lineSpacing: 2
                )
                .foregroundStyle(theme.chatList.previewText)
                .font(DiguesTypography.chatListPreview)
                if hasTags { ChatFolderTagsStrip(tags: folderTags) }
            }
        }
    }
}

/// Preview text with an optional leading miniature media thumbnail (18pt square at default size, 2pt radius, 5pt gap)
/// inline so multi-line captions wrap cleanly underneath the thumbnail.
private struct ChatListPreviewLine: View {
    var prefix: String = ""
    let text: String
    let mediaPreview: ChatListMediaPreview?
    let lineLimit: Int
    let lineSpacing: CGFloat
    @Environment(\.diguesTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var loaded: ChatListThumbnailCache.Entry?

    private var fontSize: CGFloat { DiguesTypography.scaled(15, for: dynamicTypeSize) }
    private var side: CGFloat { max(10, min(28, floor(fontSize * 18 / 15))) }

    var body: some View {
        Group {
            if let mediaPreview {
                let entry = ChatListThumbnailCache.entry(loaded, for: mediaPreview.file)
                let thumb = ChatListInlineThumb.image(
                    for: mediaPreview,
                    source: entry?.image,
                    side: side,
                    scale: displayScale,
                    isDark: theme.isDark,
                    placeholder: UIColor(theme.chatList.previewText).withAlphaComponent(0.12)
                )
                let capHeight = UIFont.systemFont(ofSize: fontSize).capHeight
                // Shift down by half the excess over cap height so the square sits centered in the line box.
                let baselineShift = -((side - capHeight) / 2)
                let thumbText = Text(Image(uiImage: thumb)).baselineOffset(baselineShift)
                Group {
                    if prefix.isEmpty {
                        Text("\(thumbText)\(text)")
                    } else {
                        Text("\(prefix)\(thumbText)\(text)")
                    }
                }
                .accessibilityLabel(accessibilityText(for: mediaPreview))
                .task(id: mediaPreview.file) {
                    guard ChatListThumbnailCache.cached(mediaPreview.file) == nil,
                        !ChatListThumbnailCache.hasFailed(mediaPreview.file)
                    else { return }
                    let result = await ChatListThumbnailCache.load(mediaPreview.file, isVideo: mediaPreview.isVideo)
                    guard !Task.isCancelled else { return }
                    loaded = result
                }
            } else {
                Text(prefix.isEmpty ? text : "\(prefix)\(text)")
            }
        }
        .lineSpacing(lineSpacing)
        .lineLimit(lineLimit)
    }

    private func accessibilityText(for media: ChatListMediaPreview) -> String {
        let base = prefix.isEmpty ? text : "\(prefix)\(text)"
        let kind = media.showsPlayIcon ? String(localized: "Video") : String(localized: "Photo")
        let lower = text.lowercased()
        if lower == kind.lowercased() || lower == String(localized: "GIF").lowercased()
            || lower.hasSuffix(": \(kind.lowercased())")
        {
            return base
        }
        return prefix.isEmpty ? "\(kind), \(text)" : "\(prefix)\(kind), \(text)"
    }
}

/// Renders and caches the square rounded-2pt chat list thumbnail with a 5pt trailing gap (and optional video play
/// icon) as a single `UIImage` for inline `Text` embedding.
@MainActor
private enum ChatListInlineThumb {
    private static let trailingGap: CGFloat = 5
    private static let cornerRadius: CGFloat = 2
    // shortcut: core blob paths are content-addressed, so keying by path doesn't need mtime invalidation.
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 256
        return cache
    }()

    static func image(
        for preview: ChatListMediaPreview, source: CGImage?, side: CGFloat, scale: CGFloat, isDark: Bool,
        placeholder: UIColor
    ) -> UIImage {
        let pixelScale = max(1, scale)
        let key: NSString
        if source != nil {
            key = "\(preview.file)|\(Int(side))|\(preview.showsPlayIcon ? 1 : 0)|\(Int(pixelScale))" as NSString
        } else {
            key = "placeholder|\(Int(side))|\(preview.showsPlayIcon ? 1 : 0)|\(Int(pixelScale))|\(isDark ? 1 : 0)" as NSString
        }
        if let hit = cache.object(forKey: key) { return hit }
        let rendered = render(
            source: source, showsPlayIcon: preview.showsPlayIcon, side: side, scale: pixelScale, placeholder: placeholder)
        cache.setObject(rendered, forKey: key)
        return rendered
    }

    private static func render(
        source: CGImage?, showsPlayIcon: Bool, side: CGFloat, scale: CGFloat, placeholder: UIColor
    ) -> UIImage {
        let totalSize = CGSize(width: side + trailingGap, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: totalSize, format: format).image { context in
            let square = CGRect(x: 0, y: 0, width: side, height: side)
            let clipPath = UIBezierPath(roundedRect: square, cornerRadius: cornerRadius)
            context.cgContext.saveGState()
            clipPath.addClip()
            if let source, source.width > 0, source.height > 0 {
                let imageWidth = CGFloat(source.width)
                let imageHeight = CGFloat(source.height)
                let fillScale = max(side / imageWidth, side / imageHeight)
                let drawWidth = imageWidth * fillScale
                let drawHeight = imageHeight * fillScale
                let drawRect = CGRect(
                    x: (side - drawWidth) / 2, y: (side - drawHeight) / 2, width: drawWidth, height: drawHeight)
                UIImage(cgImage: source).draw(in: drawRect)
            } else {
                placeholder.setFill()
                context.fill(square, blendMode: .normal)
            }
            if showsPlayIcon {
                // Subtle dark scrim so the white play triangle reads cleanly on bright video frames.
                UIColor.black.withAlphaComponent(0.24).setFill()
                context.fill(square, blendMode: .normal)
                let symbolSize = max(7, round(side * 0.44))
                let config = UIImage.SymbolConfiguration(pointSize: symbolSize, weight: .bold)
                if let play = UIImage(systemName: "play.fill", withConfiguration: config)?
                    .withTintColor(.white, renderingMode: .alwaysOriginal)
                {
                    let iconSize = play.size
                    let iconRect = CGRect(
                        x: (side - iconSize.width) / 2 + 0.5,
                        y: (side - iconSize.height) / 2,
                        width: iconSize.width,
                        height: iconSize.height
                    )
                    play.draw(in: iconRect)
                }
            }
            context.cgContext.restoreGState()
        }
        .withRenderingMode(.alwaysOriginal)
    }
}

/// Up to three colored uppercase folder tag pills plus a `+N` overflow badge on a chat list row.
private struct ChatFolderTagsStrip: View {
    let tags: [ChatFolder]
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let visible = Array(tags.prefix(3))
        let overflow = max(0, tags.count - visible.count)
        HStack(spacing: 5) {
            ForEach(visible) { folder in
                if let color = folder.color {
                    Text(folder.title.uppercased())
                        .font(DiguesFont(size: 11, weight: .semibold))
                        .foregroundStyle(color.color(isDark: theme.isDark))
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(
                            color.tagBackground(isDark: theme.isDark),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                }
            }
            if overflow > 0 {
                Text("+\(overflow)")
                    .font(DiguesFont(size: 11, weight: .semibold))
                    .foregroundStyle(theme.chatList.timestampText)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(
                        theme.chatList.timestampText.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
            }
        }
    }
}

struct ChatListAvatar: View {
    let item: ChatListItem
    var size = DiguesMetrics.ChatList.avatarSize

    var body: some View {
        if item.isDeviceTalk {
            AvatarView(style: .deviceMessages, size: size)
        } else if item.isSelfTalk {
            AvatarView(style: .savedMessages, size: size)
        } else {
            AvatarView(
                id: item.id, name: item.name, coreColor: item.avatarContactColor,
                image: item.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }, size: size)
        }
    }
}

/// Shows `title` in the size of the largest of `titles`, so swapping them never resizes the control.
struct StableTitle: View {
    let title: String
    let titles: [String]

    init(_ title: String, among titles: [String]) {
        self.title = title
        self.titles = titles
    }

    var body: some View {
        ZStack {
            ForEach(titles, id: \.self) { Text($0).hidden() }
            Text(title)
        }
    }
}

/// "Archived Chats" row: archive avatar, names of the newest archived chats, muted-style unread counter.
struct ArchivedChatsRow: View {
    let unread: Int
    let names: [String]
    /// A hidden archive (shown by pulling down) gets the grey avatar; a pinned one the blue.
    var isHidden = false
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ChatListRowLayout(
            avatar: {
                AvatarView(style: .archived(isActive: !isHidden), size: DiguesMetrics.ChatList.avatarSize)
            },
            title: {
                Text("Archived Chats")
                    .font(DiguesTypography.chatListTitle)
                    .foregroundStyle(theme.chatList.titleText)
                    .lineLimit(1)
            }, accessory: { EmptyView() },
            preview: {
                Text(names.joined(separator: ", "))
                    .font(DiguesTypography.chatListPreview)
                    .foregroundStyle(theme.chatList.previewText)
                    .lineLimit(2)
            },
            badge: {
                if unread > 0 { UnreadBadgeView(count: unread, isMuted: true) }
            })
    }
}

/// ChatListItem geometry: 76pt row, 60pt avatar at 16pt, text column at 86pt, 8pt top inset, 16pt trailing.
struct ChatListRowLayout<Avatar: View, Title: View, Accessory: View, Preview: View, Badge: View>: View {
    @ViewBuilder let avatar: Avatar
    @ViewBuilder let title: Title
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let preview: Preview
    @ViewBuilder let badge: Badge

    private typealias M = DiguesMetrics.ChatList

    var body: some View {
        // Measured on the reference build (iPhone 17 Pro): text column at 86pt, 20pt preview lines.
        HStack(alignment: .center, spacing: 10) {
            avatar
                .frame(width: M.avatarSize, height: M.avatarSize)
                .padding(.leading, M.avatarLeadingInset)
            VStack(alignment: .leading, spacing: 1 + 1.0 / 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    title
                    Spacer(minLength: 4)
                    // The date sits a third of a point above the title's baseline.
                    accessory.alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 1.0 / 3 }
                }
                HStack(alignment: .bottom, spacing: M.trailingFirstBadgeGap) {
                    // Two preview lines always, so the pin and the counter sit in the same slot on one-line rows.
                    ZStack(alignment: .topLeading) {
                        Text(verbatim: " \n ").font(DiguesTypography.chatListPreview).lineSpacing(2).hidden()
                        preview
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    // The badge and the pin end 17pt above the bottom of a 76pt row.
                    badge.padding(.bottom, 7 + 2.0 / 3)
                }
            }
            .padding(.trailing, M.trailingInset)
            .padding(.top, M.topContentInset)
            // Larger text sizes grow the row past 76pt; the default size never reaches the bottom inset.
            .padding(.bottom, M.topContentInset)
            .frame(minHeight: M.rowHeight, alignment: .top)
        }
        .frame(minHeight: M.rowHeight)
        // Row text swaps instantly; only row moves and the badge animate.
        .contentTransition(.identity)
        .contentShape(Rectangle())
    }
}

/// Above the tab bar while offline mode is on, so the pause isn't forgotten and ends with one tap.
struct SyncPausedBar: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "airplane")
            Text("Offline Mode")
            Spacer(minLength: 8)
            Button("Go Online") { SyncPause.shared.isOn = false }
                .font(DiguesTypography.navButton)
                .foregroundStyle(theme.accent)
        }
        .font(DiguesTypography.listRowDetail)
        .foregroundStyle(theme.list.secondaryText)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: 44)
        .diguesGlassPill(.panel)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
