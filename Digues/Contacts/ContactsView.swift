import Chatmail
import SwiftUI

/// Contacts tab: the contact list; tapping a contact opens the chat with them.
struct ContactsView: View {
    let session: CoreSession
    @Bindable var store: ContactsStore
    @Environment(\.tabRouter) private var router
    @State private var searching = false
    @State private var deleting: PeerContact?
    /// Kept after the dialog closes, so its title doesn't lose the name while it animates away.
    @State private var deletingName = ""
    @State private var deleteError: String?

    var body: some View {
        ContactList(store: store, addContact: addContact, onDelete: { deleting = $0 }) { contact in
            Task {
                if let id = try? await store.chatId(for: contact) {
                    await router?.openChat(id, session: session, accountId: store.accountId)
                }
            }
        }
        .searchable(
            text: $store.query, isPresented: $searching,
            placement: .navigationBarDrawer(displayMode: .always), prompt: "Search"
        )
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Contact", systemImage: "plus", action: addContact)
            }
        }
        .rootTabBarHidden(searching)
        .confirmationDialog(
            Text("Delete \(deletingName)?"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { contact in
            Button("Delete Contact", role: .destructive) { delete(contact) }
        } message: { _ in
            Text("This removes the contact from your list. Existing chats and messages are kept.")
        }
        .onChange(of: deleting) { _, contact in if let contact { deletingName = contact.displayName } }
        .alert(
            "Couldn't Delete Contact",
            isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func delete(_ contact: PeerContact) {
        Task {
            do {
                try await store.delete(contact)
                DiguesHaptics.success()
            } catch {
                deleteError = error.localizedDescription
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
        store: ContactsStore, addContact: (() -> Void)? = nil, onDelete: ((PeerContact) -> Void)? = nil,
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
        List {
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
