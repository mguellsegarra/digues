import SwiftUI

/// Settings → Privacy and Security.
struct PrivacySettingsView: View {
    /// Received previews (off by default) and sent ones (on, like Parla); the chats and the composer read the same keys.
    @AppStorage(LinkPreviewStore.enabledKey) private var linkPreviewsEnabled = false
    @AppStorage(LinkPreviewStore.sendEnabledKey) private var sendsLinkPreviews = true
    @AppStorage(PastedLinkCleaner.preferenceKey) private var cleanPastedLinks = false
    @AppStorage(CallConnection.relayOnlyKey) private var relayCalls = false
    @AppStorage(PrivacyCover.key) private var hidesInAppSwitcher = false
    @AppStorage(SystemActions.inAppBrowserKey) private var opensLinksInApp = true
    @AppStorage(SystemActions.appLinksKey) private var opensLinksInApps = true
    @Environment(\.diguesTheme) private var theme

    @Environment(AppModel.self) private var model
    @State private var editingFilter = false
    @State private var filterURL = ""
    @State private var filterError: String?
    @State private var download: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                Toggle(isOn: $hidesInAppSwitcher) {
                    row("Hide in App Switcher", detail: "Blurs your chats when you leave Digues")
                }
                .tint(theme.list.switchOn)
                Toggle(isOn: $relayCalls) {
                    row("Always Relay Calls", detail: "The other person won't see your IP address. Calls may sound worse")
                }
                .tint(theme.list.switchOn)
            }
            Section {
                Toggle(isOn: $sendsLinkPreviews) {
                    row("Send Link Previews", detail: "Attach a preview to links you send")
                }
                .tint(theme.list.switchOn)
                Toggle(isOn: $linkPreviewsEnabled) {
                    row("Load Missing Previews", detail: "For links that arrive without one")
                }
                .tint(theme.list.switchOn)
            } header: {
                Text("Link Previews")
            } footer: {
                Text(
                    "Both settings load the page from its website, which can see your IP address. Previews the sender included never contact the website"
                )
            }
            // Turning either off stops what is loading; the composer and the chats start again on their own.
            .onChange(of: sendsLinkPreviews) { _, on in if !on { LinkPreviewStore.cancelAll() } }
            .onChange(of: linkPreviewsEnabled) { _, on in if !on { LinkPreviewStore.cancelAll() } }
            Section {
                Toggle(isOn: $cleanPastedLinks.animation()) {
                    row("Remove Tracking", detail: "Cleans links when you paste them")
                }
                .tint(theme.list.switchOn)
                if cleanPastedLinks {
                    Button {
                        filterURL = TrackingFilterStore.shared.address
                        editingFilter = true
                    } label: {
                        filterListRow
                    }
                    .disabled(download != nil)
                    if let filterError { Text(filterError).foregroundStyle(.secondary) }
                }
            } header: {
                Text("Pasted Links")
            }
            Section {
                Toggle(isOn: $opensLinksInApp.animation()) {
                    row("In-App Browser", detail: "Turn off to use your default browser")
                }
                .tint(theme.list.switchOn)
                // The default browser hands links to their apps itself, so the choice only applies inside Digues.
                if opensLinksInApp {
                    Toggle(isOn: $opensLinksInApps) {
                        row("Open in Apps", detail: "Use the site's app")
                    }
                    .tint(theme.list.switchOn)
                }
            } header: {
                Text("Opening Links")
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

    /// Which rules clean pasted links; the spinner takes the value's place while a list downloads.
    private var filterListRow: some View {
        HStack {
            Text("Filter List").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
            Spacer()
            if download != nil {
                ProgressView()
            } else {
                Text(TrackingFilterStore.shared.address.isEmpty ? "Built-In" : "Custom")
                    .font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
            }
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }

    /// A switch's title with a line on what it does, as in Power Saving.
    private func row(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
            Text(detail).font(DiguesTypography.contactSubtitle).foregroundStyle(theme.list.secondaryText)
        }
    }
}
