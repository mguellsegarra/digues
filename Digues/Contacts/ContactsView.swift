import Chatmail
import SwiftUI

/// Contacts tab: the contact list; tapping a contact opens the chat with them.
struct ContactsView: View {
    let session: CoreSession
    @State private var store: ContactsStore
    @State private var path: [Int] = []
    @State private var showsNewContact = false
    @State private var eventToken: UUID?

    init(session: CoreSession, accountId: Int) {
        self.session = session
        _store = State(initialValue: ContactsStore(client: session.client, accountId: accountId))
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            ContactList(store: store) { contact in
                Task { if let id = try? await store.chatId(for: contact) { path.append(id) } }
            }
            .searchable(text: $store.query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search")
            .navigationTitle("Contacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Contact", systemImage: "plus") { showsNewContact = true }
                }
            }
            .rootTabBar()
            .navigationDestination(for: Int.self) { chatId in
                ChatScreen(session: session, accountId: store.accountId, chatId: chatId)
            }
        }
        .sheet(isPresented: $showsNewContact) {
            NavigationStack {
                NewContactView(client: session.client, accountId: store.accountId) { chatId in
                    showsNewContact = false
                    path.append(chatId)
                }
            }
        }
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

/// Plain list of contact rows; `header` holds quick-action rows (New Message's New Group / New Contact).
struct ContactList<Header: View>: View {
    let store: ContactsStore
    let select: (DiguesContact) -> Void
    @ViewBuilder var header: Header
    @Environment(\.diguesTheme) private var theme

    init(store: ContactsStore, select: @escaping (DiguesContact) -> Void, @ViewBuilder header: () -> Header = { EmptyView() }) {
        self.store = store
        self.select = select
        self.header = header()
    }

    var body: some View {
        List {
            header
            ForEach(store.contacts) { contact in
                Button { select(contact) } label: { ContactRow(contact: contact) }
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
                    ContentUnavailableView("No contacts yet", systemImage: "person.2",
                                           description: Text("Share your invite link or scan a friend's QR code."))
                } else {
                    ContentUnavailableView.search(text: store.query)
                }
            }
        }
    }
}

/// Contact row: 40pt avatar at 15pt, text at 65pt, 17pt name, 13pt status.
struct ContactRow: View {
    let contact: DiguesContact
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(id: contact.id, name: contact.displayName,
                       image: contact.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                       size: DiguesMetrics.List.contactAvatarSize)
                .padding(.leading, 15)
            VStack(alignment: .leading, spacing: 1) {
                Text(contact.displayName)
                    .font(DiguesTypography.contactName)
                    .foregroundStyle(theme.chatList.titleText)
                    .lineLimit(1)
                Text(contact.isBot ? "bot" : ContactStatus.text(lastSeen: contact.lastSeen) ?? contact.address)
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

/// Accent quick-action row (New Group, New Contact): plain accent icon and 17pt accent label.
struct ContactActionRow: View {
    let title: String
    let systemImage: String
    var isFirst = false
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: systemImage)
                    .font(.system(size: 21))
                    .frame(width: 30)
                    .padding(.leading, 20)
                Text(title).font(DiguesTypography.listRowTitle).padding(.leading, 15)
                Spacer()
            }
            .foregroundStyle(theme.accent)
            .frame(height: 55)
            .contentShape(Rectangle())
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(theme.chatList.background)
        .listRowSeparatorTint(theme.list.separator)
        .listRowSeparator(isFirst ? .hidden : .automatic, edges: .top)
        .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
    }
}
