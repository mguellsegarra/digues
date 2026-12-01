import Chatmail
import SwiftUI

/// Settings → Relays: the profile's relays, removable, and relays to add from the curated list, from contacts or by name.
/// Same as Parla GTK's Relays dialog.
struct RelaysView: View {
    let client: RPCClient
    let accountId: Int
    @Environment(\.diguesTheme) private var theme
    /// nil until the first successful read, so a failed read never looks like "no relays".
    @State private var transports: [String]?
    @State private var discovered: [Candidate] = []
    @State private var discovery = Discovery.idle
    @State private var customDomain = ""
    @State private var busyDomain: String?
    @State private var pending: Pending?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                ForEach(transports ?? [], id: \.self) { address in
                    Text(address)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .swipeActions {
                            // Core refuses to remove the last relay.
                            if (transports?.count ?? 0) > 1 {
                                Button("Remove", systemImage: "trash", role: .destructive) { pending = .remove(address) }
                            }
                        }
                }
            } footer: {
                Text("Your profile receives messages on each of these addresses. Swipe left to remove one.")
            }
            Section {
                Button(action: { Task { await discover() } }) {
                    Text(discovery.title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.accent)
                }
                .disabled(discovery != .idle)
                HStack {
                    TextField("Custom server name", text: $customDomain)
                        .font(DiguesTypography.listRowTitle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit(addCustom)
                    Button("Add", action: addCustom)
                        .font(DiguesTypography.listRowTitle)
                        .disabled(trimmedCustomDomain.isEmpty || busyDomain != nil)
                }
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                ForEach(candidates) { candidate in
                    Button {
                        pending = .add(candidate.domain)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(candidate.domain).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                                Text(candidate.note).font(DiguesTypography.listSectionFooter).foregroundStyle(
                                    theme.list.secondaryText)
                            }
                            Spacer()
                            if busyDomain == candidate.domain { ProgressView() }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(busyDomain != nil)
                }
            } header: {
                Text("Add Relay")
            } footer: {
                Text("Discover scans the contacts of all your profiles and lists the relays they use.")
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Relays")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .alert(
            pending?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) {
            pending in
            Button("Cancel", role: .cancel) {}
            switch pending {
            case .add(let domain): Button("Add Relay") { Task { await add(domain) } }
            case .remove(let address): Button("Remove", role: .destructive) { Task { await remove(address) } }
            }
        } message: { pending in
            Text(pending.message)
        }
        .alert("Relays", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var trimmedCustomDomain: String { customDomain.trimmingCharacters(in: .whitespaces).lowercased() }

    /// Contacts' relays first, then the curated list, without the ones this profile already uses.
    private var candidates: [Candidate] {
        let configured = Set(ChatmailRelay.domainCounts(of: transports ?? []).keys)
        let curated = ChatmailRelay.all.map { Candidate(domain: $0.domain, note: $0.location) }
        return (discovered + curated).filter { !configured.contains($0.domain) }
    }

    private func reload() async {
        do {
            transports = try await client.listTransports(accountId: accountId).map(\.addr)
        } catch {
            Log.warning("listing relays failed: \(error)")
        }
    }

    private func addCustom() {
        let domain = trimmedCustomDomain
        guard !domain.isEmpty, busyDomain == nil else { return }
        pending = .add(domain)
    }

    private func add(_ domain: String) async {
        guard busyDomain == nil else { return }
        busyDomain = domain
        defer { busyDomain = nil }
        do {
            // Core signs up on the relay, so this waits for the network.
            try await client.addTransportFromQR(accountId: accountId, qr: ChatmailRelay(domain: domain, location: "").accountQR)
            if domain == trimmedCustomDomain { customDomain = "" }
            DiguesHaptics.success()
        } catch {
            self.error = String(localized: "Couldn't add \(domain): \(error.localizedDescription)")
        }
        await reload()
    }

    private func remove(_ address: String) async {
        do {
            _ = try await client.request("delete_transport", [accountId, address], as: CoreNull.self)
        } catch {
            self.error = String(localized: "Couldn't remove \(address): \(error.localizedDescription)")
        }
        await reload()
    }

    /// Reads contacts locally on every profile, no network; scans once per visit like Parla GTK.
    private func discover() async {
        discovery = .scanning
        var addresses: [String] = []
        do {
            for profile in try await client.getAllAccountIds() {
                let contacts = try await client.request("get_contacts", [profile, 0, String?.none], as: [ContactInfo].self)
                addresses += contacts.map(\.address)
            }
        } catch {
            discovery = .idle
            self.error = String(localized: "Couldn't scan contacts: \(error.localizedDescription)")
            return
        }
        let curated = Set(ChatmailRelay.all.map(\.domain))
        discovered = ChatmailRelay.domainCounts(of: addresses)
            .filter { !curated.contains($0.key) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map {
                Candidate(
                    domain: $0.key, note: String(localized: "\($0.value) contacts", comment: "How many contacts use a relay"))
            }
        discovery = .done(discovered.count)
    }
}

private struct Candidate: Identifiable {
    let domain: String
    let note: String
    var id: String { domain }
}

private enum Discovery: Equatable {
    case idle, scanning
    case done(Int)

    var title: String {
        switch self {
        case .idle: String(localized: "Discover from Contacts")
        case .scanning: String(localized: "Scanning…")
        case .done(0): String(localized: "No New Relays")
        case .done(let count): String(localized: "Found \(count) New Relays")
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
