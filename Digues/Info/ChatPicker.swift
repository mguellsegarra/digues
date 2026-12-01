import Chatmail
import SwiftUI

/// Forward sheet: a searchable list of chats that can receive messages.
struct ChatPicker: View {
    let client: any CoreClient
    let accountId: Int
    let onSelect: (Int) -> Void
    @State private var query = ""
    @State private var chats: [ChatListItem] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        NavigationStack {
            List(chats) { chat in
                Button {
                    onSelect(chat.id)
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
            .navigationTitle("Forward to…")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: query) { await load() }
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
        let search = query.trimmingCharacters(in: .whitespaces)
        // DC_GCL_FOR_FORWARDING (0x08) puts Saved Messages first and drops chats that can't receive.
        guard
            let entries = try? await client.getChatlistEntries(
                accountId: accountId, listFlags: 0x08,
                queryString: search.isEmpty ? nil : search),
            let items = try? await client.getChatlistItemsByEntries(accountId: accountId, entries: entries)
        else { return }
        guard !Task.isCancelled, search == query.trimmingCharacters(in: .whitespaces) else { return }
        chats = entries.compactMap {
            if case .chat(let item) = items[$0], !item.isDeviceTalk, !item.isContactRequest { item } else { nil }
        }
    }
}
