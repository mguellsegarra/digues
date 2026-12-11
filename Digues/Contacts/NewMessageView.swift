import Chatmail
import SwiftUI

/// Compose sheet ("New Message"): search, New Group / Add Contact / New Channel, then contacts.
/// Calls `open` with the chat to show; the presenter dismisses the sheet and pushes it.
struct NewMessageView: View {
    let session: CoreSession
    let open: (Int) -> Void
    /// Add Contact, shown by the presenter once this sheet closes, so the invite prompt has the screen.
    let addContact: () -> Void
    @State private var store: ContactsStore
    @State private var path: [Step] = []
    @State private var searchActive = false
    @Environment(\.dismiss) private var dismiss

    enum Step: Hashable { case newGroup, groupName(Set<PeerContact>), newChannel }

    init(session: CoreSession, accountId: Int, addContact: @escaping () -> Void, open: @escaping (Int) -> Void) {
        self.session = session
        self.open = open
        self.addContact = addContact
        _store = State(initialValue: ContactsStore(client: session.client, accountId: accountId))
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            ContactList(store: store) { contact in
                Task { if let id = try? await store.chatId(for: contact) { open(id) } }
            } header: {
                if store.query.isEmpty {
                    ContactActionRow(title: "New Group", systemImage: "person.2", isFirst: true) { path.append(.newGroup) }
                    ContactActionRow(title: "Add Contact", systemImage: "person.badge.plus", action: addContact)
                    ContactActionRow(title: "New Channel", systemImage: "megaphone") { path.append(.newChannel) }
                }
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                SearchPill(query: $store.query, isActive: $searchActive)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("New Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // While searching, the field's own close button ends the search instead.
                if !searchActive {
                    ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } }
                }
            }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .newGroup:
                    NewGroupMembersView(store: store) { path.append(.groupName($0)) }
                case .groupName(let members):
                    NewGroupNameView(client: session.client, accountId: store.accountId, members: members, open: open)
                case .newChannel:
                    NewGroupNameView(client: session.client, accountId: store.accountId, members: nil, open: open)
                }
            }
        }
        .onAppear { store.reload() }
    }
}

/// New Group step 1: pick members, then Next. Group info reuses it to add members.
struct NewGroupMembersView: View {
    let store: ContactsStore
    var title: LocalizedStringKey = "New Group"
    var confirm: LocalizedStringKey = "Next"
    var excluding: Set<Int> = []
    let next: (Set<PeerContact>) -> Void
    @State private var selection = Set<PeerContact>()
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List(store.contacts.filter { !excluding.contains($0.id) }, id: \.self, selection: $selection) { contact in
            ContactRow(contact: contact)
                .listRowInsets(EdgeInsets())
                .listRowBackground(theme.chatList.background)
                .listRowSeparatorTint(theme.list.separator)
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(.active))
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(confirm) { next(selection) }
                    .fontWeight(.semibold)
                    .disabled(selection.isEmpty)
            }
        }
    }
}

/// New Group step 2: name the group, then Create. Without members it creates a
/// channel (core broadcast; subscribers join by its invite link).
struct NewGroupNameView: View {
    let client: any CoreClient
    let accountId: Int
    let members: Set<PeerContact>?
    let open: (Int) -> Void
    @State private var name = ""
    @State private var isCreating = false
    /// The group a failed attempt already created and who is in it, so Create retries only the missing members.
    @State private var createdChatId: Int?
    @State private var addedIds: Set<Int> = []
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                TextField(members == nil ? "Channel Name" : "Group Name", text: $name).focused($focused)
            } footer: {
                if members == nil { Text("People join your channel with its invite link. Only you can post.") }
            }
            if let members {
                Section("\(members.count) members") {
                    ForEach(members.sorted { $0.displayName < $1.displayName }) {
                        ContactRow(contact: $0).listRowInsets(EdgeInsets())
                    }
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(members == nil ? "New Channel" : "New Group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Create") { create() }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isCreating)
            }
        }
        .onAppear { focused = true }
    }

    private func create() {
        isCreating = true
        Task {
            do {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                guard let members else {
                    open(try await client.request("create_broadcast", [accountId, trimmed], as: Int.self))
                    return
                }
                let chatId: Int
                if let createdChatId {
                    chatId = createdChatId
                } else {
                    chatId = try await client.request("create_group_chat", [accountId, trimmed, true], as: Int.self)
                    createdChatId = chatId
                }
                for member in members where !addedIds.contains(member.id) {
                    _ = try await client.request("add_contact_to_chat", [accountId, chatId, member.id], as: Int?.self)
                    addedIds.insert(member.id)
                }
                open(chatId)
            } catch {
                self.error = error.localizedDescription
                isCreating = false
            }
        }
    }
}
