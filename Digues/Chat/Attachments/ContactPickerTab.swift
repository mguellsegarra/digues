import Chatmail
import SwiftUI

/// Contact tab inside AttachmentSheet: plain contact list matching ContactsView, with inline search and Share My Contact.
struct ContactPickerTab: View {
    let client: any CoreClient
    let accountId: Int
    let ownProfile: Profile?
    let isSending: Bool
    let onPick: (Int) -> Void

    @State private var store: ContactsStore
    @Environment(\.diguesTheme) private var theme

    init(
        client: any CoreClient, accountId: Int, ownProfile: Profile?, isSending: Bool,
        onPick: @escaping (Int) -> Void
    ) {
        self.client = client
        self.accountId = accountId
        self.ownProfile = ownProfile
        self.isSending = isSending
        self.onPick = onPick
        _store = State(initialValue: ContactsStore(client: client, accountId: accountId))
    }

    private var trimmedQuery: String { store.query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 8)

            List {
                if trimmedQuery.isEmpty {
                    Button {
                        onPick(1)
                    } label: {
                        HStack(spacing: 10) {
                            AvatarView(
                                id: 1,
                                name: ownProfile?.name ?? String(localized: "Me"),
                                coreColor: ownProfile?.color,
                                image: ownProfile?.avatarPath.flatMap {
                                    UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 120)
                                },
                                size: DiguesMetrics.List.contactAvatarSize
                            )
                            .padding(.leading, 15)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Share My Contact")
                                    .font(DiguesTypography.contactName)
                                    .foregroundStyle(theme.accent)
                                    .lineLimit(1)
                                if let address = ownProfile?.address, !address.isEmpty {
                                    Text(address)
                                        .font(DiguesTypography.contactSubtitle)
                                        .foregroundStyle(theme.chatList.previewText)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 16)
                        }
                        .frame(minHeight: 53)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSending)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(theme.list.plainBackground)
                    .listRowSeparatorTint(theme.list.separator)
                    .listRowSeparator(.hidden, edges: .top)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
                }

                ForEach(store.contacts) { contact in
                    Button {
                        onPick(contact.id)
                    } label: {
                        ContactRow(contact: contact)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSending)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(theme.list.plainBackground)
                    .listRowSeparatorTint(theme.list.separator)
                    .listRowSeparator(
                        trimmedQuery.isEmpty || contact.id != store.contacts.first?.id ? .automatic : .hidden,
                        edges: .top
                    )
                    .alignmentGuide(.listRowSeparatorLeading) { _ in DiguesMetrics.List.contactTextLeadingInset }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .overlay {
                if store.isLoaded, store.contacts.isEmpty {
                    if !trimmedQuery.isEmpty {
                        ContentUnavailableView.search(text: store.query)
                    } else {
                        Text("No contacts yet")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.secondaryText)
                            .padding(.top, 53)
                    }
                }
            }
        }
        .task(id: accountId) { _ = await store.reload().value }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16))
                .foregroundStyle(theme.list.secondaryText)
            TextField("Search", text: $store.query)
                .font(DiguesTypography.listRowTitle)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(theme.list.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(theme.list.blocksBackground, in: Capsule())
    }
}
