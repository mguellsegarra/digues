import Chatmail
import SwiftUI
import UserNotifications

/// Settings → Notifications: how Digues alerts you, and who can ring you. Mentions and calls belong to the active profile.
struct NotificationSettingsView: View {
    let client: RPCClient
    let accountId: Int
    @AppStorage(NotificationPreferences.enabledKey, store: NotificationPreferences.store) private var enabled = true
    @AppStorage(NotificationPreferences.showPreviewKey, store: NotificationPreferences.store) private var showsPreview = true
    @AppStorage(ChatLockPreferences.notificationLevelKey, store: ChatLockPreferences.store) private var lockedChatsLevelRaw = ""
    @AppStorage(NotificationPreferences.playSoundKey, store: NotificationPreferences.store) private var playsSound = true
    @AppStorage(NotificationPreferences.showBadgeKey, store: NotificationPreferences.store) private var showsBadge = true
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @State private var deniedInSystem: Bool
    /// Core's `who_can_call_me`: 0 everybody, 1 contacts, 2 nobody. nil until read.
    @State private var whoCanCall: Int?
    @State private var updatingLockedLevel = false
    @State private var updatingShowsPreview = false
    @State private var pushRelayState: ChatmailRelay.PushRelayState
    @State private var pushRelayTransports: [String]?
    @State private var pushRelayPrimaryAddress: String?
    @State private var showPushRelaySheet = false
    @State private var pushToggleTask: Task<Void, Never>?

    init(
        client: RPCClient,
        accountId: Int,
        deniedInSystem: Bool,
        pushRelayState: ChatmailRelay.PushRelayState = .notNeeded,
        pushRelayTransports: [String]? = nil,
        pushRelayPrimaryAddress: String? = nil
    ) {
        self.client = client
        self.accountId = accountId
        _deniedInSystem = State(initialValue: deniedInSystem)
        _pushRelayState = State(initialValue: pushRelayState)
        _pushRelayTransports = State(initialValue: pushRelayTransports)
        _pushRelayPrimaryAddress = State(initialValue: pushRelayPrimaryAddress)
    }

    var body: some View {
        List {
            Group {
                if deniedInSystem {
                    Section {
                        Button(action: openSystemSettings) {
                            SettingsRowText(
                                "Notifications Are Off", detail: "Allow them in iOS Settings to get alerts for new messages",
                                titleColor: theme.list.destructive)
                        }
                    }
                }
                if pushRelayState != .notNeeded {
                    Section {
                        Button {
                            showPushRelaySheet = true
                        } label: {
                            SettingsRowText(
                                "Add chat.digues.me for Notifications",
                                detail: "Needed to receive push alerts on this iPhone",
                                titleColor: theme.accent)
                        }
                    }
                }
                Section {
                    Toggle(isOn: $enabled.animation()) {
                        Text("Show Notifications").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                    }
                    .tint(theme.list.switchOn)
                }
                Section {
                    Toggle(
                        isOn: Binding(get: { showsPreview }, set: saveShowsPreview)
                    ) {
                        SettingsRowText("Show Preview", detail: "Sender and message text")
                    }
                    .tint(theme.list.switchOn)
                    .disabled(!enabled || updatingShowsPreview)
                    Picker(
                        selection: Binding(
                            get: {
                                showsPreview
                                    ? ChatLockPreferences.defaultNotificationLevel(from: lockedChatsLevelRaw)
                                    : .hidden
                            },
                            set: saveLockedChatsLevel
                        )
                    ) {
                        ForEach(LockedChatNotificationLevel.allCases.reversed(), id: \.self) { level in
                            Text(level.localizedTitle).tag(level)
                        }
                    } label: {
                        Text("Locked Chats").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                    }
                    .disabled(!enabled || !showsPreview || updatingLockedLevel)
                    Toggle(isOn: $playsSound) {
                        Text("Sound").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                    }
                    .tint(theme.list.switchOn)
                    .disabled(!enabled)
                    Toggle(isOn: $showsBadge) {
                        SettingsRowText("Badge", detail: "Unread count on the app icon")
                    }
                    .tint(theme.list.switchOn)
                    .disabled(!enabled)
                } header: {
                    Text("Messages")
                } footer: {
                    if !showsPreview {
                        Text("Locked chats show no details while Show Preview is off")
                    } else {
                        Text("You can change this for each locked chat in its info")
                    }
                }
                Section {
                    ProfileConfigToggle(client: client, accountId: accountId, key: "ui.mute_mentions_if_muted", inverted: true) {
                        SettingsRowText(
                            "Replies and Mentions in Muted Groups", detail: "Notify when someone replies to or mentions you")
                    }
                    .disabled(!enabled)
                } header: {
                    Text("Groups")
                }
                Section {
                    Picker(selection: Binding(get: { whoCanCall ?? 1 }, set: saveWhoCanCall)) {
                        Text("Everybody").tag(0)
                        Text("My Contacts").tag(1)
                        Text("Nobody").tag(2)
                    } label: {
                        Text("Who Can Call Me").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                    }
                    .disabled(whoCanCall == nil)
                } header: {
                    Text("Calls")
                } footer: {
                    Text("Everybody includes people whose chat you haven't accepted yet")
                }
                Section {
                    Button(action: openSystemSettings) {
                        HStack {
                            Text("iOS Notification Settings").font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                            Spacer()
                            Image(systemName: "arrow.up.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } footer: {
                    Text("Banners, Lock Screen and Focus are set in iOS Settings")
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: accountId) {
            await loadWhoCanCall()
            await loadPushRelayState()
        }
        .sheet(isPresented: $showPushRelaySheet, onDismiss: { Task { await loadPushRelayState() } }) {
            PushRelaySheet(
                client: client,
                accountId: accountId,
                initialState: pushRelayState,
                initialTransports: pushRelayTransports,
                initialPrimaryAddress: pushRelayPrimaryAddress,
                isAutomatic: false
            )
        }
        .onChange(of: enabled) { _, isEnabled in
            let previous = pushToggleTask
            pushToggleTask = Task {
                await previous?.value
                if isEnabled {
                    guard NotificationPreferences.isEnabled(), model.notificationsAuthorized else { return }
                    PushToken.needsRelayReconnect = true
                    UIApplication.shared.registerForRemoteNotifications()
                } else {
                    PushToken.needsRelayReconnect = false
                    UIApplication.shared.unregisterForRemoteNotifications()
                    await PushToken.unregisterAllDirectRelayTokens(client: client)
                    if NotificationPreferences.isEnabled(), model.notificationsAuthorized {
                        PushToken.needsRelayReconnect = true
                        UIApplication.shared.registerForRemoteNotifications()
                    }
                }
            }
        }
        // Read again on coming back from iOS Settings.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            deniedInSystem = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        }
    }

    private func loadWhoCanCall() async {
        do {
            let value = try await client.getConfig(accountId: accountId, key: "who_can_call_me")
            guard !Task.isCancelled else { return }
            whoCanCall = Int(value ?? "") ?? 1
        } catch {
            // The picker keeps what it showed, disabled before the first read: there is nothing true to show.
        }
    }

    private func saveWhoCanCall(_ value: Int) {
        whoCanCall = value
        model.run(
            LinkPrompt.Action(title: "") { [client, accountId] in
                do {
                    try await client.setConfig(accountId: accountId, key: "who_can_call_me", value: String(value))
                } catch {
                    await loadWhoCanCall()
                    throw error
                }
            })
    }

    private func loadPushRelayState() async {
        if let transports = try? await client.listTransports(accountId: accountId), !Task.isCancelled {
            let addresses = transports.map(\.addr)
            pushRelayTransports = addresses
            pushRelayState = ChatmailRelay.pushRelayState(for: addresses)
        }
        if let primary = try? await client.getConfig(accountId: accountId, key: "configured_addr"),
            !Task.isCancelled
        {
            let trimmed = primary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { pushRelayPrimaryAddress = trimmed }
        }
    }

    private func saveShowsPreview(_ show: Bool) {
        guard !updatingShowsPreview, show != showsPreview else { return }
        updatingShowsPreview = true
        Task {
            defer { updatingShowsPreview = false }
            _ = await model.setNotificationPreviewsEnabled(show)
        }
    }

    private func saveLockedChatsLevel(_ level: LockedChatNotificationLevel) {
        let current = ChatLockPreferences.defaultNotificationLevel(from: lockedChatsLevelRaw)
        guard !updatingLockedLevel, level != current else { return }
        updatingLockedLevel = true
        Task {
            defer { updatingLockedLevel = false }
            if await model.setLockedChatsNotificationLevel(level) {
                DiguesHaptics.tap()
            }
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }
}
