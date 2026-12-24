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
    @State private var confirmingDelete: PeerContact?
    @State private var deleteError: String?

    var body: some View {
        List {
            Group {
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
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Blocked Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .diguesAlert(item: $selected) { contact in
            var actions: [DiguesAlertAction] = [
                DiguesAlertAction("Unblock") { unblock(contact) }
            ]
            if contact.id > 9 {
                actions.append(DiguesAlertAction("Delete Contact", style: .destructive) { confirmingDelete = contact })
            }
            actions.append(.cancel())
            return DiguesAlertModel(title: contact.displayName, message: nil, layout: .vertical, actions: actions)
        }
        .diguesAlert(item: $confirmingDelete) { contact in
            DiguesAlertModel(
                title: String(localized: "Delete \(contact.displayName)?"),
                message: String(
                    localized: "Removes them from your contacts. If you share a chat, they stay here, still blocked."),
                layout: .automatic,
                actions: [
                    .cancel(),
                    DiguesAlertAction("Delete Contact", style: .defaultDestructive) { delete(contact) },
                ]
            )
        }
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
