import Chatmail
import SwiftUI

/// Contacts tab: the contact list; tapping a contact opens the chat with them.
struct ContactsView: View {
    let session: CoreSession
    @Bindable var store: ContactsStore
    /// Set when pushed from Chats so the navigation bar keeps its Back button uncluttered.
    var isPushed = false
    @Environment(\.tabRouter) private var router
    @Environment(\.diguesTheme) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var searching = false
    @State private var searchOffset: CGFloat = 0
    @State private var editMode = EditMode.inactive
    @State private var selection: Set<Int> = []
    @State private var deleting: [PeerContact] = []
    @State private var deleteError: String?

    private var isEditing: Bool { editMode.isEditing }
    private var deletableContacts: [PeerContact] { store.contacts.filter { $0.id > 9 } }
    private var selectedContacts: [PeerContact] { deletableContacts.filter { selection.contains($0.id) } }

    var body: some View {
        ContactList(
            store: store, addContact: addContact, selection: $selection,
            onDelete: { deleting = [$0] }
        ) { contact in
            Task {
                if let id = try? await store.chatId(for: contact) {
                    await router?.openChat(id, session: session, accountId: store.accountId)
                }
            }
        } header: {
            if !isEditing, store.query.isEmpty, !store.contacts.isEmpty {
                ContactActionRow(title: "Invite Someone", systemImage: "person.badge.plus", isFirst: true, action: addContact)
            }
        }
        .environment(\.editMode, $editMode)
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
                visibleHeight: layout.height,
                isEnabled: !isEditing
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
            if !searching, !isPushed {
                ToolbarItem(placement: .topBarLeading) {
                    editButton
                        .offset(y: 2)
                }
                .sharedBackgroundVisibility(.hidden)
            }
            if !isEditing, !searching {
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
        .safeAreaInset(edge: .bottom) {
            if isEditing {
                editBar.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .rootTabBarHidden(isEditing || searching)
        .diguesAlert(
            verbatimTitle: deleting.count > 1
                ? String(localized: "Delete \(deleting.count) Contacts?")
                : String(localized: "Delete \(deleting.first?.displayName ?? "")?"),
            message: deleting.count > 1
                ? "This removes these contacts from your list. Existing chats and messages are kept."
                : "This removes the contact from your list. Existing chats and messages are kept.",
            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })
        ) {
            let targets = deleting
            let actionTitle =
                targets.count > 1
                ? String(localized: "Delete \(targets.count) Contacts")
                : String(localized: "Delete Contact")
            return [
                .cancel(),
                DiguesAlertAction(verbatim: actionTitle, style: .defaultDestructive) {
                    deleting = []
                    delete(targets)
                },
            ]
        }
        .onAppear { store.reload() }
        .onChange(of: store.contacts) { _, contacts in
            let valid = Set(contacts.filter { $0.id > 9 }.map(\.id))
            selection.formIntersection(valid)
            if valid.isEmpty, isEditing { setEditing(false) }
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
        .disabled(deletableContacts.isEmpty && !isEditing)
    }

    private var editBar: some View {
        let allSelected = !deletableContacts.isEmpty && selectedContacts.count == deletableContacts.count
        return HStack {
            Button(allSelected ? "Deselect All" : "Select All") {
                selection = allSelected ? [] : Set(deletableContacts.map(\.id))
            }
            .disabled(deletableContacts.isEmpty)
            Spacer()
            Button(
                selectedContacts.count > 1
                    ? String(localized: "Delete (\(selectedContacts.count))")
                    : String(localized: "Delete")
            ) {
                deleting = selectedContacts
            }
            .foregroundStyle(selectedContacts.isEmpty ? Color.secondary : theme.list.destructive)
            .disabled(selectedContacts.isEmpty)
        }
        .font(DiguesFont(size: 17))
        .buttonStyle(.glass)
        .controlSize(.extraLarge)
        .padding(.horizontal, DiguesMetrics.TabBar.sideMargin)
        .padding(.bottom, -17)
    }

    private func setEditing(_ editing: Bool) {
        withAnimation {
            editMode = editing ? .active : .inactive
            if !editing { selection = [] }
        }
    }

    private func delete(_ targets: [PeerContact]) {
        guard !targets.isEmpty else { return }
        Task {
            let result = await store.delete(targets)
            if !result.deleted.isEmpty {
                selection.subtract(result.deleted)
                DiguesHaptics.success()
            }
            if let error = result.error {
                deleteError = error
            } else if isEditing, selection.isEmpty {
                setEditing(false)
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
    /// Set: enables native multi-selection in edit mode.
    var selection: Binding<Set<Int>>?
    /// Set: rows offer swipe-to-delete and context-menu deletion (only ContactsView, not pickers).
    var onDelete: ((PeerContact) -> Void)?
    let select: (PeerContact) -> Void
    @ViewBuilder var header: Header
    @Environment(\.diguesTheme) private var theme
    @Environment(\.editMode) private var editMode

    init(
        store: ContactsStore, addContact: (() -> Void)? = nil, selection: Binding<Set<Int>>? = nil,
        onDelete: ((PeerContact) -> Void)? = nil,
        select: @escaping (PeerContact) -> Void,
        @ViewBuilder header: () -> Header = { EmptyView() }
    ) {
        self.store = store
        self.addContact = addContact
        self.selection = selection
        self.onDelete = onDelete
        self.select = select
        self.header = header()
    }

    var body: some View {
        Group {
            if let selection {
                List(selection: selection) { rows }
            } else {
                List { rows }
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

    @ViewBuilder private var rows: some View {
        header
        ForEach(store.contacts) { contact in
            let isFirst = contact.id == store.contacts.first?.id
            let isEditing = editMode?.wrappedValue.isEditing == true
            Button {
                if !isEditing { select(contact) }
            } label: {
                ContactRow(contact: contact)
            }
            .tag(contact.id)
            .selectionDisabled(contact.id <= 9)
            .listRowInsets(EdgeInsets())
            .listRowBackground(theme.chatList.background)
            .listRowSeparatorTint(theme.list.separator)
            // No hairline under the search field when nothing sits above the first contact.
            .listRowSeparator(isFirst && Header.self == EmptyView.self ? .hidden : .automatic, edges: .top)
            .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
            .swipeActions(allowsFullSwipe: false) {
                if let onDelete, !isEditing, contact.id > 9 {
                    Button("Delete", systemImage: "trash", role: .destructive) { onDelete(contact) }
                }
            }
            .contextMenu {
                if let onDelete, !isEditing, contact.id > 9 {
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
