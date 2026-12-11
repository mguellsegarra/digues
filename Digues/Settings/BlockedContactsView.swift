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
    @State private var unblocking: PeerContact?
    /// Kept after the dialog closes, so its title doesn't lose the name while it animates away.
    @State private var unblockingName = ""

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
                            unblocking = contact
                        } label: {
                            row(contact)
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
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
            Text("Unblock \(unblockingName)?"),
            isPresented: Binding {
                unblocking != nil
            } set: {
                if !$0 { unblocking = nil }
            },
            titleVisibility: .visible, presenting: unblocking
        ) { contact in
            Button("Unblock") { unblock(contact) }
        }
        .onChange(of: unblocking) { _, contact in if let contact { unblockingName = contact.displayName } }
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
}
