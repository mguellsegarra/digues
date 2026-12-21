import Chatmail
import SwiftUI

struct ChatListSearchResults: View {
    let search: ChatListSearch
    let home: ChatListStore
    /// When presented inside a bottom `UISearchTab`, keep the scope bar at the top so it never collides with the search field.
    var usesBottomSearchBar = false
    let open: (ChatListRoute) -> Void
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var progressRevision: Int?
    @State private var scroll = ScrollPosition()
    @Namespace private var scopeSelection

    private var matchedChats: [ChatListItem] {
        search.chats ?? home.rows.compactMap(\.chat).filter { $0.name.localizedStandardContains(search.term) }
    }

    var body: some View {
        GeometryReader { geometry in
            let fieldBottom =
                (UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 0)
                + SearchPill.activeTopInset + SearchPill.fieldHeight
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if search.term.isEmpty { suggestions } else { results }
                }
                .id(search.term.isEmpty)
            }
            .contentMargins(
                .top,
                usesBottomSearchBar ? 0 : max(0, fieldBottom + 10 - geometry.frame(in: .global).minY),
                for: .scrollContent
            )
            .scrollPosition($scroll)
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.always, axes: .vertical)
            .overlay { status.allowsHitTesting(false) }
            .safeAreaInset(edge: usesBottomSearchBar ? .top : .bottom, spacing: 0) {
                if usesBottomSearchBar { topScopeBar } else { scopeBar }
            }
        }
        .background { theme.chatList.background.ignoresSafeArea(.all, edges: usesBottomSearchBar ? .all : .bottom) }
        .onChange(of: search.scope) { scroll.scrollTo(edge: .top) }
        .onChange(of: search.term) { scroll.scrollTo(edge: .top) }
        .task(id: search.revision) {
            let revision = search.revision
            guard !search.term.isEmpty, !search.finished else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            if !search.finished, search.revision == revision { progressRevision = revision }
        }
        .task(id: search.revision) {
            guard !search.term.isEmpty, !search.finished else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            await search.load()
        }
    }

    @ViewBuilder private var suggestions: some View {
        if search.scope != .messages {
            let peers = home.searchSuggestions
            if !peers.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 0) {
                        ForEach(peers, id: \.suggestionID) { item in
                            Button {
                                open(.search(item, messageId: nil))
                            } label: {
                                VStack(spacing: 4) {
                                    ChatListAvatar(item: item, size: 60).accessibilityHidden(true)
                                    Text(item.displayName)
                                        .font(DiguesTypography.searchSuggestionName)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(theme.chatList.titleText)
                                .frame(width: 80)
                                .padding(.top, 10)
                                .frame(minHeight: 96, alignment: .top)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(minHeight: 96, alignment: .top)
            }
            let recent = search.recents(in: home)
            if !recent.isEmpty {
                header("Recent", canClear: true)
                ForEach(recent, id: \.recentID) { item in
                    chatRow(
                        item, subtitle: search.recentSubtitle(item), reserveSubtitle: !item.isSelfTalk,
                        showsSeparator: item.id != recent.last?.id)
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        let chats = matchedChats
        let newAddress = search.newAddress
        if search.scope != .messages, !chats.isEmpty || !search.contacts.isEmpty || newAddress != nil {
            header("Chats and Contacts")
            if let newAddress {
                Button {
                    open(.address(newAddress))
                } label: {
                    peerRow(
                        name: newAddress, subtitle: String(localized: "New chat"), unread: 0, isMuted: false,
                        showsSeparator: !chats.isEmpty || !search.contacts.isEmpty
                    ) {
                        AvatarView(id: 0, name: newAddress, size: 40)
                    }
                }
                .buttonStyle(.plain)
            }
            ForEach(chats, id: \.chatResultID) { item in
                chatRow(item, showsSeparator: item.id != chats.last?.id || !search.contacts.isEmpty)
            }
            ForEach(search.contacts, id: \.contactResultID) { contact in
                Button {
                    open(.contact(contact))
                } label: {
                    peerRow(
                        name: contact.displayName, subtitle: contact.isBot ? String(localized: "bot") : contact.address,
                        unread: 0, isMuted: false, showsSeparator: contact.id != search.contacts.last?.id
                    ) {
                        AvatarView(
                            id: contact.id, name: contact.displayName, coreColor: contact.color,
                            image: contact.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 160) },
                            size: 40)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        if showsMessages, !search.hits.isEmpty || !search.remaining.isEmpty {
            header("Messages")
            ForEach(search.hits, id: \.messageResultID) { hit in
                Button {
                    open(.search(hit.chat, messageId: hit.id))
                } label: {
                    messageRow(hit)
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottom) {
                    if hit.id != search.hits.last?.id { separator(leading: 86, trailing: 16) }
                }
            }
            if let failure = search.pageFailure {
                retryRow(failure, action: search.retryPage)
            } else if search.finished, let next = search.remaining.first {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .task(id: next) { await search.loadNextPage() }
            }
        }
        if let failure = search.failure { retryRow(failure, action: search.restart) }
    }

    // Wait for the peer section before inserting messages, so a slower contact lookup never pushes visible hits down.
    private var showsMessages: Bool {
        search.scope == .messages || (search.scope == .all && (search.chats != nil || search.finished))
    }

    @ViewBuilder private var status: some View {
        if search.term.isEmpty {
            if search.scope == .messages {
                ContentUnavailableView("Search messages", systemImage: "magnifyingglass")
            } else if home.isLoaded, search.recents(in: home).isEmpty, home.rows.isEmpty {
                ContentUnavailableView("No chats yet", systemImage: "bubble.left.and.bubble.right")
            }
        } else if search.failure == nil, search.pageFailure == nil {
            let hasPeers =
                search.scope != .messages && (!matchedChats.isEmpty || !search.contacts.isEmpty || search.newAddress != nil)
            if !hasPeers, !showsMessages || search.hits.isEmpty {
                if search.finished, !showsMessages || search.remaining.isEmpty {
                    ContentUnavailableView.search(text: search.term)
                } else if !search.finished, progressRevision == search.revision {
                    ProgressView().accessibilityLabel("Searching")
                }
            }
        }
    }

    private func header(_ title: LocalizedStringKey, canClear: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title).textCase(.uppercase).accessibilityAddTraits(.isHeader)
            Spacer()
            if canClear {
                Button("Clear", action: search.clearRecent)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Recent Searches")
            }
        }
        .font(DiguesTypography.listSectionHeader)
        .foregroundStyle(theme.list.secondaryText)
        .padding(.horizontal, 16)
        .frame(minHeight: 28)
    }

    private func chatRow(
        _ item: ChatListItem, subtitle: String? = nil, reserveSubtitle: Bool = false, showsSeparator: Bool
    ) -> some View {
        Button {
            open(.search(item, messageId: nil))
        } label: {
            peerRow(
                name: item.displayName, subtitle: subtitle, unread: item.freshMessageCounter, isMuted: item.isMuted,
                reserveSubtitle: reserveSubtitle, showsSeparator: showsSeparator
            ) { ChatListAvatar(item: item, size: 40) }
        }
        .buttonStyle(.plain)
    }

    private func peerRow(
        name: String, subtitle: String?, unread: Int, isMuted: Bool, reserveSubtitle: Bool = false, showsSeparator: Bool,
        @ViewBuilder avatar: () -> some View
    ) -> some View {
        HStack(spacing: 10) {
            avatar().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(DiguesTypography.contactName).foregroundStyle(theme.chatList.titleText).lineLimit(1)
                if reserveSubtitle || subtitle != nil {
                    Text(verbatim: subtitle ?? name).font(DiguesTypography.contactSubtitle)
                        .foregroundStyle(theme.list.secondaryText).lineLimit(1, reservesSpace: true)
                        .opacity(subtitle == nil ? 0 : 1)
                        .accessibilityHidden(subtitle == nil)
                }
            }
            .padding(.vertical, 4)
            Spacer(minLength: 0)
            if unread > 0 { UnreadBadgeView(count: unread, isMuted: isMuted) }
        }
        .padding(.leading, 15)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { if showsSeparator { separator(leading: 65) } }
    }

    private func separator(leading: CGFloat, trailing: CGFloat = 0) -> some View {
        Rectangle().fill(theme.list.separator).frame(height: 1 / max(displayScale, 1))
            .padding(.leading, leading).padding(.trailing, trailing).accessibilityHidden(true)
    }

    private func messageRow(_ hit: ChatListSearch.Hit) -> some View {
        let message = hit.message
        let shown =
            PastedLinkCleaner.cleanedReceived(message, enabled: UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey))
            ?? message.text
        let text =
            shown.isEmpty
            ? (message.stickerSummary() ?? message.fileName ?? message.kindName ?? String(localized: "Message")) : shown
        let snippet = MessageSearch.snippet(text, query: search.term)
        return ChatListRowLayout(
            avatar: { ChatListAvatar(item: hit.chat).accessibilityHidden(true) },
            title: {
                Text(hit.chat.displayName).font(DiguesTypography.chatListTitle).foregroundStyle(theme.chatList.titleText)
                    .lineLimit(1)
            },
            accessory: {
                HStack(spacing: 0) {
                    if message.isOutgoing, let status = MessageDeliveryStatus(coreState: message.state) {
                        CheckmarksView(status: status, context: .chatList)
                    }
                    Text(ChatListDate.format(message.date)).font(DiguesTypography.chatListTimestamp)
                        .foregroundStyle(theme.chatList.timestampText)
                }
            },
            preview: {
                VStack(alignment: .leading, spacing: 1) {
                    if hit.chat.isGroup {
                        Text(
                            message.isOutgoing
                                ? String(localized: "You") : message.overrideSenderName ?? message.sender.displayName
                        )
                        .foregroundStyle(theme.chatList.authorPrefixText).lineLimit(1)
                    }
                    Text(snippet).foregroundStyle(theme.chatList.previewText).lineLimit(hit.chat.isGroup ? 1 : 2)
                }
                .font(DiguesTypography.chatListPreview)
            }, badge: { EmptyView() })
    }

    private var topScopeBar: some View {
        scopeControl(selectedFill: theme.isDark ? Color.black.opacity(0.45) : Color.black.opacity(0.12))
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .background {
                LinearGradient(colors: [theme.chatList.background, .clear], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
    }

    private func scopeControl(selectedFill: Color) -> some View {
        HStack(spacing: 0) {
            ForEach(ChatListSearch.Scope.allCases, id: \.self) { scope in
                Button {
                    withAnimation(reduceMotion ? nil : DiguesMotion.standardSpring) { search.scope = scope }
                } label: {
                    Text(scope.title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .background {
                    if scope == search.scope {
                        Capsule()
                            .fill(selectedFill)
                            .matchedGeometryEffect(id: "scope", in: scopeSelection)
                    }
                }
                .accessibilityAddTraits(scope == search.scope ? .isSelected : [])
            }
        }
        .font(DiguesTypography.searchScope)
        .foregroundStyle(theme.chatList.titleText)
        .padding(3)
        .frame(height: 40)
        .diguesGlassPill(.panel, interactive: true)
    }

    private var scopeBar: some View {
        GeometryReader { area in
            let window = UIApplication.shared.activeWindow
            let bottom = area.frame(in: .global).maxY
            let safeBottom = window?.safeAreaInsets.bottom ?? 0
            let covered = max(0, (window?.bounds.maxY ?? bottom) - bottom - safeBottom)
            let keyboard = min(1, covered / 160)
            let margin = 32 - 20 * keyboard
            let gap = (28 - safeBottom) * (1 - keyboard) + 8 * keyboard
            scopeControl(selectedFill: theme.isDark ? Color.black.opacity(0.45) : Color.white.opacity(0.85))
                .padding(.horizontal, margin)
                .padding(.bottom, gap)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 54)
        .background {
            LinearGradient(colors: [.clear, theme.chatList.background], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }

    private func retryRow(_ failure: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            Text(failure).font(DiguesTypography.chatListPreview).foregroundStyle(theme.chatList.previewText)
            Button("Retry", action: action)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
    }
}

// Core uses independent integer ID spaces for chats, contacts and messages. A lazy row must also keep its role.
enum ChatListSearchRowID: Hashable {
    case suggestion(Int), recent(Int), chat(Int), contact(Int), message(Int)
}

extension ChatListItem {
    var suggestionID: ChatListSearchRowID { .suggestion(id) }
    var recentID: ChatListSearchRowID { .recent(id) }
    var chatResultID: ChatListSearchRowID { .chat(id) }
}

extension PeerContact {
    var contactResultID: ChatListSearchRowID { .contact(id) }
}

extension ChatListSearch.Hit {
    var messageResultID: ChatListSearchRowID { .message(id) }
}

private extension ChatListSearch.Scope {
    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .chats: "Chats"
        case .messages: "Messages"
        }
    }
}

private extension DiguesTypography {
    static let searchSuggestionName = DiguesFont(size: 11)
    static let searchScope: Font = .system(size: 15, weight: .medium)
}
