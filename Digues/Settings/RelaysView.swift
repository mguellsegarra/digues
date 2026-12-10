import Chatmail
import SwiftUI

/// Settings → Relays: the profile's relays, removable, and relays to add from the curated list, from contacts or by name.
/// Same as Parla GTK's Relays dialog.
struct RelaysView: View {
    @State private var store: RelaysStore
    @Environment(\.diguesTheme) private var theme
    @State private var customDomain = ""
    @State private var pending: Pending?
    private let events: EventDispatcher

    init(client: RPCClient, accountId: Int, events: EventDispatcher) {
        self.events = events
        _store = State(initialValue: RelaysStore(client: client, accountId: accountId))
    }

    var body: some View {
        List {
            Section {
                ForEach(store.transports ?? [], id: \.self) { address in
                    RelayRow(address: address, status: store.statuses[address])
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
        .coreEvents(events) { [store] event in
            if event.contextId == store.accountId, event.kind == .connectivityChanged { Task { await store.reload() } }
        }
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

/// A relay address with a connection dot in front, its one status line underneath and a storage ring at the end.
private struct RelayRow: View {
    let address: String
    let status: RelayStatus?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // A symbol in the address's font stays on its cap height at every text size; grey until core reports.
                Image(systemName: "circlebadge.fill")
                    .font(DiguesTypography.listRowTitle)
                    .imageScale(.small)
                    .foregroundStyle(status?.connection.map(color) ?? theme.list.switchOff)
                VStack(alignment: .leading, spacing: 1) {
                    Text(address)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                    if let detail = status?.detail {
                        // Core localizes it.
                        Text(verbatim: detail)
                            .font(DiguesTypography.listSectionFooter)
                            .foregroundStyle(theme.list.secondaryText)
                    }
                }
            }
            Spacer(minLength: 0)
            if let percent = status?.percent {
                ZStack {
                    Circle().strokeBorder(theme.list.switchOff, lineWidth: Self.ringWidth)
                    Circle().inset(by: Self.ringWidth / 2)
                        .trim(from: 0, to: Double(min(percent, 100)) / 100)
                        .stroke(ringColor, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 28, height: 28)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: address))
        .accessibilityValue(Text(verbatim: [status?.state, status?.usage].compactMap(\.self).joined(separator: ", ")))
    }

    private static let ringWidth: CGFloat = 4

    /// Neutral while there is room, so only a relay that is filling up draws the eye.
    private var ringColor: Color {
        guard let level = status?.quotaLevel, level != .ok else { return theme.list.primaryText }
        return color(level)
    }

    private func color(_ level: RelayStatus.Level) -> Color {
        switch level {
        case .ok: .green
        case .warning: .orange
        case .error: .red
        }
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
