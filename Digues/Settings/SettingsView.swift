import Chatmail
import PhotosUI
import SwiftUI
import UserNotifications

/// Own-profile Settings: glass QR / Edit buttons, centred 100pt avatar
/// header, inset grouped rows with 30pt icon squircles. Edit switches the same screen into edit mode in place.
struct SettingsView: View {
    let client: RPCClient
    let accountId: Int
    let events: EventDispatcher
    let chatListStore: ChatListStore
    let folderStore: ChatFolderStore
    @Environment(\.diguesTheme) private var theme
    @Environment(AppModel.self) private var model
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.tabRouter) private var router
    @Environment(\.openURL) private var openURL
    @Binding var profile: SettingsProfile
    /// Set when pushed from Chats (edge swipe, menu, or top button) so the navigation bar keeps its Back button uncluttered.
    var isPushed = false
    @State private var editing = false
    @State private var searching = false
    @State private var highlightedRowId: String?
    @State private var highlightResetTask: Task<Void, Never>?
    @State private var draftName = ""
    @State private var draftBio = ""
    /// The drafts as editing began: only fields changed from these are saved.
    @State private var original = (name: "", bio: "")
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var photo: PhotosPickerItem?
    @State private var photoSave: Task<Void, Never>?
    @State private var pickingPhoto = false
    @State private var headerScrolledAway = false
    @State private var scrolled = false
    /// The profile a swipe asked to remove, until the alert is answered.
    @State private var removal: Profile?
    @State private var removalInICloud = false
    @State private var removalHasRelayAccount = false
    @State private var removalCheckTask: Task<Void, Never>?
    @State private var language = AppLanguage.selected()
    @AppStorage(NotificationPreferences.enabledKey, store: NotificationPreferences.store) private var notificationsOn = true
    @AppStorage(DiguesHaptics.enabledKey, store: DiguesHaptics.store) private var hapticsEnabled = true
    /// Read here, not in Notifications, so that screen's first frame already has its warnings.
    @State private var notificationsDenied = false
    @State private var pushRelayState: ChatmailRelay.PushRelayState?
    @State private var pushRelayTransports: [String]?
    @State private var pushRelayPrimaryAddress: String?
    @State private var pushRelayRefreshTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // A negative top margin would do, but the list then drops the header row when pulled down.
        GeometryReader { proxy in
            ScrollViewReader { scrollProxy in
                List {
                    header
                    if editing { editSections } else { rows }
                }
                .contentMargins(
                    .top, max(0, proxy.safeAreaInsets.top + DiguesMetrics.Settings.listTopMargin), for: .scrollContent
                )
                .ignoresSafeArea(.container, edges: .top)
                .onChange(of: highlightedRowId) { _, rowId in
                    guard let rowId else { return }
                    withAnimation(.easeInOut(duration: 0.3)) {
                        scrollProxy.scrollTo(rowId, anchor: .center)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .labelStyle(.settingsRow)
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        // The list runs under the bar, whose blur would cover the avatar at rest.
        .scrollEdgeEffectHidden(!scrolled, for: .top)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top > DiguesMetrics.Settings.titleRevealOffset
        } action: { _, scrolled in
            withAnimation(.easeInOut(duration: 0.2)) { headerScrolledAway = scrolled }
        }
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.contentInsets.top > 0
        } action: {
            scrolled = $1
        }
        .navigationTitle(headerScrolledAway && !editing ? profile.name : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .rootTabBarHidden(editing || searching)
        .background {
            SettingsSearchHost(
                isPresented: searching,
                theme: theme,
                accountId: accountId,
                allItems: searching ? searchItems : [],
                onSelectItem: handleSearchSelection,
                onDismiss: { searching = false }
            )
            .frame(width: 0, height: 0)
        }
        .alert(
            Text("Remove \(removal?.address ?? "")?"),
            isPresented: Binding {
                removal != nil
            } set: {
                if !$0 { removal = nil }
            },
            presenting: removal
        ) { profile in
            Button("Remove from This iPhone", role: .destructive) {
                editing = false
                model.run(
                    LinkPrompt.Action(title: "") { [model] in
                        try await model.deleteAccount(profile.id)
                    })
            }
            if removalHasRelayAccount {
                Button("Delete Everywhere", role: .destructive) {
                    editing = false
                    model.run(
                        LinkPrompt.Action(title: "") { [model] in
                            try await model.deleteAccount(profile.id) { client, id in
                                try await PushToken.deleteRelayAccounts(client: client, accountId: id)
                            }
                        })
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            if removalHasRelayAccount, removalInICloud {
                Text(
                    "Delete Everywhere also deletes its messages on \(ChatmailRelay.pushDomain) and its iCloud backup. You can't undo either."
                )
            } else if removalHasRelayAccount {
                Text(
                    "Delete Everywhere also deletes its messages on \(ChatmailRelay.pushDomain). You can't undo either."
                )
            } else {
                Text(
                    "Deletes its chats, contacts and keys from this iPhone. Without a backup or another device, you can't get them back."
                )
            }
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            let previous = photoSave
            previous?.cancel()
            // Waits for an older save already past its checks, so the newest pick is the one core keeps.
            photoSave = Task {
                await previous?.value
                await setPhoto(item)
            }
        }
        .task {
            var loaded = await SettingsProfile.load(client, accountId: accountId)
            loaded.bio = loaded.bio ?? profile.bio
            profile = loaded
        }
        .onAppear { startPushRelayRefresh() }
        .onDisappear {
            pushRelayRefreshTask?.cancel()
            removalCheckTask?.cancel()
            highlightResetTask?.cancel()
        }
    }

    private func startPushRelayRefresh() {
        pushRelayRefreshTask?.cancel()
        pushRelayRefreshTask = Task {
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
    }

    private static func isRelayAddress(_ address: String) -> Bool {
        address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix("@\(ChatmailRelay.pushDomain)")
    }

    /// Reads the Keychain and transports once per tap so the alert's first frame already has its actions and text.
    private func confirmRemoval(_ profile: Profile) {
        removalCheckTask?.cancel()
        let inICloud = !profile.address.isEmpty && ICloudProfile.isSaved(profile.address)
        if Self.isRelayAddress(profile.address)
            || (profile.id == accountId && pushRelayTransports?.contains(where: Self.isRelayAddress) == true)
        {
            removalInICloud = inICloud
            removalHasRelayAccount = true
            removal = profile
            return
        }
        removalCheckTask = Task {
            let transports = (try? await client.listTransports(accountId: profile.id)) ?? []
            guard !Task.isCancelled else { return }
            removalInICloud = inICloud
            removalHasRelayAccount = transports.contains { Self.isRelayAddress($0.addr) }
            removal = profile
        }
    }

    // MARK: Header

    private var header: some View {
        Section {
            VStack(spacing: 0) {
                AvatarView(style: avatarStyle, name: profile.name, image: profile.avatar, size: DiguesMetrics.Settings.avatarSize)
                if editing {
                    Button(profile.avatar != nil ? "Change Photo" : "Set Photo") { pickingPhoto = true }
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                        .buttonStyle(.borderless)
                        .padding(.top, 14)
                        .transition(.opacity)
                } else {
                    ProfileTitle(profile: profile).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, DiguesMetrics.Settings.headerBottomPadding)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    private var avatarStyle: DiguesAvatarStyle {
        let gradient = DiguesAvatarPalette.gradient(for: accountId, coreColor: profile.color)
        return .initials(top: gradient.top, bottom: gradient.bottom)
    }

    // MARK: Rows

    @ViewBuilder
    private var rows: some View {
        Section {
            Button {
                pickingPhoto = true
            } label: {
                Label {
                    Text(profile.avatar != nil ? "Change Profile Photo" : "Set Profile Photo")
                        .font(DiguesTypography.listRowTitle).foregroundStyle(theme.accent)
                } icon: {
                    // The badges' width, so the title lines up with the rows below.
                    Image(systemName: "camera").font(.system(size: 20)).foregroundStyle(theme.accent)
                        .frame(width: DiguesMetrics.List.settingsIconSize)
                }
            }
            Button {
                router?.push(AddContactView(client: client, accountId: accountId))
            } label: {
                Label {
                    Text("Invite Someone")
                        .font(DiguesTypography.listRowTitle).foregroundStyle(theme.accent)
                } icon: {
                    Image(systemName: "person.badge.plus").font(.system(size: 20)).foregroundStyle(theme.accent)
                        .frame(width: DiguesMetrics.List.settingsIconSize)
                }
            }
        }
        ProfilesSection(accountId: accountId) { confirmRemoval($0) }
        Section {
            Toggle(
                isOn: Binding(
                    get: { appearance.settings.resolvedHomeMode == .modern },
                    set: { enabled in
                        appearance.settings.homeMode = enabled ? .modern : .classic
                    }
                )
            ) {
                Label {
                    Text("New Digues Design")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                } icon: {
                    SettingsIconBadge(systemName: "flask", color: .purple)
                }
            }
            .tint(theme.list.switchOn)
        } footer: {
            Text("Try the redesigned home screen and interface. You can switch back anytime.")
                .diguesSectionFooterStyle()
        }
        Section {
            // With one profile there is no Profiles section yet, so adding one starts here.
            if model.profiles.profiles.count < 2 {
                Button {
                    model.addProfile = AddProfileRequest()
                } label: {
                    SettingsRow(title: "Add Profile", icon: "plus", color: .blue)
                }
                .buttonStyle(.plain)
            }
            TabNavigationLink {
                AddSecondDeviceView(client: client, accountId: accountId, events: events)
            } label: {
                SettingsRow(title: "Link a Device", icon: "laptopcomputer.and.iphone", color: .green)
            }
            // Offering the profile to another device stops its network, and with it the call.
            .disabled(model.calls.call?.accountId == accountId)
            TabNavigationLink {
                BackupView(accountId: accountId, address: profile.address, events: events)
            } label: {
                BackupRow(address: profile.address)
            }
            ProfileConfigToggle(client: client, accountId: accountId, key: "bcc_self") {
                Label {
                    SettingsRowText(
                        "Send Copies to My Devices", detail: "Keep on if you use this profile on other devices")
                } icon: {
                    SettingsIconBadge(systemName: "arrow.triangle.2.circlepath", color: .blue)
                }
            }
            .id("settings.bccSelf")
            .listRowBackground(highlightedRowId == "settings.bccSelf" ? theme.list.highlightedBackground : nil)
        } header: {
            Text("Account").diguesSectionHeaderStyle()
        }
        Section {
            Toggle(isOn: Bindable(SyncPause.shared).isOn) {
                Label {
                    Text("Offline Mode").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                } icon: {
                    SettingsIconBadge(systemName: "airplane", color: .orange)
                }
            }
            .tint(theme.list.switchOn)
            .id("settings.offlineMode")
            .listRowBackground(highlightedRowId == "settings.offlineMode" ? theme.list.highlightedBackground : nil)
            TabNavigationLink {
                RelaysView(client: client, accountId: accountId, events: events)
            } label: {
                SettingsRow(
                    title: "Relays", icon: "server.rack", color: .teal, detail: profile.relayCount.map { $0.formatted() })
            }
            TabNavigationLink {
                ProxySettingsView(client: client, accountId: accountId)
            } label: {
                SettingsRow(title: "Proxy", icon: "network", color: .gray)
            }
        } header: {
            Text("Connection").diguesSectionHeaderStyle()
        }
        Section {
            TabNavigationLink {
                NotificationSettingsView(
                    client: client, accountId: accountId, deniedInSystem: notificationsDenied,
                    pushRelayState: pushRelayState ?? .notNeeded, pushRelayTransports: pushRelayTransports,
                    pushRelayPrimaryAddress: pushRelayPrimaryAddress)
            } label: {
                SettingsRow(
                    title: "Notifications", icon: "bell.badge.fill", color: .red,
                    detail: notificationStatusValue)
            }
            // Read again on coming back from iOS Settings.
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                notificationsDenied =
                    await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
                startPushRelayRefresh()
            }
            TabNavigationLink {
                PrivacySettingsView(client: client, accountId: accountId)
            } label: {
                SettingsRow(title: "Privacy and Security", icon: "hand.raised.fill", color: .blue)
            }
            TabNavigationLink {
                DataStorageView(client: client, accountId: accountId)
            } label: {
                SettingsRow(title: "Data and Storage", icon: "chart.pie.fill", color: .green)
            }
            TabNavigationLink {
                ChatFoldersSettingsView(folderStore: folderStore, chatListStore: chatListStore)
            } label: {
                SettingsRow(title: "Chat Folders", icon: "folder.fill", color: .blue)
            }
        } header: {
            Text("Chats").diguesSectionHeaderStyle()
        }
        Section {
            TabNavigationLink {
                appearanceDestination
            } label: {
                SettingsRow(title: "Appearance", icon: "paintbrush.fill", color: .cyan)
            }
            if appearance.settings.resolvedHomeMode == .modern {
                TabNavigationLink {
                    HomeNavigationView()
                } label: {
                    SettingsRow(title: "Home & Navigation", icon: "rectangle.3.group", color: .indigo)
                }
                TabNavigationLink {
                    ChatLayoutView()
                } label: {
                    SettingsRow(title: "Chat Layout", icon: "bubble.left.and.text.bubble.right.fill", color: .teal)
                }
            }
            TabNavigationLink {
                StickerSettingsView()
            } label: {
                SettingsRow(title: "Stickers and GIFs", icon: "face.smiling.inverse", color: .indigo)
            }
            // Scanned before the screen opens, so its first frame has the packs.
            .onAppear { StickerLibrary.shared.reload() }
            TabNavigationLink {
                AttachmentBarSettingsView(client: client, accountId: accountId)
            } label: {
                SettingsRow(title: "Attachment Bar", icon: "paperclip", color: .orange, detail: attachmentBarValue)
            }
        } header: {
            Text("Personalization").diguesSectionHeaderStyle()
        }
        Section {
            Toggle(isOn: $hapticsEnabled) {
                Label {
                    Text("Haptic Feedback").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                } icon: {
                    SettingsIconBadge(systemName: "hand.tap.fill", color: .custom(Color(hex: 0xFF2D55)))
                }
            }
            .tint(theme.list.switchOn)
            .id("settings.haptics")
            .listRowBackground(highlightedRowId == "settings.haptics" ? theme.list.highlightedBackground : nil)
            TabNavigationLink {
                PowerSavingView()
            } label: {
                SettingsRow(title: "Power Saving", icon: "bolt.fill", color: .red, detail: powerSavingValue)
            }
            TabNavigationLink {
                LanguageSettingsView()
            } label: {
                SettingsRow(
                    title: "Language", icon: "globe", color: .purple,
                    detail: AppLanguage.all.first { $0.code == language }?.name
                        ?? String(localized: "System", comment: "Language choice: follow the iPhone's language"))
            }
            // The choice is stored outside the app's observed state; read it again when the screen comes back.
            .onAppear { language = AppLanguage.selected() }
            TabNavigationLink {
                VoiceTranscriptionSettingsView()
            } label: {
                SettingsRow(
                    title: "Voice & Transcription", icon: "waveform", color: .indigo,
                    detail: TranscriptionSettings.shared.summaryDetail)
            }
        } header: {
            Text("General").diguesSectionHeaderStyle()
        }
        Section {
            SettingsExternalLinkRow(title: "Report a Problem", icon: "ladybug.fill", color: .red) {
                if let url = Self.bugReportURL { openURL(url) }
            }
            SettingsExternalLinkRow(title: "Privacy Policy", icon: "hand.raised.fill", color: .gray) {
                openURL(Self.privacyPolicyURL)
            }
            SettingsExternalLinkRow(title: "Star on GitHub", icon: "star.fill", color: .orange) {
                openURL(Self.repositoryURL)
            }
            SettingsExternalLinkRow(title: "Rate on the App Store", icon: "star.bubble.fill", color: .indigo) {
                openURL(Self.reviewURL)
            }
            ShareLink(item: Self.websiteURL) {
                SettingsRow(title: "Share Digues", icon: "square.and.arrow.up", color: .blue)
            }
            .buttonStyle(.plain)
        } header: {
            Text("About").diguesSectionHeaderStyle()
        } footer: {
            SettingsVersionFooter()
        }
    }

    private static let websiteURL = URL(string: "https://digues.me")!
    static let privacyPolicyURL = URL(string: "https://digues.me/privacy/")!
    private static let repositoryURL = URL(string: "https://github.com/mguellsegarra/digues")!
    private static let reviewURL = URL(string: "https://apps.apple.com/app/id6840887960?action=write-review")!

    private static var bugReportURL: URL? {
        var components = URLComponents(string: "https://github.com/mguellsegarra/digues/issues/new")
        let body = """
            **App:** \(SettingsProfile.versionLine)
            **System:** iOS \(UIDevice.current.systemVersion)

            **What happened:**

            """
        components?.queryItems = [URLQueryItem(name: "body", value: body)]
        return components?.url
    }

    private var notificationStatusValue: String? {
        if !notificationsOn || notificationsDenied { return String(localized: "Off") }
        guard let pushRelayState else { return nil }
        if pushRelayState != .notNeeded { return String(localized: "Needs Setup") }
        return String(localized: "On")
    }

    private var attachmentBarValue: String {
        AttachmentBar.shared.entries.map(\.displayName)
            .formatted(.list(type: .and, width: .narrow))
    }

    @ViewBuilder
    private var editSections: some View {
        Section {
            TextField("Name", text: $draftName)
                .font(DiguesTypography.listRowTitle)
                .textContentType(.name)
                .autocorrectionDisabled()
                .submitLabel(.done)
        } footer: {
            Text("Shown to the people you chat with").diguesSectionFooterStyle()
        }
        Section {
            TextField("Bio", text: $draftBio, axis: .vertical)
                .font(DiguesTypography.listRowTitle)
                .lineLimit(1...5)
        } footer: {
            Text("Shown in your profile").diguesSectionFooterStyle()
        }
        if let saveError {
            Section { Text(saveError).font(DiguesTypography.listSectionFooter).foregroundStyle(theme.list.destructive) }
        }
        Section {
            Button("Remove Profile", role: .destructive) {
                if let current = model.profiles.profiles.first(where: { $0.id == accountId }) {
                    confirmRemoval(current)
                }
            }
            .font(DiguesTypography.listRowTitle)
            .disabled(isSaving || model.isSettingUp)
        } footer: {
            Text(
                "Deletes this profile from this iPhone. Without a backup or another device, you can't get it back."
            )
            .diguesSectionFooterStyle()
        }
    }

    private var powerSavingValue: String {
        switch PowerSaving.shared.threshold {
        case ...0: PowerSaving.shared.followLowPowerMode ? String(localized: "Low Power Mode") : String(localized: "Off")
        case 100...: String(localized: "Always")
        default: String(localized: "Below \(PowerSaving.shared.threshold)%")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        let isModern = appearance.settings.resolvedHomeMode == .modern
        if editing {
            ToolbarItem(placement: .topBarLeading) {
                if isModern {
                    Button("Cancel") { withAnimation(DiguesMotion.settingsEdit) { editing = false } }
                        .font(DiguesTypography.navButton)
                        .foregroundStyle(isSaving ? theme.chrome.navBarDisabledText : theme.chrome.navBarPrimaryText)
                        .disabled(isSaving)
                } else {
                    Button("Cancel") { withAnimation(DiguesMotion.settingsEdit) { editing = false } }
                        .disabled(isSaving)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                let doneDisabled = draftName.trimmingCharacters(in: .whitespaces).isEmpty || isSaving
                if isModern {
                    Button("Done", action: save)
                        .font(DiguesTypography.navButtonPrimary)
                        .foregroundStyle(doneDisabled ? theme.chrome.navBarDisabledText : theme.accent)
                        .disabled(doneDisabled)
                } else {
                    Button("Done", action: save)
                        .fontWeight(.semibold)
                        .disabled(doneDisabled)
                }
            }
        } else {
            if !isPushed {
                ToolbarItem(placement: .topBarLeading) {
                    if isModern {
                        Button {
                            router?.push(AddContactView(client: client, accountId: accountId))
                        } label: {
                            Image(systemName: "qrcode")
                                .foregroundStyle(theme.chrome.navBarPrimaryText)
                        }
                        .accessibilityLabel("Add Contact")
                    } else {
                        Button("Add Contact", systemImage: "qrcode") {
                            router?.push(AddContactView(client: client, accountId: accountId))
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    searching = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(isModern ? theme.chrome.navBarPrimaryText : .primary)
                }
                .accessibilityLabel("Search")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                if isModern {
                    Button {
                        beginEditing()
                    } label: {
                        Image(systemName: "pencil")
                            .foregroundStyle(theme.chrome.navBarPrimaryText)
                    }
                    .accessibilityLabel("Edit")
                } else {
                    Button("Edit") {
                        beginEditing()
                    }
                }
            }
        }
    }

    private func beginEditing() {
        original = (profile.name, profile.bio ?? "")
        (draftName, draftBio) = original
        saveError = nil
        withAnimation(DiguesMotion.settingsEdit) { editing = true }
    }

    @ViewBuilder
    private var appearanceDestination: some View {
        if appearance.settings.resolvedHomeMode == .modern {
            ModernAppearanceView()
        } else {
            AppearanceSettingsView(profile: profile)
        }
    }

    private var searchItems: [SettingsSearchItem] {
        SettingsSearchEngine.catalog(
            hasAvatar: profile.avatar != nil,
            canLinkDevice: model.calls.call?.accountId != accountId,
            isModernMode: appearance.settings.resolvedHomeMode == .modern
        )
    }

    private func focusSettingsRow(_ id: String) {
        searching = false
        highlightedRowId = id
        highlightResetTask?.cancel()
        highlightResetTask = Task {
            do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
            withAnimation(.easeOut(duration: 0.35)) {
                if highlightedRowId == id { highlightedRowId = nil }
            }
        }
    }

    private func handleSearchSelection(_ item: SettingsSearchItem) {
        switch item.action {
        case .editProfile:
            searching = false
            beginEditing()
        case .changeProfilePhoto:
            searching = false
            pickingPhoto = true
        case .addContactQR:
            router?.push(AddContactView(client: client, accountId: accountId))
        case .addProfile:
            searching = false
            model.addProfile = AddProfileRequest()
        case .linkDevice:
            router?.push(AddSecondDeviceView(client: client, accountId: accountId, events: events))
        case .backup:
            router?.push(BackupView(accountId: accountId, address: profile.address, events: events))
        case .sendCopiesToMyDevices:
            focusSettingsRow("settings.bccSelf")
        case .relays:
            router?.push(RelaysView(client: client, accountId: accountId, events: events))
        case .proxy:
            router?.push(ProxySettingsView(client: client, accountId: accountId))
        case .offlineMode:
            focusSettingsRow("settings.offlineMode")
        case .haptics:
            focusSettingsRow("settings.haptics")
        case .notifications:
            router?.push(
                NotificationSettingsView(
                    client: client, accountId: accountId, deniedInSystem: notificationsDenied,
                    pushRelayState: pushRelayState ?? .notNeeded, pushRelayTransports: pushRelayTransports,
                    pushRelayPrimaryAddress: pushRelayPrimaryAddress))
        case .privacy:
            router?.push(PrivacySettingsView(client: client, accountId: accountId))
        case .blockedContacts:
            router?.push(BlockedContactsView(client: client, accountId: accountId))
        case .dataStorage:
            router?.push(DataStorageView(client: client, accountId: accountId))
        case .storageUsage:
            router?.push(StorageView(settings: DataStorageSettings(client: client, accountId: accountId)))
        case .chatFolders:
            router?.push(ChatFoldersSettingsView(folderStore: folderStore, chatListStore: chatListStore))
        case .appearance:
            router?.push(appearanceDestination)
        case .homeNavigation:
            router?.push(HomeNavigationView())
        case .chatLayout:
            router?.push(ChatLayoutView())
        case .chatThemes:
            router?.push(ChatThemesView())
        case .editCurrentTheme:
            router?.push(ChatThemesView(initialEditor: .edit))
        case .createNewTheme:
            router?.push(ChatThemesView(initialEditor: .create))
        case .chatWallpaper:
            if appearance.settings.resolvedHomeMode == .modern {
                router?.push(appearanceDestination)
            } else {
                router?.push(ChatBackgroundView())
            }
        case .autoNightMode:
            router?.push(AutoNightModeView())
        case .textSize:
            router?.push(MessageAppearanceEditor(kind: .textSize))
        case .messageCorners:
            router?.push(MessageAppearanceEditor(kind: .corners))
        case .stickers:
            StickerLibrary.shared.reload()
            router?.push(StickerSettingsView())
        case .attachmentBar:
            router?.push(AttachmentBarSettingsView(client: client, accountId: accountId))
        case .appCatalog:
            router?.push(AppCatalogSettingsView(client: client, accountId: accountId))
        case .powerSaving:
            router?.push(PowerSavingView())
        case .language:
            router?.push(LanguageSettingsView())
        case .selectLanguage(let code):
            AppLanguage.select(code)
            language = AppLanguage.selected()
            router?.push(LanguageSettingsView())
        case .voiceTranscription:
            router?.push(VoiceTranscriptionSettingsView())
        case .reportProblem:
            searching = false
            if let url = Self.bugReportURL { openURL(url) }
        case .privacyPolicy:
            searching = false
            openURL(Self.privacyPolicyURL)
        case .starOnGitHub:
            searching = false
            openURL(Self.repositoryURL)
        case .rateApp:
            searching = false
            openURL(Self.reviewURL)
        case .shareDigues:
            searching = false
            guard let presenter = UIApplication.shared.topViewController else { return }
            let sheet = UIActivityViewController(activityItems: [Self.websiteURL], applicationActivities: nil)
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(
                    x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
            presenter.present(sheet, animated: true)
        }
    }

    // MARK: Actions

    private func save() {
        let newName = draftName == original.name ? nil : draftName.trimmingCharacters(in: .whitespaces)
        let newBio = draftBio == original.bio ? nil : draftBio.trimmingCharacters(in: .whitespacesAndNewlines)
        var changes: [String: String?] = [:]
        if let newName { changes["displayname"] = newName }
        if let newBio { changes["selfstatus"] = newBio }
        isSaving = true
        saveError = nil
        Task {
            defer { isSaving = false }
            do {
                if !changes.isEmpty { try await client.batchSetConfig(accountId: accountId, config: changes) }
            } catch {
                // The editor stays open with the draft so nothing typed is lost.
                saveError = String(localized: "Couldn't save your profile: \(error.localizedDescription)")
                return
            }
            withAnimation(DiguesMotion.settingsEdit) {
                profile.name = newName ?? profile.name
                profile.bio = newBio ?? profile.bio
                editing = false
            }
        }
    }

    private func setPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let url = await Self.writeAvatar(data) else {
            return
        }
        guard !Task.isCancelled else {
            await Self.remove(url)
            return
        }
        do {
            // Core copies the file into its blob dir and scales it.
            try await client.setConfig(accountId: accountId, key: "selfavatar", value: url.path)
            await Self.remove(url)
        } catch {
            await Self.remove(url)
            saveError = String(localized: "Couldn't save your profile: \(error.localizedDescription)")
            return
        }
        // A failed read keeps the picture shown; the next load brings the new one.
        guard let saved = try? await client.getContact(accountId: accountId, contactId: 1), !Task.isCancelled else { return }
        profile.avatar = saved.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }
    }

    @concurrent static func writeAvatar(_ data: Data) async -> URL? {
        guard let image = UIImage(data: data) else { return nil }
        return await writeAvatar(image)
    }

    @concurrent static func writeAvatar(_ image: UIImage) async -> URL? {
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selfavatar-\(UUID().uuidString).jpg")
        do { try jpeg.write(to: url, options: .completeFileProtection) } catch { return nil }
        return url
    }

    @concurrent static func remove(_ url: URL) async { try? FileManager.default.removeItem(at: url) }
}

/// At the accessibility sizes the system label moves a wrapped title under the icon; this keeps it beside the icon.
struct SettingsRowLabelStyle: LabelStyle {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeBody(configuration: Configuration) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            // The system label's gap at these sizes, so these rows line up with a switch's label.
            HStack(spacing: 23) {
                configuration.icon
                configuration.title.alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            }
        } else {
            Label(configuration)
        }
    }
}

extension LabelStyle where Self == SettingsRowLabelStyle {
    static var settingsRow: SettingsRowLabelStyle { SettingsRowLabelStyle() }
}

/// One settings row: 30pt squircle icon, 17pt title, optional detail value.
struct SettingsRow: View {
    /// Sendable, unlike a string key, so picker labels can build a row outside the main actor.
    let title: LocalizedStringResource
    let icon: String
    let color: SettingsIconColor
    var detail: String?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 0) {
            Label {
                // At the accessibility sizes the value goes under the title, which then keeps its words whole.
                if dynamicTypeSize.isAccessibilitySize, let detail {
                    VStack(alignment: .leading, spacing: 2) {
                        titleText
                        detailText(detail)
                    }
                } else {
                    titleText
                }
            } icon: {
                SettingsIconBadge(systemName: icon, color: color)
            }
            Spacer(minLength: 8)
            if !dynamicTypeSize.isAccessibilitySize, let detail { detailText(detail) }
        }
        .contentShape(Rectangle())
    }

    private var titleText: some View {
        Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
    }

    private func detailText(_ detail: String) -> some View {
        Text(detail).font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
    }
}

/// Settings row that opens an external URL, with a subtle trailing arrow instead of a disclosure chevron.
private struct SettingsExternalLinkRow: View {
    let title: LocalizedStringResource
    let icon: String
    let color: SettingsIconColor
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                SettingsRow(title: title, icon: icon, color: color)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.list.disclosureChevron)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Small Minai mascot and tappable version line at the bottom of Settings.
private struct SettingsVersionFooter: View {
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 8) {
            Image(decorative: "SettingsMinaiMail")
                .resizable()
                .scaledToFit()
                .frame(height: DiguesMetrics.Settings.footerMascotHeight)
            Button {
                copyVersion()
            } label: {
                Text(copied ? String(localized: "Copied") : SettingsProfile.versionLine)
                    .font(DiguesTypography.listSectionFooter)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel(copied ? Text("Copied") : Text(verbatim: SettingsProfile.versionLine))
            .accessibilityHint(Text("Copies the version to the clipboard"))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, DiguesMetrics.Settings.footerBottomPadding)
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
    }

    private func copyVersion() {
        SystemActions.copy(SettingsProfile.versionLine)
        DiguesHaptics.tap()
        copied = true
        resetTask?.cancel()
        resetTask = Task {
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = false
        }
    }
}

/// Backup, with the most recent date across iCloud and manual file backups; refreshed on appear and after iCloud runs.
private struct BackupRow: View {
    let address: String
    @Environment(AppModel.self) private var model
    @State private var detail: String
    @State private var hasError: Bool

    init(address: String) {
        self.address = address
        let snapshot = Self.read(address: address)
        _detail = State(initialValue: snapshot.detail)
        _hasError = State(initialValue: snapshot.hasError)
    }

    var body: some View {
        HStack(spacing: 6) {
            SettingsRow(title: "Backup", icon: "externaldrive.fill", color: .orange, detail: hasError ? nil : detail)
            if hasError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityLabel(Text("Backup failed"))
            }
        }
        .onAppear { reload() }
        .onChange(of: model.iCloudBackupRevision) { _, _ in reload() }
    }

    private func reload() {
        let snapshot = Self.read(address: address)
        detail = snapshot.detail
        hasError = snapshot.hasError
    }

    private static func read(address: String) -> (detail: String, hasError: Bool) {
        guard !address.isEmpty else { return (String(localized: "Off"), false) }
        let saved = ICloudProfile.load(address)
        let status = ICloudProfile.localStatus(for: address)
        if saved != nil, status.lastError != nil {
            return ("", true)
        }
        let iCloudDate = saved.flatMap { $0.hasValidBackupDate ? $0.updatedAt : nil }
        let fileDate = RecoveryKey.lastBackup(for: address)
        let latest = [iCloudDate, fileDate].compactMap(\.self).max()
        if let latest {
            return (ICloudProfile.formattedBackupDate(latest, includeTime: false), false)
        }
        return (String(localized: "Off"), false)
    }
}

/// A row's title with a line on what it does, such as a switch's explanation.
struct SettingsRowText: View {
    let title: Text
    let detail: Text
    var titleColor: Color?
    @Environment(\.diguesTheme) private var theme

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey, titleColor: Color? = nil) {
        self.init(title: Text(title), detail: Text(detail), titleColor: titleColor)
    }

    init(title: Text, detail: Text, titleColor: Color? = nil) {
        self.title = title
        self.detail = detail
        self.titleColor = titleColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.font(DiguesTypography.listRowTitle).foregroundStyle(titleColor ?? theme.list.primaryText)
            detail.font(DiguesTypography.contactSubtitle).foregroundStyle(theme.list.secondaryText)
        }
    }
}

/// A row that opens a choice: its title and the current value in grey. `TabNavigationLink` adds the chevron.
struct SettingsValueRow: View {
    let title: LocalizedStringKey
    let value: String
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let title = Text(title).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
        let value = Text(value).font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
        // At the accessibility sizes the value goes under the title, like `SettingsRow`.
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                title
                value
            }
        } else {
            HStack(spacing: 0) {
                title
                Spacer(minLength: 8)
                value
            }
        }
    }
}

/// A settings row that opens a native menu picker. In Modern mode it renders the selected value with
/// the active Digues font; in Classic mode it delegates to the standard system `Picker`.
struct SettingsMenuPickerRow<SelectionValue: Hashable, Content: View>: View {
    let title: LocalizedStringKey
    let value: String
    @Binding var selection: SelectionValue
    @ViewBuilder let content: () -> Content
    @Environment(\.diguesTheme) private var theme
    @Environment(\.modernFontFamily) private var modernFontFamily
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if modernFontFamily == nil {
            Picker(selection: $selection, content: content) {
                Text(title)
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.list.primaryText)
            }
        } else {
            let titleView = Text(title)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(isEnabled ? theme.list.primaryText : theme.list.secondaryText)
                .accessibilityHidden(true)
            let menu = Menu {
                Picker(title, selection: $selection, content: content)
            } label: {
                HStack(spacing: 4) {
                    Text(value)
                        .font(DiguesTypography.listRowDetail)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(isEnabled ? theme.accent : theme.list.secondaryText)
            }
            .accessibilityLabel(title)
            .accessibilityValue(value)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    titleView
                    menu
                }
            } else {
                HStack(spacing: 8) {
                    titleView
                    Spacer(minLength: 8)
                    menu
                }
            }
        }
    }
}

/// Name and bio under the own avatar; the relay addresses live in Relays.
private struct ProfileTitle: View {
    let profile: SettingsProfile
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Text(profile.name)
                .font(DiguesTypography.settingsName)
                .foregroundStyle(theme.list.primaryText)
                .lineLimit(1)
                .padding(.top, 11)
            if let bio = profile.bio, !bio.isEmpty {
                Text(MessageLinks.attributed(bio))
                    .font(DiguesTypography.settingsSubtitle)
                    .foregroundStyle(theme.list.primaryText)
                    .tint(theme.accent)
                    .padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
    }
}

/// A switch for one of the active profile's core settings ("1" or "0"). Disabled until read, so it never shows a guess;
/// a failed save says why and shows what core kept.
struct ProfileConfigToggle<Label: View>: View {
    let client: RPCClient
    let accountId: Int
    let key: String
    /// For a setting core stores the other way round, such as `ui.mute_mentions_if_muted`.
    var inverted = false
    @ViewBuilder let label: () -> Label
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var isOn: Bool?

    var body: some View {
        Toggle(
            isOn: Binding {
                isOn ?? false
            } set: {
                save($0)
            }, label: label
        )
        .tint(theme.list.switchOn)
        .disabled(isOn == nil)
        .task(id: accountId) { await load() }
    }

    private func load() async {
        do {
            let value = try await client.getConfig(accountId: accountId, key: key)
            guard !Task.isCancelled else { return }
            isOn = (value == "1") != inverted
        } catch {
            // The switch keeps what it showed, disabled before the first read: there is nothing true to show.
        }
    }

    private func save(_ on: Bool) {
        isOn = on
        model.run(
            LinkPrompt.Action(title: "") { [client, accountId, key, inverted] in
                do {
                    try await client.setConfig(accountId: accountId, key: key, value: on != inverted ? "1" : "0")
                } catch {
                    await load()
                    throw error
                }
            })
    }
}
