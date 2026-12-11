import Chatmail
import SwiftUI

/// Contacts tab: the contact list; tapping a contact opens the chat with them.
struct ContactsView: View {
    let session: CoreSession
    @Bindable var store: ContactsStore
    @Environment(\.tabRouter) private var router
    @Environment(AppModel.self) private var model
    @State private var showsNewContact = false
    @State private var searching = false

    var body: some View {
        ContactList(store: store) { contact in
            Task {
                if let id = try? await store.chatId(for: contact) {
                    await router?.openChat(id, session: session, accountId: store.accountId)
                }
            }
        } header: {
            if store.query.isEmpty, !store.contacts.isEmpty {
                ContactActionRow(
                    title: "Share My Link", systemImage: "square.and.arrow.up", isFirst: true, inviteAccountId: store.accountId)
                ContactActionRow(
                    title: "Add Contact", subtitle: "With a QR code or link", systemImage: "person.badge.plus"
                ) { showsNewContact = true }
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
            ToolbarItem(placement: .topBarLeading) {
                Button("My QR Code", systemImage: "qrcode") {
                    router?.push(InviteQRView(client: session.client, accountId: store.accountId))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Contact", systemImage: "plus") { showsNewContact = true }
            }
        }
        .rootTabBarHidden(searching)
        .sheet(isPresented: $showsNewContact) {
            NavigationStack { NewContactView(showsClose: true) }
        }
        // The chat a confirmed invite opens shows in Chats; the sheet closes for it.
        .onChange(of: model.openChatSequence) { showsNewContact = false }
    }
}

/// Plain list of contact rows; `header` holds quick-action rows (Share My Link, New Group…).
struct ContactList<Header: View>: View {
    let store: ContactsStore
    var showsEmptyInvite = true
    let select: (PeerContact) -> Void
    @ViewBuilder var header: Header
    @Environment(\.diguesTheme) private var theme

    init(
        store: ContactsStore, showsEmptyInvite: Bool = true, select: @escaping (PeerContact) -> Void,
        @ViewBuilder header: () -> Header = { EmptyView() }
    ) {
        self.store = store
        self.showsEmptyInvite = showsEmptyInvite
        self.select = select
        self.header = header()
    }

    var body: some View {
        List {
            header
            ForEach(store.contacts) { contact in
                Button {
                    select(contact)
                } label: {
                    ContactRow(contact: contact)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(theme.chatList.background)
                .listRowSeparatorTint(theme.list.separator)
                .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.chatList.background)
        .overlay {
            if store.isLoaded, store.contacts.isEmpty {
                if store.query.isEmpty {
                    if showsEmptyInvite {
                        InviteEmptyState(title: "No contacts yet", systemImage: "person.2", accountId: store.accountId)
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
        .frame(height: 53)
        .contentShape(Rectangle())
    }
}

/// Accent quick-action row (Share My Link, New Group, Add Contact): plain accent icon and 17pt accent label.
struct ContactActionRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil
    let systemImage: String
    var isFirst = false
    /// Set: the row shares this profile's invite instead of running `action`.
    var inviteAccountId: Int? = nil
    var action: () -> Void = {}
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Group {
            if let inviteAccountId {
                InviteLink(accountId: inviteAccountId) { label }
            } else {
                Button(action: action) { label }
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(theme.chatList.background)
        .listRowSeparatorTint(theme.list.separator)
        .listRowSeparator(isFirst ? .hidden : .automatic, edges: .top)
        .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
    }

    private var label: some View {
        HStack(spacing: 0) {
            Image(systemName: systemImage)
                .font(.system(size: 21))
                .frame(width: 30)
                .padding(.leading, 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DiguesTypography.listRowTitle)
                if let subtitle {
                    Text(subtitle).font(DiguesTypography.contactSubtitle).foregroundStyle(theme.chatList.previewText)
                }
            }
            .padding(.leading, 15)
            Spacer()
        }
        .foregroundStyle(theme.accent)
        .frame(minHeight: 55)
        .contentShape(Rectangle())
    }
}
