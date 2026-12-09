import Chatmail
import SwiftUI

/// Settings → Relays: the profile's relays, removable, and relays to add from the curated list, from contacts or by name.
/// Same as Parla GTK's Relays dialog.
struct RelaysView: View {
    @State private var store: RelaysStore
    @Environment(\.diguesTheme) private var theme
    @State private var customDomain = ""
    @State private var pending: Pending?

    init(client: RPCClient, accountId: Int) {
        _store = State(initialValue: RelaysStore(client: client, accountId: accountId))
    }

    var body: some View {
        List {
            Section {
                ForEach(store.transports ?? [], id: \.self) { address in
                    Text(address)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .swipeActions {
                            // Core refuses to remove the last relay.
                            if store.canRemoveTransport {
                                Button("Remove", systemImage: "trash", role: .destructive) { pending = .remove(address) }
                            }
                        }
                }
            } header: {
                Text("Your Relays")
            } footer: {
                Text(
                    store.canRemoveTransport
                        ? "Messages reach you on each of these addresses. Swipe left to remove one"
                        : "Messages reach you on each of these addresses")
            }
            Section {
                HStack {
                    TextField("Custom server name", text: $customDomain, prompt: Text(verbatim: "relay.example.org"))
                        .font(DiguesTypography.listRowTitle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit(addCustom)
                    Button("Add", action: addCustom)
                        .font(DiguesTypography.listRowTitle)
                        .disabled(trimmedCustomDomain.isEmpty || store.busyDomain != nil)
                }
                Button(action: { Task { await store.discover() } }) {
                    SettingsRowText(
                        title: Text(store.discovery.title),
                        detail: Text("Finds the relays your contacts use on all your profiles"),
                        titleColor: theme.accent)
                }
                .disabled(store.discovery != .idle)
            } header: {
                Text("Add Relay")
            }
            if !store.candidates.isEmpty {
                Section {
                    ForEach(store.candidates) { candidate in
                        Button {
                            pending = .add(candidate.domain)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(candidate.domain).font(DiguesTypography.listRowTitle).foregroundStyle(
                                        theme.list.primaryText)
                                    Text(candidate.note).font(DiguesTypography.listSectionFooter).foregroundStyle(
                                        theme.list.secondaryText)
                                }
                                Spacer()
                                if store.busyDomain == candidate.domain { ProgressView() }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(store.busyDomain != nil)
                    }
                } header: {
                    Text("Public Relays")
                }
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Relays")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.reload() }
        .alert(
            pending?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) {
            pending in
            Button("Cancel", role: .cancel) {}
            switch pending {
            case .add(let domain):
                Button("Add Relay") {
                    Task {
                        if await store.add(domain), domain == trimmedCustomDomain { customDomain = "" }
                    }
                }
            case .remove(let address): Button("Remove", role: .destructive) { Task { await store.remove(address) } }
            }
        } message: { pending in
            Text(pending.message)
        }
        .alert("Relays", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.error ?? "")
        }
    }

    private var trimmedCustomDomain: String { customDomain.trimmingCharacters(in: .whitespaces).lowercased() }

    private func addCustom() {
        let domain = trimmedCustomDomain
        guard !domain.isEmpty, store.busyDomain == nil else { return }
        pending = .add(domain)
    }
}

private enum Pending {
    case add(String)
    case remove(String)

    var title: String {
        switch self {
        case .add: String(localized: "Add Relay")
        case .remove: String(localized: "Remove Relay")
        }
    }

    var message: String {
        switch self {
        case .add(let domain):
            String(localized: "Add \(domain) as a relay for this profile? Contacts will reach you through it too.")
        case .remove(let address):
            String(localized: "Remove \(address)? This profile will no longer receive messages on this address.")
        }
    }
}
