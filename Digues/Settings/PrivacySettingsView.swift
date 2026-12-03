import SwiftUI

/// Settings → Privacy and Security.
struct PrivacySettingsView: View {
    /// Received previews (off by default) and sent ones (on, like Parla); the chats and the composer read the same keys.
    @AppStorage(LinkPreviewStore.enabledKey) private var linkPreviewsEnabled = false
    @AppStorage(LinkPreviewStore.sendEnabledKey) private var sendsLinkPreviews = true
    @AppStorage(PastedLinkCleaner.preferenceKey) private var cleanPastedLinks = false
    @AppStorage(CallConnection.relayOnlyKey) private var relayCalls = false
    @AppStorage(PrivacyCover.key) private var hidesInAppSwitcher = false
    @Environment(\.diguesTheme) private var theme

    @Environment(AppModel.self) private var model
    @State private var editingFilter = false
    @State private var filterURL = ""
    @State private var filterError: String?
    @State private var download: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                Toggle("Remove tracking from pasted links", isOn: $cleanPastedLinks)
                    .tint(theme.list.switchOn)
                if cleanPastedLinks {
                    Button("Custom filter list") {
                        let saved = TrackingFilterStore.shared.address
                        filterURL = saved.isEmpty ? TrackingFilterStore.suggestedURL : saved
                        editingFilter = true
                    }
                    .disabled(download != nil)
                    if download != nil { ProgressView("Downloading…") }
                    if let filterError { Text(filterError).foregroundStyle(.secondary) }
                }
            }
            Section {
                Toggle(isOn: $sendsLinkPreviews) {
                    row("Send Link Previews", detail: "Load the page's picture as you type and send it with the link.")
                }
                .tint(theme.list.switchOn)
                Toggle(isOn: $linkPreviewsEnabled) {
                    row("Load Missing Previews", detail: "Add a preview if the sender didn't include one.")
                }
                .tint(theme.list.switchOn)
            } header: {
                Text("Link Previews")
            } footer: {
                Text(
                    "Previews from the sender always appear without contacting the website, even with both settings off. Both settings get new previews from the website, which can see your IP address."
                )
            }
            // Turning either off stops what is loading; the composer and the chats start again on their own.
            .onChange(of: sendsLinkPreviews) { _, on in if !on { LinkPreviewStore.cancelAll() } }
            .onChange(of: linkPreviewsEnabled) { _, on in if !on { LinkPreviewStore.cancelAll() } }
            Section {
                Toggle(isOn: $relayCalls) {
                    row("Always Relay Calls", detail: "The other person won't see your IP address. Calls may sound worse.")
                }
                .tint(theme.list.switchOn)
                Toggle(isOn: $hidesInAppSwitcher) {
                    row("Hide in App Switcher", detail: "Blurs your chats when you leave Digues.")
                }
                .tint(theme.list.switchOn)
            }
        }
        .alert("Custom filter list", isPresented: $editingFilter) {
            TextField("URL", text: $filterURL)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Apply") {
                filterError = nil
                download = Task {
                    defer { download = nil }
                    do { try await TrackingFilterStore.shared.apply(filterURL, model: model) } catch {
                        if !Task.isCancelled { filterError = error.localizedDescription }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a $removeparam list URL, or clear it to use the built-in rules.")
        }
        .onDisappear { download?.cancel() }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Privacy and Security")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A switch's title with a line on what it does, as in Power Saving.
    private func row(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
            Text(detail).font(DiguesTypography.contactSubtitle).foregroundStyle(theme.list.secondaryText)
        }
    }
}
