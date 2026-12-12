import Chatmail
import SwiftUI

/// Settings → Privacy and Security → Blocked Contacts, for the active profile. Swipe or tap to unblock.
struct BlockedContactsView: View {
    let client: RPCClient
    let accountId: Int
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    /// nil until the first read, so the empty text never flashes before the list.
    @State private var contacts: [PeerContact]?
    @State private var selected: PeerContact?
    /// Kept after the dialog closes, so its title doesn't lose the name while it animates away.
    @State private var selectedName = ""
    @State private var confirmingDelete: PeerContact?
    @State private var deletingName = ""
    @State private var deleteError: String?

    var body: some View {
        List {
            // Nothing until the first read, so neither the empty text nor the footer flashes.
            if let contacts, contacts.isEmpty {
                Section {
                    Text("No Blocked Contacts").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.secondaryText)
                        .frame(maxWidth: .infinity)
                }
            } else if let contacts {
                Section {
                    ForEach(contacts) { contact in
                        Button {
                            selected = contact
                        } label: {
                            row(contact)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(allowsFullSwipe: false) {
                            if contact.id > 9 {
                                Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = contact }
                            }
                            Button("Unblock") { unblock(contact) }.tint(theme.accent)
                        }
                    }
                } footer: {
                    Text("Blocked contacts can't message or call you, and they aren't notified")
                }
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Blocked Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            Text(selectedName),
            isPresented: Binding {
                selected != nil
            } set: {
                if !$0 { selected = nil }
            },
            titleVisibility: .visible, presenting: selected
        ) { contact in
            Button("Unblock") { unblock(contact) }
            if contact.id > 9 {
                Button("Delete Contact", role: .destructive) { confirmingDelete = contact }
            }
        }
        .onChange(of: selected) { _, contact in if let contact { selectedName = contact.displayName } }
        .confirmationDialog(
            Text("Delete \(deletingName)?"),
            isPresented: Binding(get: { confirmingDelete != nil }, set: { if !$0 { confirmingDelete = nil } }),
            titleVisibility: .visible, presenting: confirmingDelete
        ) { contact in
            Button("Delete Contact", role: .destructive) { delete(contact) }
        } message: { _ in
            Text("This removes the contact from your list. Existing chats and messages are kept.")
        }
        .onChange(of: confirmingDelete) { _, contact in if let contact { deletingName = contact.displayName } }
        .alert(
            "Couldn't Delete Contact",
            isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
        .task(id: accountId) { await load() }
    }

    private func row(_ contact: PeerContact) -> some View {
        HStack(spacing: 12) {
            AvatarView(
                id: contact.id, name: contact.displayName, coreColor: contact.color,
                image: contact.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120) },
                size: DiguesMetrics.Settings.profileRowAvatarSize
            )
            .accessibilityHidden(true)  // the name follows
            VStack(alignment: .leading, spacing: 1) {
                Text(contact.displayName).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                if contact.address != contact.displayName {
                    Text(contact.address).font(DiguesTypography.listSectionFooter).foregroundStyle(theme.list.secondaryText)
                }
            }
            .lineLimit(1)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
    }

    private func load() async {
        do {
            contacts = try await client.request("get_blocked_contacts", [accountId], as: [PeerContact].self)
        } catch {
            // A failed read keeps what was shown.
        }
    }

    private func unblock(_ contact: PeerContact) {
        model.run(
            LinkPrompt.Action(title: "") { [client, accountId] in
                _ = try await client.request("unblock_contact", [accountId, contact.id], as: CoreNull.self)
                withAnimation { contacts?.removeAll { $0.id == contact.id } }
            })
    }

    private func delete(_ contact: PeerContact) {
        Task {
            do {
                try await client.deleteContact(accountId: accountId, contactId: contact.id)
                // Reload from core: contacts with existing chats stay blocked (Origin::Hidden) rather than vanishing.
                await load()
                if contacts?.contains(where: { $0.id == contact.id }) == true {
                    deleteError = String(localized: "This contact still has chats and stays blocked.")
                } else {
                    DiguesHaptics.success()
                }
            } catch {
                deleteError = error.localizedDescription
            }
        }
    }
}
