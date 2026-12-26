import Chatmail
import SwiftUI

/// Contacts tab: the contact list; tapping a contact opens the chat with them.
struct ContactsView: View {
    let session: CoreSession
    @Bindable var store: ContactsStore
    /// Set when pushed from New Design Home so Back stays uncluttered.
    var isPushed = false
    @Environment(AppModel.self) private var model
    @Environment(\.tabRouter) private var router
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var searching = false
    @State private var searchOffset: CGFloat = 0
    @State private var deleting: PeerContact?
    @State private var deleteError: String?

    var body: some View {
        ContactList(
            store: store, addContact: addContact,
            onDelete: { deleting = $0 }
        ) { contact in
            Task {
                if let id = try? await store.chatId(for: contact) {
                    await router?.openChat(id, session: session, accountId: store.accountId)
                }
            }
        } header: {
            if store.query.isEmpty, !store.contacts.isEmpty {
                ContactActionRow(title: "Invite Someone", systemImage: "person.badge.plus", isFirst: true, action: addContact)
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            min(max(geometry.contentOffset.y + geometry.contentInsets.top, 0), SearchPillScroll.contactBandHeight)
        } action: { _, offset in
            searchOffset = offset
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            // Keep the list inset stable while the field folds under the navigation bar.
            let pinned = searching || voiceOver
            let layout = SearchPillScroll.contactLayout(offset: searchOffset, pinned: pinned)
            SearchPill(
                query: $store.query, isActive: $searching,
                visibleHeight: layout.height
            )
            .padding(.top, layout.top)
            .frame(height: SearchPillScroll.contactBandHeight, alignment: .top)
            .background { if pinned { theme.chatList.background } }
            .allowsHitTesting(layout.height > 0)
            .accessibilityHidden(layout.height == 0)
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !searching {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: addContact) {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                            .frame(width: 44, height: 44)
                            .diguesGlassCircle(.panel, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add Contact")
                    .offset(y: 2)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .rootTabBarHidden(searching)
        .diguesAlert(
            verbatimTitle: String(localized: "Delete \(deleting?.displayName ?? "")?"),
            message: "This removes the contact from your list. Existing chats and messages are kept.",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
        ) {
            let target = deleting
            return [
                .cancel(),
                DiguesAlertAction(verbatim: String(localized: "Delete Contact"), style: .defaultDestructive) {
                    deleting = nil
                    if let target { delete(target) }
                },
            ]
        }
        // Only while on screen: core reports a contact change for nearly every incoming message.
        .coreEvents(session.events) { [store] in store.handle($0) }
        .onAppear { store.reload() }
        .onChange(of: model.scenePhase) { _, phase in
            if phase == .active { store.reload() }
        }
        .alert(
            "Couldn't Delete Contact",
            isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func delete(_ target: PeerContact) {
        Task {
            let result = await store.delete([target])
            if !result.deleted.isEmpty {
                DiguesHaptics.success()
            }
            if let error = result.error {
                deleteError = error
            }
        }
    }

    private func addContact() {
        router?.push(AddContactView(client: session.client, accountId: store.accountId))
    }
}

/// Plain list of contact rows; `header` holds quick-action rows (New Group…).
struct ContactList<Header: View>: View {
    let store: ContactsStore
    /// Set: an empty list offers Add Contact.
    var addContact: (() -> Void)?
    /// Set: rows offer swipe-to-delete and context-menu deletion (only ContactsView, not pickers).
    var onDelete: ((PeerContact) -> Void)?
    let select: (PeerContact) -> Void
    @ViewBuilder var header: Header
    @Environment(\.diguesTheme) private var theme

    init(
        store: ContactsStore, addContact: (() -> Void)? = nil,
        onDelete: ((PeerContact) -> Void)? = nil,
        select: @escaping (PeerContact) -> Void,
        @ViewBuilder header: () -> Header = { EmptyView() }
    ) {
        self.store = store
        self.addContact = addContact
        self.onDelete = onDelete
        self.select = select
        self.header = header()
    }

    var body: some View {
        List { rows }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(theme.chatList.background)
            .overlay {
                if store.isLoaded, store.contacts.isEmpty {
                    if store.query.isEmpty {
                        if let addContact {
                            InviteEmptyState(title: "No contacts yet", systemImage: "person.2", add: addContact)
                        }
                    } else {
                        ContentUnavailableView.search(text: store.query)
                    }
                }
            }
    }

    @ViewBuilder private var rows: some View {
        header
        ForEach(store.contacts) { contact in
            let isFirst = contact.id == store.contacts.first?.id
            Button {
                select(contact)
            } label: {
                ContactRow(contact: contact)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(theme.chatList.background)
            .listRowSeparatorTint(theme.list.separator)
            // No hairline under the search field when nothing sits above the first contact.
            .listRowSeparator(isFirst && Header.self == EmptyView.self ? .hidden : .automatic, edges: .top)
            .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
            .swipeActions(allowsFullSwipe: false) {
                if let onDelete, contact.id > 9 {
                    Button("Delete", systemImage: "trash", role: .destructive) { onDelete(contact) }
                }
            }
            .contextMenu {
                if let onDelete, contact.id > 9 {
                    Button("Delete Contact", systemImage: "trash", role: .destructive) { onDelete(contact) }
                }
            }
        }
    }
}

/// Contact row: 40pt avatar at 15pt, text at 65pt, 17pt name, 13pt status.
struct ContactRow: View {
    let contact: PeerContact
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(
                id: contact.id, name: contact.displayName, coreColor: contact.color,
                image: contact.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                size: DiguesMetrics.List.contactAvatarSize
            )
            .padding(.leading, 15)
            VStack(alignment: .leading, spacing: 1) {
                Text(contact.displayName)
                    .font(DiguesTypography.contactName)
                    .foregroundStyle(theme.chatList.titleText)
                    .lineLimit(1)
                Text(contact.isBot ? String(localized: "bot") : ContactStatus.text(lastSeen: contact.lastSeen) ?? contact.address)
                    .font(DiguesTypography.contactSubtitle)
                    .foregroundStyle(theme.chatList.previewText)
                    .lineLimit(1)
            }
            Spacer(minLength: 16)
        }
        .frame(minHeight: 53)
        .contentShape(Rectangle())
    }
}

/// Accent quick-action row (New Group, Add Contact, New Channel): plain accent icon and 17pt accent label.
struct ContactActionRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isFirst = false
    var action: () -> Void = {}
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: action) { label }
            .listRowInsets(EdgeInsets())
            .listRowBackground(theme.chatList.background)
            .listRowSeparatorTint(theme.list.separator)
            .listRowSeparator(isFirst ? .hidden : .automatic, edges: .top)
            .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
    }

    private var label: some View {
        HStack(spacing: 0) {
            Image(systemName: systemImage)
                .font(DiguesFont(size: 21))
                .frame(width: 30)
                .padding(.leading, 20)
            Text(title).font(DiguesTypography.listRowTitle).padding(.leading, 15)
            Spacer()
        }
        .foregroundStyle(theme.accent)
        .frame(minHeight: 55)
        .contentShape(Rectangle())
    }
}
