import Chatmail
import SwiftUI

enum ChatListRoute: Hashable {
    case chat(Int)
    case archive
}

struct ChatListView: View {
    let session: CoreSession
    @Bindable var store: ChatListStore
    @Environment(AppModel.self) private var model
    @State private var path: [ChatListRoute] = []
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    @State private var showsNewMessage = false
    @State private var searchActive = false
    @State private var pendingDelete: [Int] = []
    /// The chat loading before its push; another tap meanwhile is ignored.
    @State private var opening: Int?
    @Environment(\.diguesTheme) private var theme

    private var isEditing: Bool { editMode.isEditing }

    var body: some View {
        NavigationStack(path: $path) {
            ChatListContent(store: store, session: session, selection: $selection, pendingDelete: $pendingDelete,
                            searchActive: $searchActive) { open($0) }
            .environment(\.editMode, $editMode)
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .background { NavigationBarPassthrough(isActive: searchActive) }
            // The tab bar is part of this root screen so it leaves and returns with it (see `rootTabBar()`);
            // in edit mode it swaps for the Read All / Archive / Delete bar, and searching hides it.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                ZStack(alignment: .bottom) {
                    if isEditing {
                        editBar.transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if !searchActive {
                        RootTabBarSlot().transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .navigationDestination(for: ChatListRoute.self) { route in
                switch route {
                case .chat(let chatId):
                    ChatScreen(session: session, accountId: store.accountId, chatId: chatId,
                               seed: store.rows.lazy.compactMap(\.chat).first { $0.id == chatId })
                        .id(chatId) // a link replacing the open chat must not reuse its stores
                case .archive:
                    ArchivedChatsView(session: session, accountId: store.accountId) { open($0) }
                }
            }
        }
        // The first frame shows the loaded rows, not the bars over an empty list that fills a few frames later.
        .opacity(store.isLoaded || store.error != nil ? 1 : 0)
        .sheet(isPresented: $showsNewMessage) {
            NewMessageView(session: session, accountId: store.accountId) { chatId in
                showsNewMessage = false
                open(.chat(chatId))
            }
        }
        .onChange(of: path) { if !path.isEmpty, isEditing { setEditing(false) } }
        // A link or scanned invite opened a chat (AppModel.openChat checked it exists in this profile).
        .task(id: model.chatToOpen) {
            guard let chat = model.chatToOpen else { return }
            model.chatToOpen = nil
            showsNewMessage = false
            path = [.chat(chat)]
        }
    }

    /// Searching empties the bar (the field moves up into it) instead of hiding it: hiding the bar changes the list's
    /// safe area without animation and the rows jump. The items draw their own glass so they leave without an empty
    /// capsule fading behind.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text("Chats")
                .font(DiguesTypography.navTitle)
                .opacity(searchActive ? 0 : 1)
                .animation(.easeOut(duration: searchActive ? 0.14 : 0.3), value: searchActive)
                .accessibilityHidden(searchActive)
        }
        if !searchActive {
            ToolbarItem(placement: .topBarLeading) {
                Button { setEditing(!isEditing) } label: {
                    Text(isEditing ? "Done" : "Edit")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                        .fixedSize()
                        .padding(.horizontal, 15)
                        .frame(height: 44)
                        .diguesGlassPill(.panel, interactive: true)
                }
                .buttonStyle(.plain)
                .disabled(store.rows.isEmpty && !isEditing)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if !isEditing, !searchActive {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsNewMessage = true } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .diguesGlassCircle(.tinted(theme.accent), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New Message")
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    /// A chat is pushed once it has loaded (the tap waits at most 150 ms), so it arrives complete.
    private func open(_ route: ChatListRoute) {
        guard case .chat(let chatId) = route else { path.append(route); return }
        guard opening == nil else { return }
        opening = chatId
        Task {
            await ChatPreload.load(session.client, accountId: store.accountId, chatId: chatId)
            opening = nil
            path.append(route)
        }
    }

    private func setEditing(_ editing: Bool) {
        withAnimation(DiguesMotion.standardSpring) {
            editMode = editing ? .active : .inactive
            if !editing { selection = [] }
        }
    }

    private var selectedChatIds: [Int] {
        store.rows.compactMap { row in row.chat.flatMap { selection.contains(row.id) ? $0.id : nil } }
    }

    /// Edit toolbar: three separate glass capsules where the tab bar was.
    private var editBar: some View {
        HStack {
            Button(selection.isEmpty ? "Read All" : "Read") {
                if selection.isEmpty { store.markAllRead() } else { store.markRead(selectedChatIds) }
                setEditing(false)
            }
            .disabled(!selection.isEmpty && !store.rows.contains { selection.contains($0.id) && ($0.chat?.freshMessageCounter ?? 0) > 0 })
            Spacer()
            Button("Archive") {
                for id in selectedChatIds { store.setArchived(id, true) }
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
        .padding(.bottom, RootTabBar.bottomOverlap)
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
    let open: (ChatListRoute) -> Void
    @Environment(\.editMode) private var editMode
    @Environment(\.diguesTheme) private var theme
    /// Distance scrolled from the top of the content (0 at rest, negative while pulled down).
    @State private var scrollOffset: CGFloat = 0
    /// The list's top safe area (status bar + navigation bar), to pin the active field under the status bar.
    @State private var safeTop: CGFloat = 0

    private static let searchBandID = "search-band"

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                    scrollOffset = offset
                }
                .onScrollPhaseChange { _, phase in
                    guard phase == .idle, searchActive?.wrappedValue == false,
                          let reveal = SearchPillScroll.snapTarget(offset: scrollOffset),
                          let target = reveal ? Self.searchBandID : store.rows.first?.id else { return }
                    withAnimation(DiguesMotion.standardSpring) { proxy.scrollTo(target, anchor: .top) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeTop = $0 }
                // Activating removes the band row so the rows slide up under the field; from a scrolled list, go to the top.
                .onChange(of: searchActive?.wrappedValue) { _, active in
                    if active == true, scrollOffset > 0, let first = store.rows.first?.id {
                        withAnimation(DiguesMotion.standardSpring) { proxy.scrollTo(first, anchor: .top) }
                    }
                }
                .overlay(alignment: .top) {
                    if let searchActive { searchBand(searchActive) }
                }
        }
    }

    private func searchBand(_ active: Binding<Bool>) -> some View {
        @Bindable var store = store
        let layout = SearchPillScroll.layout(offset: active.wrappedValue ? 0 : scrollOffset)
        return SearchPill(query: $store.query, isActive: active, visibleHeight: layout.height,
                          isEnabled: editMode?.wrappedValue.isEditing != true)
            .offset(y: active.wrappedValue ? activeTop : layout.top)
            .allowsHitTesting(layout.height > 0)
    }

    /// The active field sits 8pt under the status bar, inside the emptied navigation bar.
    private var activeTop: CGFloat {
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        let statusBar = window?.safeAreaInsets.top ?? 0
        return statusBar + SearchPill.activeTopInset - safeTop
    }

    private var list: some View {
        let rows = store.rows
        return List(selection: $selection) {
            if let searchActive, !searchActive.wrappedValue {
                Color.clear
                    .frame(height: SearchPill.bandHeight)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(theme.chatList.background)
                    .selectionDisabled()
                    .accessibilityHidden(true)
                    .id(Self.searchBandID)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let fullWidthSeparator = Self.fullWidthSeparator(rows: rows, index: index)
                Group {
                    switch row {
                    case .chat(let item): chatRow(item)
                    case .archive(let unread, let names): archiveRow(unread: unread, names: names)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(index == 0 ? .hidden : .automatic, edges: .top)
                .listRowSeparatorTint(theme.list.separator)
                .alignmentGuide(.listRowSeparatorLeading) { _ in
                    fullWidthSeparator ? 0 : DiguesMetrics.ChatList.separatorLeadingInset
                }
                .alignmentGuide(.listRowSeparatorTrailing) { d in
                    fullWidthSeparator ? d.width : d.width - DiguesMetrics.ChatList.separatorTrailingInset
                }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .scrollContentBackground(.hidden)
        .background(theme.chatList.background)
        .overlay {
            if store.isLoaded, rows.isEmpty {
                if store.query.isEmpty {
                    ContentUnavailableView(store.archived ? "No archived chats" : "No chats yet",
                                           systemImage: store.archived ? "archivebox" : "bubble.left.and.bubble.right")
                } else {
                    ContentUnavailableView.search(text: store.query)
                }
            }
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { !pendingDelete.isEmpty },
                                                               set: { if !$0 { pendingDelete = [] } }),
                            titleVisibility: .visible) {
            Button(pendingDelete.count > 1 ? "Delete \(pendingDelete.count) Chats" : "Delete Chat", role: .destructive) {
                for id in pendingDelete { store.delete(id) }
                selection = []
                pendingDelete = []
            }
        } message: {
            Text(pendingDelete.count > 1
                 ? "These chats and their messages will be deleted from this device, your other devices and the server. This can't be undone."
                 : "The chat and its messages will be deleted from this device, your other devices and the server. This can't be undone.")
        }
    }

    private var deleteTitle: String {
        if pendingDelete.count == 1, let chat = store.rows.lazy.compactMap(\.chat).first(where: { $0.id == pendingDelete[0] }) {
            return "Delete the chat with \(chat.name)?"
        }
        return "Delete \(pendingDelete.count) chats?"
    }

    /// Full-width separators go under the Archived Chats row, the last pinned chat and the last row.
    static func fullWidthSeparator(rows: [ChatListStore.Row], index: Int) -> Bool {
        guard index + 1 < rows.count else { return true }
        switch rows[index] {
        case .archive: return true
        case .chat(let item): return item.isPinned && rows[index + 1].chat?.isPinned != true
        }
    }

    private func chatRow(_ item: ChatListItem) -> some View {
        let unread = item.freshMessageCounter > 0
        return Button { open(.chat(item.id)) } label: { ChatListRow(item: item) }
            .listRowBackground(item.isPinned ? theme.chatList.pinnedBackground : theme.chatList.background)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { store.toggleRead(item) } label: {
                    Label(unread ? "Read" : "Unread", systemImage: unread ? "checkmark.message.fill" : "message.badge.fill")
                }
                .tint(theme.chatList.swipeUnread)
                Button { store.setPinned(item, !item.isPinned) } label: {
                    Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash.fill" : "pin.fill")
                }
                .tint(theme.chatList.swipePin)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button { store.setArchived(item.id, !store.archived) } label: {
                    Label(store.archived ? "Unarchive" : "Archive",
                          systemImage: store.archived ? "archivebox.circle.fill" : "archivebox.fill")
                }
                .tint(theme.chatList.swipeArchive)
                Button { pendingDelete = [item.id] } label: { Label("Delete", systemImage: "trash.fill") }
                    .tint(theme.chatList.swipeDelete)
                Button { store.setMuted(item, !item.isMuted) } label: {
                    Label(item.isMuted ? "Unmute" : "Mute", systemImage: item.isMuted ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }
                .tint(theme.chatList.swipeMute)
            }
            .background { rowMenu(item) }
    }

    /// Long-press: the chat's latest messages over a menu; tapping the preview opens the chat.
    private func rowMenu(_ item: ChatListItem) -> RowContextMenu {
        let unread = item.freshMessageCounter > 0
        let store = store, session = session, open = open, pendingDelete = $pendingDelete
        return RowContextMenu(isEnabled: editMode?.wrappedValue.isEditing != true, menu: {
            UIMenu(children: [
                UIAction(title: unread ? "Mark as Read" : "Mark as Unread",
                         image: UIImage(systemName: unread ? "checkmark.message" : "message.badge")) { _ in store.toggleRead(item) },
                UIAction(title: item.isPinned ? "Unpin" : "Pin",
                         image: UIImage(systemName: item.isPinned ? "pin.slash" : "pin")) { _ in store.setPinned(item, !item.isPinned) },
                UIAction(title: item.isMuted ? "Unmute" : "Mute",
                         image: UIImage(systemName: item.isMuted ? "speaker.wave.2" : "speaker.slash")) { _ in store.setMuted(item, !item.isMuted) },
                UIAction(title: store.archived ? "Unarchive" : "Archive",
                         image: UIImage(systemName: "archivebox")) { _ in store.setArchived(item.id, !store.archived) },
                UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    pendingDelete.wrappedValue = [item.id]
                },
            ])
        }, preview: { environment in
            let card = ChatPreviewCard(session: session, accountId: store.accountId, chatId: item.id, title: item.name)
            let controller = UIHostingController(rootView: card.environment(\.self, environment))
            controller.preferredContentSize = ChatPreviewCard.size
            return controller
        }, commit: { open(.chat(item.id)) })
    }

    private func archiveRow(unread: Int, names: [String]) -> some View {
        Button { open(.archive) } label: { ArchivedChatsRow(unread: unread, names: names) }
            .listRowBackground(theme.chatList.background)
            .selectionDisabled()
            .contextMenu {
                Button("Mark All as Read", systemImage: "checkmark.message") { store.markArchiveRead() }
                    .disabled(unread == 0)
            }
    }
}

struct ArchivedChatsView: View {
    let session: CoreSession
    let open: (ChatListRoute) -> Void
    @State private var store: ChatListStore
    @State private var selection = Set<String>()
    @State private var pendingDelete: [Int] = []
    @State private var eventToken: UUID?

    init(session: CoreSession, accountId: Int, open: @escaping (ChatListRoute) -> Void) {
        self.session = session
        self.open = open
        _store = State(initialValue: ChatListStore(client: session.client, accountId: accountId, archived: true))
    }

    var body: some View {
        ChatListContent(store: store, session: session, selection: $selection, pendingDelete: $pendingDelete, open: open)
            .navigationTitle("Archived Chats")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if eventToken == nil { eventToken = session.events.register { [store] in store.handle($0) } }
                store.reload()
            }
            .onDisappear {
                if let eventToken { session.events.unregister(eventToken) }
                eventToken = nil
            }
    }
}

/// Long-press peek: the chat's newest messages over its wallpaper. Never marks them read (ChatStore stays invisible).
struct ChatPreviewCard: View {
    static let size = CGSize(width: 290, height: 410) // ~72% of the screen width
    let title: String
    @State private var store: ChatStore
    @Environment(AppearanceStore.self) private var appearance

    init(session: CoreSession, accountId: Int, chatId: Int, title: String) {
        self.title = title
        let store = ChatStore(client: session.client, accountId: accountId, chatId: chatId)
        // Load while the menu lifts the row, so the card's first frame already shows the messages.
        store.reload()
        _store = State(initialValue: store)
    }

    var body: some View {
        ChatHistoryView(items: HistoryItem.build(store.messages, isGroup: store.chat?.chatType == "Group"),
                        topInset: 56, bottomInset: 8, actions: ChatActions(), jumpTarget: .constant(nil))
            .background { ChatWallpaperView() }
            .overlay(alignment: .top) {
                Text(title)
                    .font(DiguesTypography.navTitle)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .diguesGlassPill(.panel)
                    .padding(.top, 8)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .diguesTheme(light: appearance.theme(isDark: false, chat: chat), dark: appearance.theme(isDark: true, chat: chat))
    }

    private var chat: String { AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId) }
}

struct ChatListRow: View {
    let item: ChatListItem
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ChatListRowLayout(avatar: { avatar }, title: {
            HStack(spacing: 4) {
                Text(item.name)
                    .font(DiguesTypography.chatListTitle)
                    .foregroundStyle(theme.chatList.titleText)
                    .lineLimit(1)
                if item.isDeviceTalk { VerifiedBadgeView(kind: .deviceSystem, size: 15) }
                if item.isMuted {
                    Image(systemName: "speaker.slash.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.chatList.mutedIcon)
                }
            }
        }, accessory: {
            HStack(spacing: 4) {
                if let status = MessageDeliveryStatus(coreState: item.summaryStatus) {
                    CheckmarksView(status: status, context: .chatList)
                }
                if let date = item.lastUpdatedDate {
                    Text(ChatListDate.format(date))
                        .font(DiguesTypography.chatListTimestamp)
                        .foregroundStyle(theme.chatList.timestampText)
                }
            }
        }, preview: { preview }, badge: {
            if item.freshMessageCounter > 0 {
                UnreadBadgeView(count: item.freshMessageCounter, isMuted: item.isMuted)
                    .transition(.scale.combined(with: .opacity))
            } else if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 13))
                    .rotationEffect(.degrees(45))
                    .foregroundStyle(theme.chatList.pinnedIcon)
            }
        })
        .animation(DiguesMotion.standardSpring, value: item.freshMessageCounter)
    }

    @ViewBuilder private var avatar: some View {
        let size = DiguesMetrics.ChatList.avatarSize
        if item.isDeviceTalk {
            AvatarView(style: .deviceMessages, size: size)
        } else if item.isSelfTalk {
            AvatarView(style: .savedMessages, size: size)
        } else {
            AvatarView(id: item.id, name: item.name, image: item.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }, size: size)
        }
    }

    private var preview: some View {
        // Core puts "Draft" (or the group sender) in summaryText1.
        let isDraft = item.summaryText1 == "Draft"
        let prefix = item.summaryText1.isEmpty ? "" : item.summaryText1 + ": "
        let prefixColor = isDraft ? theme.chatList.draftText : theme.chatList.authorPrefixText
        return Text("\(Text(prefix).foregroundStyle(prefixColor))\(Text(item.summaryText2).foregroundStyle(theme.chatList.previewText))")
            .font(DiguesTypography.chatListPreview)
            .lineSpacing(2)
            .lineLimit(2)
    }
}

/// "Archived Chats" row: archive avatar, names of the newest archived chats, muted-style unread counter.
struct ArchivedChatsRow: View {
    let unread: Int
    let names: [String]
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ChatListRowLayout(avatar: {
            AvatarView(style: .archived(isActive: unread > 0), size: DiguesMetrics.ChatList.avatarSize)
        }, title: {
            Text("Archived Chats")
                .font(DiguesTypography.chatListTitle)
                .foregroundStyle(theme.chatList.titleText)
                .lineLimit(1)
        }, accessory: { EmptyView() }, preview: {
            Text(names.joined(separator: ", "))
                .font(DiguesTypography.chatListPreview)
                .foregroundStyle(theme.chatList.previewText)
                .lineLimit(2)
        }, badge: {
            if unread > 0 { UnreadBadgeView(count: unread, isMuted: true) }
        })
    }
}

/// ChatListItem geometry: 76pt row, 60pt avatar at 16pt, text column at 84pt, 8pt top inset, 16pt trailing.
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
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    title
                    Spacer(minLength: 4)
                    accessory
                }
                HStack(alignment: .bottom, spacing: M.trailingFirstBadgeGap) {
                    preview.frame(maxWidth: .infinity, alignment: .topLeading)
                    badge.padding(.bottom, 2)
                }
            }
            .padding(.trailing, M.trailingInset)
            .padding(.top, M.topContentInset - 1)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(height: M.rowHeight)
        // Row text swaps instantly; only row moves and the badge animate.
        .contentTransition(.identity)
        .contentShape(Rectangle())
    }
}

enum ChatListDate {
    /// Time today, weekday within the last week, day/month this year, day/month/year before.
    static func format(_ date: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)) }
        let startOfToday = calendar.startOfDay(for: now)
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: startOfToday).day, days < 7, days > 0 {
            return formatter("EEE", calendar, locale).string(from: date)
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return formatter(sameYear ? "ddMM" : "ddMMyy", calendar, locale).string(from: date)
    }

    private static func formatter(_ template: String, _ calendar: Calendar, _ locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }
}

extension ChatListItem {
    var lastUpdatedDate: Date? { lastUpdated.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
}

extension MessageDeliveryStatus {
    /// Maps core message states (DC_STATE_OUT_*) to checkmarks. Incoming states map to nil.
    init?(coreState: Int) {
        switch coreState {
        case 20: self = .sending
        case 24: self = .failed
        case 26: self = .delivered
        case 28: self = .read
        default: return nil
        }
    }
}
