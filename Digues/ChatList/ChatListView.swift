import Chatmail
import SwiftUI

enum ChatListRoute {
    case chat(Int)
    case search(ChatListItem, messageId: Int?)
    case contact(PeerContact)
    case address(String)
    case archive
}

/// Shared swipe actions and long-press context menu builders used by both `ModernHomeViewController` and `ArchivedChatsView`.
@MainActor
enum ChatListRowMenuBuilder {
    static func leadingSwipes(
        for item: ChatListItem,
        store: ChatListStore,
        theme: DiguesTheme
    ) -> [RowSwipeAction] {
        let unread = item.freshMessageCounter > 0
        return [
            RowSwipeAction(
                title: unread ? String(localized: "Read") : String(localized: "Unread"),
                systemImage: unread ? "checkmark.message.fill" : "message.badge.fill",
                tint: theme.chatList.swipeUnread
            ) { [store] in store.toggleRead(item) },
            RowSwipeAction(
                title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                systemImage: item.isPinned ? "pin.slash.fill" : "pin.fill",
                tint: theme.chatList.swipePin
            ) { [store] in store.setPinned(item, !item.isPinned) },
        ]
    }

    static func trailingSwipes(
        for item: ChatListItem,
        store: ChatListStore,
        theme: DiguesTheme,
        onDelete: @escaping @MainActor (Int) -> Void
    ) -> [RowSwipeAction] {
        let isArchived = item.isArchived
        return [
            RowSwipeAction(
                title: isArchived ? String(localized: "Unarchive") : String(localized: "Archive"),
                systemImage: isArchived ? "tray.and.arrow.up.fill" : "archivebox.fill",
                tint: theme.chatList.swipeArchive
            ) { [store] in store.setArchived(item.id, !isArchived) },
            RowSwipeAction(
                title: String(localized: "Delete"),
                systemImage: "trash.fill",
                tint: theme.chatList.swipeDelete,
                isDestructive: true
            ) {
                onDelete(item.id)
            },
            RowSwipeAction(
                title: item.isMuted ? String(localized: "Unmute") : String(localized: "Mute"),
                systemImage: item.isMuted ? "bell.fill" : "bell.slash.fill",
                tint: theme.chatList.swipeMute
            ) { [store] in store.setMuted(item, !item.isMuted) },
        ]
    }

    static func contextMenu(
        for item: ChatListItem,
        store: ChatListStore,
        session: CoreSession,
        model: AppModel,
        appearance: AppearanceStore? = nil,
        folderStore: ChatFolderStore? = nil,
        activeTab: ChatFolderTabId = .allChats,
        selectAction: UIAction? = nil,
        onBlock: @escaping @MainActor (ChatListItem) -> Void,
        onDelete: @escaping @MainActor (Int) -> Void,
        onCommit: @escaping @MainActor () -> Void
    ) -> RowContextMenu {
        let unread = item.freshMessageCounter > 0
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
                    ) { [folderStore] _ in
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
                            children: folderActions)
                    ]
            case .folder(let folderId):
                folderElements = [
                    UIAction(
                        title: String(localized: "Remove from Folder"),
                        image: UIImage(systemName: "folder.badge.minus")
                    ) { [folderStore] _ in
                        folderStore.removeChat(item, from: folderId)
                    }
                ]
            }
        } else {
            folderElements = []
        }

        let requestElements: [UIMenuElement] =
            item.isContactRequest
            ? [
                UIAction(title: String(localized: "Accept"), image: UIImage(systemName: "checkmark.bubble")) { [store] _ in
                    DiguesHaptics.success()
                    store.acceptContactRequest(item.id)
                },
                UIAction(
                    title: String(localized: "Block"),
                    image: UIImage(systemName: "hand.raised"),
                    attributes: .destructive
                ) { _ in
                    onBlock(item)
                },
            ] : []

        let leadingElements: [UIMenuElement] = selectAction.map { [$0] } ?? []

        return RowContextMenu(
            menu: { [store, model] in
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
                            UIAction(title: String(localized: "Mute for 1 Hour"), image: UIImage(systemName: "clock")) { _ in
                                store.setMuted(item, seconds: 3600)
                            },
                            UIAction(title: String(localized: "Mute for 8 Hours"), image: UIImage(systemName: "moon")) { _ in
                                store.setMuted(item, seconds: 8 * 3600)
                            },
                            UIAction(title: String(localized: "Mute for 2 Days"), image: UIImage(systemName: "calendar")) { _ in
                                store.setMuted(item, seconds: 2 * 86400)
                            },
                            UIAction(title: String(localized: "Mute Forever"), image: UIImage(systemName: "bell.slash")) { _ in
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

                let isLocked = ChatLockPreferences.isLocked(accountId: store.accountId, chatId: item.id)
                let lockMenu: [UIMenuElement] =
                    !item.isDeviceTalk
                    ? [
                        UIAction(
                            title: isLocked ? String(localized: "Unlock Chat") : String(localized: "Lock Chat"),
                            image: UIImage(systemName: isLocked ? "lock.open" : "lock")
                        ) { _ in
                            let targetLocked = !isLocked
                            let accountId = store.accountId
                            let chatId = item.id
                            Task {
                                if await model.setChatLocked(targetLocked, accountId: accountId, chatId: chatId) {
                                    DiguesHaptics.tap()
                                }
                            }
                        }
                    ] : []

                let isArchived = item.isArchived
                return UIMenu(
                    children: leadingElements + folderElements + requestElements + [
                        UIAction(
                            title: unread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread"),
                            image: UIImage(systemName: unread ? "checkmark.message" : "message.badge")
                        ) { _ in store.toggleRead(item) },
                        UIAction(
                            title: item.isPinned ? String(localized: "Unpin") : String(localized: "Pin"),
                            image: UIImage(systemName: item.isPinned ? "pin.slash" : "pin")
                        ) { _ in store.setPinned(item, !item.isPinned) },
                    ] + notificationMenu + lockMenu + [
                        UIAction(
                            title: isArchived ? String(localized: "Unarchive") : String(localized: "Archive"),
                            image: UIImage(systemName: isArchived ? "tray.and.arrow.up" : "archivebox")
                        ) { _ in
                            store.setArchived(item.id, !isArchived)
                        },
                        UIAction(
                            title: String(localized: "Delete"),
                            image: UIImage(systemName: "trash"),
                            attributes: .destructive
                        ) { _ in
                            onDelete(item.id)
                        },
                    ])
            },
            preview: { [session, store, model, appearance] environment, onReady in
                if ChatLockPreferences.isLocked(accountId: store.accountId, chatId: item.id) {
                    let card = LockedChatPreviewCard(item: item)
                    let controller: UIViewController =
                        if let appearance {
                            UIHostingController(rootView: card.appEnvironment(model, appearance: appearance))
                        } else {
                            UIHostingController(rootView: card.environment(\.self, environment))
                        }
                    controller.view.backgroundColor = .clear
                    onReady()
                    return controller
                }
                let card = ChatPreviewCard(
                    session: session, accountId: store.accountId, chatId: item.id, title: item.displayName, onReady: onReady)
                let controller: UIViewController =
                    if let appearance {
                        UIHostingController(rootView: card.appEnvironment(model, appearance: appearance))
                    } else {
                        UIHostingController(rootView: card.environment(\.self, environment))
                    }
                controller.view.backgroundColor = .clear
                return controller
            },
            waitsForReady: !ChatLockPreferences.isLocked(accountId: store.accountId, chatId: item.id),
            preferredPreviewHeight: ChatLockPreferences.isLocked(accountId: store.accountId, chatId: item.id)
                ? LockedChatPreviewCard.preferredHeight : nil,
            commit: onCommit
        )
    }
}

/// The chat list used by Archived Chats: rows, swipe actions, long-press preview and menu.
struct ChatListContent: View {
    let store: ChatListStore
    let session: CoreSession
    @Binding var selection: Set<String>
    @Binding var pendingDelete: [Int]
    let open: (ChatListRoute, (@MainActor () -> Void)?) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.editMode) private var editMode
    @Environment(\.diguesTheme) private var theme
    @State private var pendingBlock: ChatListItem?
    @AppStorage(ChatLockPreferences.lockedChatsKey, store: ChatLockPreferences.store) private var lockedChats = ""
    @AppStorage(NotificationPreferences.silentChatsKey, store: NotificationPreferences.store) private var silentChats = ""

    var body: some View {
        ChatListCollection(
            rows: store.rows,
            showsSearchBand: false,
            archiveHidden: false,
            isEditing: editMode?.wrappedValue.isEditing == true,
            tagsProvider: { _ in [] },
            mediaPreviewProvider: { store.mediaPreview(for: $0.id) },
            swipeResetToken: 0,
            silentRevision: "\(silentChats)|\(lockedChats)".hashValue,
            selection: $selection,
            actions: rowActions()
        )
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
            } else if store.isLoaded, store.rows.isEmpty {
                ContentUnavailableView("No archived chats", systemImage: "archivebox")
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
                DiguesHaptics.warning()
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

    private func rowActions() -> ChatListRowActions {
        let store = store
        let session = session
        let model = model
        let theme = theme
        let open = open
        let pendingDelete = $pendingDelete
        let pendingBlock = $pendingBlock
        return ChatListRowActions(
            accountId: store.accountId,
            selfName: nil,
            open: { row, clearSelection in
                if case .chat(let item) = row {
                    open(.chat(item.id), clearSelection)
                }
            },
            leading: { row in
                row.chat.map { ChatListRowMenuBuilder.leadingSwipes(for: $0, store: store, theme: theme) } ?? []
            },
            trailing: { row in
                row.chat.map {
                    ChatListRowMenuBuilder.trailingSwipes(for: $0, store: store, theme: theme) {
                        pendingDelete.wrappedValue = [$0]
                    }
                } ?? []
            },
            menu: { row in
                row.chat.map { item in
                    ChatListRowMenuBuilder.contextMenu(
                        for: item,
                        store: store,
                        session: session,
                        model: model,
                        onBlock: { pendingBlock.wrappedValue = $0 },
                        onDelete: { pendingDelete.wrappedValue = [$0] },
                        onCommit: { open(.chat(item.id), nil) }
                    )
                }
            },
            reorderPinned: { store.reorderPinned($0) }
        )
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
    var accountId: Int? = nil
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
            ForEach(items, id: \.id) { ChatListRow(item: $0, accountId: accountId, mediaPreview: mediaPreviews[$0.id]) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.chatList.background)
    }
}

/// Long-press peek for a locked chat: shows no messages, only the chat identity and lock notice.
struct LockedChatPreviewCard: View {
    let item: ChatListItem
    @Environment(\.diguesTheme) private var theme

    static let preferredHeight: CGFloat = 220

    var body: some View {
        VStack(spacing: 12) {
            ChatListAvatar(item: item)
            Text(item.displayName)
                .font(DiguesTypography.navTitle)
                .foregroundStyle(theme.chatList.titleText)
                .lineLimit(1)
            VStack(spacing: 4) {
                Label("Locked chat", systemImage: "lock.fill")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.chatList.titleText)
                Text("Unlock with Face ID or passcode to open")
                    .font(DiguesTypography.listRowDetail)
                    .foregroundStyle(theme.chatList.previewText)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.chatList.background)
    }
}

struct ArchivedChatsView: View {
    let session: CoreSession
    let store: ChatListStore
    @Environment(\.tabRouter) private var router
    @Environment(AppModel.self) private var model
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
        .onChange(of: model.ioStarts) { store.reload() }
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
    @AppStorage(ChatLockPreferences.lockedChatsKey, store: ChatLockPreferences.store) private var lockedChats = ""
    let item: ChatListItem
    var accountId: Int? = nil
    var selfName: String? = nil
    var folderTags: [ChatFolder] = []
    var mediaPreview: ChatListMediaPreview? = nil
    @Environment(\.diguesTheme) private var theme

    private var isLocked: Bool {
        guard let accountId else { return false }
        return ChatLockPreferences.lockedChatKeys(from: lockedChats)
            .contains(ChatLockPreferences.chatKey(accountId: accountId, chatId: item.id))
    }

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
                    if !isLocked, let status = MessageDeliveryStatus(coreState: item.summaryStatus),
                        !item.isSelfTalk || status == .sending
                    {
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
        let hasTags = !folderTags.isEmpty
        if isLocked {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12, weight: .medium))
                        .accessibilityHidden(true)
                    Text("Locked chat")
                }
                .font(DiguesTypography.chatListPreview)
                .foregroundStyle(theme.chatList.previewText)
                .lineLimit(1)
                if hasTags { ChatFolderTagsStrip(tags: folderTags) }
            }
        } else {
            // Core puts its translated "Draft" (or the group sender) in summaryText1, so the state tells a draft apart.
            let isDraft = item.summaryStatus == 19  // DC_STATE_OUT_DRAFT
            // Core's prefix is "Me" for our own messages and empty for the peer's in a 1:1 chat.
            let isOutgoing = (20...28).contains(item.summaryStatus)  // DC_STATE_OUT_*
            let name = isOutgoing ? selfName ?? item.summaryText1 : item.summaryText1.isEmpty ? item.name : item.summaryText1
            let action = isDraft ? nil : MessageMarkup.actionPreview(item.summaryText2, by: name)
            // A draft, or a group's sender, gets a line of its own above a one-line message; a 1:1 chat shows the text bare.
            let header =
                action == nil && !item.summaryText1.isEmpty && (isDraft || item.chatType == "Group")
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
                let capHeight = DiguesSystemFont.uiFont(size: fontSize).capHeight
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
