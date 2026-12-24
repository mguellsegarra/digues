import Chatmail
import SwiftUI

/// Settings → Advanced → Proxy, for the active profile. Core keeps the proxies in `proxy_url`, one per line, the one in
/// use first; `proxy_enabled` turns it on or off without forgetting the list.
struct ProxySettingsView: View {
    let client: RPCClient
    let accountId: Int
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    /// nil until read, so nothing shows a guess.
    @State private var proxies: [String]?
    @State private var enabled: Bool?
    @State private var adding = false
    @State private var newURL = ""
    @State private var invalid = false
    @State private var deleting: String?
    @State private var sharing: SharedProxy?

    var body: some View {
        List {
            Group {
                Section {
                    Toggle(isOn: Binding(get: { enabled ?? false }, set: setEnabled)) {
                        Text("Use Proxy").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                    }
                    .tint(theme.list.switchOn)
                    .disabled(enabled == nil || proxies?.isEmpty != false)
                } footer: {
                    Text("A proxy helps when your network blocks your relay. It sees which relay you use, not your messages")
                }
                if let proxies, !proxies.isEmpty {
                    Section {
                        ForEach(proxies, id: \.self) { url in
                            Button {
                                select(url)
                            } label: {
                                ProxyRow(url: url, inUse: url == proxies.first && enabled == true)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = url }
                            }
                            .swipeActions(edge: .leading) {
                                Button("Share", systemImage: "square.and.arrow.up") { sharing = SharedProxy(url: url) }
                                    .tint(.green)
                            }
                            .contextMenu {
                                Button("Share", systemImage: "square.and.arrow.up") { sharing = SharedProxy(url: url) }
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = url }
                            }
                        }
                    } header: {
                        Text("Proxies")
                    }
                }
                Section {
                    Button {
                        newURL = ""
                        adding = true
                    } label: {
                        Label("Add Proxy", systemImage: "plus").font(DiguesTypography.listRowTitle).foregroundStyle(theme.accent)
                    }
                    .disabled(proxies == nil)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Proxy")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Add Proxy", isPresented: $adding) {
            TextField(text: $newURL, prompt: Text(verbatim: "socks5://host:port")) { Text("Proxy Link") }
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Add") { add(newURL.trimmingCharacters(in: .whitespacesAndNewlines)) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Paste a SOCKS5, Shadowsocks or HTTP proxy link.")
        }
        .alert("Not a Proxy Link", isPresented: $invalid) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Digues supports SOCKS5, Shadowsocks and HTTP proxies.")
        }
        .diguesAlert(item: $deleting) { url in
            DiguesAlertModel(
                title: String(localized: "Delete \(ProxyRow.host(url))?"),
                message: nil,
                layout: .automatic,
                actions: [
                    .cancel(),
                    DiguesAlertAction("Delete Proxy", style: .defaultDestructive) { delete(url) },
                ]
            )
        }
        .sheet(item: $sharing) { ShareProxySheet(url: $0.url) }
        .task(id: accountId) { await load() }
    }

    private func load() async {
        do {
            let list = try await client.getConfig(accountId: accountId, key: "proxy_url")
            let on = try await client.getConfig(accountId: accountId, key: "proxy_enabled")
            proxies = Self.list(list)
            enabled = on == "1"
        } catch {
            // A failed read keeps what was shown; the controls stay disabled until one succeeds.
        }
    }

    static func list(_ value: String?) -> [String] {
        (value ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Runs a change, reloads what core kept, and reconnects when the change returns true.
    private func change(_ work: @escaping @MainActor () async throws -> Bool) {
        model.run(
            LinkPrompt.Action(title: "") { [model, accountId] in
                do {
                    if try await work() { model.reconnect(accountId: accountId) }
                } catch {
                    await load()
                    throw error
                }
                await load()
            })
    }

    private func setEnabled(_ on: Bool) {
        enabled = on
        change { [client, accountId] in
            try await client.setConfig(accountId: accountId, key: "proxy_enabled", value: on ? "1" : "0")
            return true
        }
    }

    /// Core moves the chosen proxy to the front and turns proxies on.
    private func select(_ url: String) {
        guard url != proxies?.first || enabled != true else { return }
        change { [client, accountId] in
            _ = try await client.request("set_config_from_qr", [accountId, url], as: CoreNull.self)
            return true
        }
    }

    private func add(_ url: String) {
        guard !url.isEmpty else { return }
        change { [client, accountId] in
            guard try await client.checkQR(accountId: accountId, qr: url).kind == "proxy" else {
                invalid = true
                return false
            }
            _ = try await client.request("set_config_from_qr", [accountId, url], as: CoreNull.self)
            return true
        }
    }

    /// Reads the list again first, so a proxy added meanwhile, here or on another device, is kept.
    private func delete(_ url: String) {
        change { [client, accountId] in
            let current = Self.list(try await client.getConfig(accountId: accountId, key: "proxy_url"))
            let enabled = try await client.getConfig(accountId: accountId, key: "proxy_enabled") == "1"
            // Deleting the one in use turns proxies off rather than silently switching to the next.
            if enabled, current.first == url {
                try await client.setConfig(accountId: accountId, key: "proxy_enabled", value: "0")
            }
            let rest = current.filter { $0 != url }
            try await client.setConfig(
                accountId: accountId, key: "proxy_url", value: rest.isEmpty ? nil : rest.joined(separator: "\n"))
            return true
        }
    }
}

private struct SharedProxy: Identifiable {
    let url: String
    var id: String { url }
}

/// One saved proxy: its host and kind, with a checkmark on the one in use.
private struct ProxyRow: View {
    let url: String
    let inUse: Bool
    @Environment(\.diguesTheme) private var theme

    /// Never the whole link as a fallback: it can carry a password.
    static func host(_ url: String) -> String {
        URLComponents(string: url)?.host ?? String(localized: "Proxy")
    }

    private var kind: String {
        let scheme = URLComponents(string: url)?.scheme?.lowercased() ?? ""
        return scheme == "ss" ? "Shadowsocks" : scheme.uppercased()
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.host(url)).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                Text(verbatim: kind).font(DiguesTypography.listSectionFooter).foregroundStyle(theme.list.secondaryText)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if inUse {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(theme.accent)
                    .accessibilityLabel("In Use")
            }
        }
        .contentShape(Rectangle())
    }
}

/// The proxy as a QR code another device can scan, and its link to send.
private struct ShareProxySheet: View {
    let url: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                QRCodeImage(text: url).frame(maxWidth: 260)
                Text("Scan this code on another device to use the same proxy")
                    .font(DiguesTypography.listSectionFooter).foregroundStyle(theme.list.secondaryText)
                    .multilineTextAlignment(.center)
                ShareLink(item: url) { Text("Share Link") }
                    .font(DiguesTypography.listRowTitle)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.list.blocksBackground)
            .navigationTitle(ProxyRow.host(url))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
