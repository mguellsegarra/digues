import Chatmail
import SwiftUI

/// Forward sheet: a searchable list of chats that can receive messages, in any of `profiles` when there are several.
struct ChatPicker: View {
    let client: any CoreClient
    /// The profile the list opens in.
    let accountId: Int
    var profiles: [Profile] = []
    var filename: String?
    /// The chosen profile and chat.
    let onSelect: (_ accountId: Int, _ chat: ChatListItem) -> Void
    @State private var selectedAccountId: Int?
    @State private var query = ""
    @State private var chats: [ChatListItem] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        NavigationStack {
            List(chats) { chat in
                Button {
                    onSelect(shownAccountId, chat)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        avatar(chat)
                        Text(chat.name).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText).lineLimit(1)
                    }
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(profiles.count > 1 ? "" : String(localized: "Forward to…"))
            .navigationSubtitle(filename ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if profiles.count > 1 { ToolbarItem(placement: .principal) { profileMenu } }
            }
            .task(id: LoadKey(accountId: shownAccountId, query: query)) { await load() }
        }
    }

    private struct LoadKey: Equatable {
        let accountId: Int
        let query: String
    }

    private var shownAccountId: Int { selectedAccountId ?? accountId }

    private var profileMenu: some View {
        Menu {
            Picker(
                "Profile",
                selection: Binding {
                    shownAccountId
                } set: { id in
                    guard id != shownAccountId else { return }
                    selectedAccountId = id
                    query = ""
                    chats = []
                }
            ) {
                ForEach(profiles) { profile in
                    Text(verbatim: profile.name).tag(profile.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: profiles.first { $0.id == shownAccountId }?.name ?? "").font(DiguesTypography.navTitle).lineLimit(
                    1)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.primary)
        }
    }

    @ViewBuilder private func avatar(_ chat: ChatListItem) -> some View {
        if chat.isSelfTalk {
            AvatarView(style: .savedMessages, size: 40)
        } else {
            AvatarView(
                id: chat.id, name: chat.name, coreColor: chat.avatarContactColor,
                image: chat.avatarPath.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }, size: 40)
        }
    }

    private func load() async {
        let accountId = shownAccountId
        let search = query.trimmingCharacters(in: .whitespaces)
        // DC_GCL_FOR_FORWARDING (0x08) puts Saved Messages first and drops chats that can't receive.
        guard
            let entries = try? await client.getChatlistEntries(
                accountId: accountId, listFlags: 0x08,
                queryString: search.isEmpty ? nil : search),
            let items = try? await client.getChatlistItemsByEntries(accountId: accountId, entries: entries)
        else { return }
        guard !Task.isCancelled, accountId == shownAccountId, search == query.trimmingCharacters(in: .whitespaces)
        else { return }
        chats = entries.compactMap {
            if case .chat(let item) = items[$0], item.canReceiveForward { item } else { nil }
        }
    }
}
