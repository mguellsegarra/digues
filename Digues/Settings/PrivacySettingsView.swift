import Chatmail
import SwiftUI

/// Settings → Privacy and Security. Read receipts and blocked contacts belong to the active profile.
struct PrivacySettingsView: View {
    let client: RPCClient
    let accountId: Int
    /// Received previews (off by default) and sent ones (on, like Parla); the chats and the composer read the same keys.
    @AppStorage(LinkPreviewStore.enabledKey) private var linkPreviewsEnabled = false
    @AppStorage(LinkPreviewStore.sendEnabledKey) private var sendsLinkPreviews = true
    @AppStorage(PastedLinkCleaner.preferenceKey) private var cleanPastedLinks = false
    @AppStorage(PastedLinkCleaner.receivedKey) private var cleanReceivedLinks = false
    @AppStorage(CallConnection.relayOnlyKey) private var relayCalls = false
    @AppStorage(PrivacyCover.key) private var hidesInAppSwitcher = false
    @AppStorage(SystemActions.inAppBrowserKey) private var opensLinksInApp = true
    @AppStorage(SystemActions.appLinksKey) private var opensLinksInApps = true
    @AppStorage(PrivacyPreferences.offersDeleteForMeKey) private var offersDeleteForMe = false
    @Environment(\.diguesTheme) private var theme

    @Environment(AppModel.self) private var model
    private let screenshotBlocking = ScreenshotBlockingManager.shared
    @State private var editingFilter = false
    @State private var filterURL = ""
    @State private var filterError: String?
    @State private var download: Task<Void, Never>?
    @State private var confirmingDisableScreenshots = false
    @State private var showingAppSwitcherLockedInfo = false

    var body: some View {
        List {
            Group {
                Section {
                    TabNavigationLink {
                        BlockedContactsView(client: client, accountId: accountId)
                    } label: {
                        Text("Blocked Contacts").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                    }
                    ProfileConfigToggle(client: client, accountId: accountId, key: PrivacyPreferences.readReceiptsConfigKey) {
                        SettingsRowText(
                            "Read Receipts", detail: "Show others when you read messages, and see when they read yours")
                    }
                }
                Section {
                    Toggle(isOn: $offersDeleteForMe) {
                        SettingsRowText(
                            "Show \"Delete for Me\"",
                            detail: "Adds the option to delete messages you sent without deleting them for others")
                    }
                    .tint(theme.list.switchOn)
                }
                Section {
                    hideInAppSwitcherRow
                    blockScreenshotsRow
                }
                Section {
                    Toggle(isOn: $relayCalls) {
                        SettingsRowText(
                            "Always Relay Calls", detail: "The other person won't see your IP address. Calls may sound worse")
                    }
                    .tint(theme.list.switchOn)
                }
                Section {
                    Toggle(isOn: $sendsLinkPreviews) {
                        SettingsRowText("Send Link Previews", detail: "Attach a preview to links you send")
                    }
                    .tint(theme.list.switchOn)
                    Toggle(isOn: $linkPreviewsEnabled) {
                        SettingsRowText("Load Missing Previews", detail: "For links that arrive without one")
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
                        SettingsRowText("Pasted Links", detail: "Cleans links when you paste them")
                    }
                    .tint(theme.list.switchOn)
                    Toggle(isOn: $cleanReceivedLinks.animation()) {
                        SettingsRowText("Received Links", detail: "Cleans links in messages you receive")
                    }
                    .tint(theme.list.switchOn)
                    if cleanPastedLinks || cleanReceivedLinks {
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
                    Text("Remove Tracking")
                } footer: {
                    Text("Received messages are cleaned on this device only. The original stays in the message menu")
                }
                Section {
                    Toggle(isOn: $opensLinksInApp.animation()) {
                        SettingsRowText("In-App Browser", detail: "Turn off to use your default browser")
                    }
                    .tint(theme.list.switchOn)
                    // The default browser hands links to their apps itself, so the choice only applies inside Digues.
                    if opensLinksInApp {
                        Toggle(isOn: $opensLinksInApps) {
                            SettingsRowText("Open in Apps", detail: "Use the site's app")
                        }
                        .tint(theme.list.switchOn)
                    }
                } header: {
                    Text("Opening Links")
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .alert("Custom Filter List", isPresented: $editingFilter) {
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
            Text("Enter a filter list URL, or clear it to use the built-in rules")
        }
        .confirmationDialog(
            "Allow Screenshots?", isPresented: $confirmingDisableScreenshots, titleVisibility: .visible
        ) {
            Button("Allow Screenshots", role: .destructive) {
                screenshotBlocking.setPreference(.doNotBlockScreenshots)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "If allowed, screenshots can be taken in Digues and the app will appear in the App Switcher unless hidden separately."
            )
        }
        .alert("Block Screenshots is On", isPresented: $showingAppSwitcherLockedInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(
                "To protect your privacy, your screen is always hidden in the App Switcher when Block Screenshots is on. Turning off Block Screenshots will unlock this setting."
            )
        }
        .onDisappear { download?.cancel() }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Privacy and Security")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hideInAppSwitcherRow: some View {
        let locked = screenshotBlocking.isBlockingScreenshots
        return Toggle(
            isOn: Binding(
                get: { locked || hidesInAppSwitcher },
                set: { if !locked { hidesInAppSwitcher = $0 } }
            )
        ) {
            SettingsRowText("Hide in App Switcher", detail: "Blurs your chats when you leave Digues")
        }
        .tint(theme.list.switchOn)
        .disabled(locked)
        .overlay {
            if locked {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { showingAppSwitcherLockedInfo = true }
            }
        }
    }

    private var blockScreenshotsRow: some View {
        let isBlocking = screenshotBlocking.isBlockingScreenshots
        let isPaused = screenshotBlocking.preference == .doNotBlockScreenshotsForTenMinutes
        return Toggle(
            isOn: Binding(
                get: { isBlocking },
                set: { on in
                    if on {
                        screenshotBlocking.setPreference(.blockScreenshots)
                    } else {
                        confirmingDisableScreenshots = true
                    }
                }
            )
        ) {
            SettingsRowText(
                "Block Screenshots",
                detail: isPaused
                    ? "Off for 10 Minutes"
                    : "Prevent screenshots and screen recordings in Digues. This also hides your chats in the App Switcher.")
        }
        .tint(theme.list.switchOn)
    }

    /// Which rules clean pasted and received links; the spinner takes the value's place while a list downloads.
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
}
