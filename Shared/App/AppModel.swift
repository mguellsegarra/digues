import Chatmail
import SwiftUI
import UserNotifications

/// Owns the core session and the selected profile.
@MainActor @Observable
final class AppModel {
    enum Phase: Equatable {
        case starting
        case onboarding
        case ready(accountId: Int)
        case failed(String)
    }

    private(set) var phase: Phase = .starting {
        didSet {
            if case .ready(let accountId) = phase { screens.select(accountId: accountId) }
            TrackingFilterStore.shared.accountChanged(model: self)
        }
    }
    #if os(iOS)
        var notificationsAuthorized = false
    #endif
    private var activeAccountId: Int? { if case .ready(let id) = phase { id } else { nil } }
    private(set) var session: CoreSession?
    /// nil until a scene reports it.
    private(set) var scenePhase: ScenePhase?
    /// Whether core's network was last started; the share extension leaves its sending to it (ShareHandoff).
    private(set) var isIORunning = false
    /// Incremented when the network starts, once no extension is still writing to the profiles: its messages bring no
    /// events here, so the chat lists read every chat again.
    private(set) var ioStarts = 0
    /// Concurrent callers share the same core startup.
    private var startTask: Task<Void, Never>?
    private let ioReconciler = Coalescer()
    /// Profiles whose proxy changed, reconnected by the next network start.
    @ObservationIgnored private var reconnecting: Set<Int> = []
    /// Account being onboarded, kept so a retry resumes it instead of creating another profile.
    private var pendingAccountId: Int?
    /// Confirmation for an opened link or scanned QR (AppModel+Links), shown by RootView.
    var linkPrompt: LinkPrompt?
    /// Chat a link asked to open; the chat list of its profile pushes it and clears it.
    var chatToOpen: PendingChat?
    /// Last chat requested via `requestOpenChat`, retained so observers don't race `chatToOpen` clearing.
    private(set) var lastRequestedChat: PendingChat?
    /// Monotonic counter incremented on every `requestOpenChat`, even for the same chat twice.
    private(set) var openChatSequence = 0
    /// Called on macOS when a clicked notification needs the main window brought forward.
    @ObservationIgnored var onActivateForNotification: (() -> Void)?
    /// One profile operation at a time: setup, switching and removal all move core's selected account.
    private(set) var isSettingUp = false
    /// Account currently running an iCloud Backup through `backUpToICloud(accountId:)`.
    private(set) var iCloudBackupAccountId: Int?
    /// Incremented whenever an iCloud Backup finishes, fails, or is removed so Settings views refresh.
    private(set) var iCloudBackupRevision = 0
    @ObservationIgnored private var iCloudRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var iCloudRefreshToken: UUID?
    /// The account a setup is configuring, so Cancel can stop it.
    private var settingUpAccountId: Int?
    let profiles = ProfileStore()
    /// What each app does on screen around a profile change.
    let screens = ProfileScreens()
    /// Messages waiting for their notification, posted one at a time by `notificationQueue`.
    @ObservationIgnored var pendingNotifications: [NotificationJob] = []
    @ObservationIgnored var notificationQueue: Task<Void, Never>?
    #if os(iOS)
        /// Chains background network delivery of quick notification replies so two sends don't contend on `CoreIOLock`.
        @ObservationIgnored var replyDeliveryTask: Task<Void, Never>?
    #endif
    /// The Add Profile sheet of the iPhone, shown over whatever is open.
    var addProfile: AddProfileRequest?
    /// The last onboarding step, over the new profile's chats; the notification prompt waits until it closes.
    var showsWelcome = false
    /// The profile the welcome belongs to, once created; the Mac shows its backup offer over that profile only.
    private(set) var welcomeAccountId: Int?
    /// Link that arrived before a profile was on screen (starting or onboarding).
    var queuedLink: DeepLink?
    /// The last link being checked; tests await it.
    @ObservationIgnored var linkTask: Task<Void, Never>?

    private(set) var client: (any CoreClient)?
    let calls = CallManager()
    /// Set up at init, so a tap that cold-launches the app still reaches it.
    private let notificationTaps = NotificationTaps()
    @ObservationIgnored private let defaults: UserDefaults
    private let withAccountRemoval: @MainActor (Int, () async throws -> Void) async throws -> Void
    private let beforeAccountRemoval: @MainActor (any CoreClient, Int) async -> Void

    /// `defaults` holds what the app keeps per profile; hosted tests pass their own, never the real app's.
    init(
        client: (any CoreClient)? = nil,
        defaults: UserDefaults = .standard,
        withAccountRemoval: @escaping @MainActor (Int, () async throws -> Void) async throws -> Void = { _, remove in
            try await remove()
        },
        beforeAccountRemoval: (@MainActor (any CoreClient, Int) async -> Void)? = nil
    ) {
        self.client = client
        self.defaults = defaults
        self.withAccountRemoval = withAccountRemoval
        self.beforeAccountRemoval =
            beforeAccountRemoval ?? { client, accountId in
                #if os(iOS)
                    await PushToken.unregisterDirectRelayTokens(client: client, accountId: accountId, defaults: defaults)
                #endif
            }
        if let client { profiles.attach(client) }
        notificationTaps.model = self
        if Self.supportsUserNotifications {
            UNUserNotificationCenter.current().delegate = notificationTaps
        }
    }

    func requestOpenChat(_ chat: PendingChat) {
        lastRequestedChat = chat
        openChatSequence += 1
        chatToOpen = chat
    }

    func retryStart() {
        guard case .failed = phase else { return }
        phase = .starting
        startTask = nil
        Task { await start() }
    }

    func start() async {
        if startTask == nil { startTask = Task { await boot() } }
        await startTask?.value
    }

    private func boot() async {
        #if os(iOS)
            Self.removeOldLogs()
        #endif
        do {
            let (session, accountId) = try await Self.openAccounts()
            self.session = session
            client = session.client
            // Before anything can make core write a text of its own.
            await StockStrings.apply(to: session.client)
            #if os(macOS)
                let events = MacNavigationEvents.install(session)
            #else
                let events = session.events
            #endif
            events.register { [weak self] in self?.notifyIfInactive($0) }
            profiles.attach(session.client)
            events.register { [profiles] in profiles.handle($0) }
            calls.attach(session.client, events: events)
            calls.profileName = { [profiles] in profiles.profiles.count > 1 ? profiles.name(of: $0) : nil }
            calls.onCallChanged = { [weak self] in self?.reconcileIO() }
            SyncPause.shared.onChange = { [weak self] in
                guard let self else { return }
                self.reconcileIO()
                #if os(iOS)
                    if !SyncPause.shared.isOn, let client = self.client {
                        let authorized = self.notificationsAuthorized
                        Task { await PushToken.registerCurrentTokenIfNeeded(client: client, authorized: authorized) }
                    }
                #endif
            }
            LocationSharing.shared.onActivityChanged = { [weak self] in self?.reconcileIO() }
            await LocationSharing.shared.attach(session.client)
            events.start()
            if let accountId {
                // Before the first screen: Settings lists the profiles in its first frame.
                await profiles.reload().value
                phase = .ready(accountId: accountId)
                reconcileIO()
                #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-DiguesSeedOutgoing") {
                        try await seedOutgoing(session.client, accountId: accountId)
                    }
                #endif
                await writeDebugInvite(session.client, accountId: accountId)
                // Deferred daily refresh + automatic migration of legacy Keychain-only iCloud items.
                scheduleICloudRefresh(delay: .seconds(10))
            } else {
                #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-DiguesDemoProfiles") {
                        let accountId = try await makeDemoProfiles(session.client)
                        await profiles.reload().value
                        phase = .ready(accountId: accountId)
                    } else if ProcessInfo.processInfo.arguments.contains("-DiguesOfflineDemo") {
                        phase = .ready(accountId: try await makeOfflineDemoAccount(session.client))
                    } else {
                        phase = .onboarding
                    }
                #else
                    phase = .onboarding
                #endif
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
        handleQueuedLink()
    }

    /// Opening the accounts directory touches disk; keep it off the main actor.
    @concurrent private static func openAccounts() async throws -> AccountsLocation.Opened {
        try await AccountsLocation.open()
    }

    #if os(iOS)
        /// Builds up to 10012 could keep an opt-in log on disk; delete what is left of it.
        // shortcut: runs on every launch, remove once no install older than 10013 is left.
        private static func removeOldLogs() {
            UserDefaults.standard.removeObject(forKey: "loggingEnabled")
            try? FileManager.default.removeItem(at: .applicationSupportDirectory.appending(path: "Logs"))
            // A share sheet killed mid-way left its export in tmp.
            let tmp = FileManager.default.temporaryDirectory
            for name in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] where name.hasPrefix("Digues-log-")
            {
                try? FileManager.default.removeItem(at: tmp.appending(path: name))
            }
        }
    #endif

    /// Creates a chatmail profile on `relay`, like Parla GTK's onboarding.
    func createChatmailProfile(name: String, relay: ChatmailRelay, avatarPath: String? = nil) async throws {
        guard let client, case .onboarding = phase, !isSettingUp else { return }
        isSettingUp = true
        defer { isSettingUp = false }
        let accountId = try await accountForSetup(client)
        // Configuration can finish even if saving the selection fails.
        if try await !client.isConfigured(accountId: accountId) {
            try await client.setConfig(accountId: accountId, key: "displayname", value: name)
            // Core copies the file into its blob dir and scales it.
            if let avatarPath { try await client.setConfig(accountId: accountId, key: "selfavatar", value: avatarPath) }
            try await client.addTransportFromQR(accountId: accountId, qr: relay.accountQR)
        }
        try await CoreIOLock.holding { try await client.selectAccount(accountId: accountId) }
        AccountsLocation.rememberConfiguredProfile()
        pendingAccountId = nil
        if showsWelcome { welcomeAccountId = accountId }
        await show(accountId, client: client)
    }

    /// Brings back a profile from its encrypted iCloud Drive backup on first run.
    func restoreFromICloud(_ saved: ICloudProfile.Saved) async throws {
        guard let client, case .onboarding = phase, !isSettingUp else { return }
        isSettingUp = true
        defer { isSettingUp = false }
        let accountId = try await accountForSetup(client)
        if try await !client.isConfigured(accountId: accountId) {
            do {
                try await ICloudProfile.restore(saved, into: accountId, client: client)
            } catch {
                // The half-restored account holds the old keys; a new profile made next must not reuse them.
                try? await client.removeAccount(accountId: accountId)
                pendingAccountId = nil
                throw error
            }
        }
        try await CoreIOLock.holding { try await client.selectAccount(accountId: accountId) }
        AccountsLocation.rememberConfiguredProfile()
        pendingAccountId = nil
        await show(accountId, client: client)
    }

    /// Closes the welcome over the chats and asks for notifications, which it held back.
    func finishWelcome() {
        showsWelcome = false
        welcomeAccountId = nil
        requestNotificationPermission()
        handleQueuedLink()
    }

    /// Joins an existing Delta Chat profile as a second device, from the QR the other device shows.
    func addSecondDevice(qr: String) async throws {
        guard let client, case .onboarding = phase, !isSettingUp else { return }
        isSettingUp = true
        defer { isSettingUp = false }
        let accountId = try await accountForSetup(client)
        if try await !client.isConfigured(accountId: accountId) {
            let kind = try await client.checkQR(accountId: accountId, qr: qr).kind
            guard kind == "backup2" else {
                throw OnboardingError(
                    kind == "backupTooNew"
                        ? String(localized: "The other device uses a newer version. Update Digues first.")
                        : String(localized: "This isn't a QR code for linking a device."))
            }
            try await client.getBackup(accountId: accountId, qr: qr)
        }
        try await CoreIOLock.holding { try await client.selectAccount(accountId: accountId) }
        AccountsLocation.rememberConfiguredProfile()
        pendingAccountId = nil
        await show(accountId, client: client)
    }

    /// Restores a profile from a Delta Chat backup file (.tar) on first run.
    func importBackup(from filePath: String, passphrase: String? = nil) async throws {
        guard let client, case .onboarding = phase, !isSettingUp else { return }
        isSettingUp = true
        defer { isSettingUp = false }
        let accountId = try await accountForSetup(client)
        if try await !client.isConfigured(accountId: accountId) {
            let secret = passphrase?.isEmpty == true ? nil : passphrase
            _ = try await client.request("import_backup", [accountId, filePath, secret], as: CoreNull.self)
            await RecoveryKey.adopt(secret, client: client, accountId: accountId)
        }
        try await client.selectAccount(accountId: accountId)
        AccountsLocation.rememberConfiguredProfile()
        pendingAccountId = nil
        await show(accountId, client: client)
    }

    /// Keep a link offer exclusive with imports, exports and profile changes until core finishes or the user leaves.
    func withDeviceLink(accountId: Int, _ offer: () async throws -> Void) async throws {
        guard activeAccountId == accountId else { throw CancellationError() }
        guard calls.call == nil else { throw OnboardingError(String(localized: "Finish the call before changing profiles.")) }
        try beginProfileChange()
        defer { isSettingUp = false }
        try await offer()
    }

    /// Exports `accountId` into `directory` and returns the created backup file.
    func exportBackup(accountId: Int, to directory: URL, passphrase: String? = nil) async throws -> URL {
        guard let client else { throw CoreError.invalidResponse }
        try beginProfileChange()
        defer { isSettingUp = false }
        let secret = passphrase?.isEmpty == true ? nil : passphrase
        _ = try await client.request("export_backup", [accountId, directory.path, secret], as: CoreNull.self)
        guard let file = await Self.firstFile(in: directory) else {
            throw OnboardingError(String(localized: "The backup file couldn't be created."))
        }
        return file
    }

    /// Runs an iCloud Backup for `accountId` through the single profile-operation gate so it never collides with
    /// manual exports, device linking, or active calls.
    func backUpToICloud(accountId: Int) async throws -> Bool {
        guard let client else { throw CoreError.invalidResponse }
        guard calls.call == nil else {
            throw OnboardingError(String(localized: "Finish the call before backing up."))
        }
        try beginProfileChange()
        iCloudBackupAccountId = accountId
        defer {
            iCloudBackupAccountId = nil
            isSettingUp = false
            iCloudBackupRevision += 1
        }
        return try await ICloudProfile.save(client, accountId: accountId, defaults: defaults)
    }

    /// Turns off iCloud Backup for `address`, stopping an in-flight export for that account, and notifies observers.
    func removeICloudBackup(for address: String, accountId: Int? = nil) {
        if let accountId, iCloudBackupAccountId == accountId, let client {
            Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) }
        }
        ICloudProfile.remove(address, defaults: defaults)
        iCloudBackupRevision += 1
    }

    /// Runs the daily iCloud Backup check for all opted-in profiles when idle and not in a call.
    func refreshICloudBackupsIfNeeded(allowBackground: Bool = false) async {
        guard let client, case .ready = phase, calls.call == nil, !isSettingUp else { return }
        await ICloudProfile.refreshIfNeeded(client, defaults: defaults) { [weak self] accountId in
            guard let self, self.calls.call == nil, !self.isSettingUp,
                allowBackground || self.scenePhase == .active
            else { return false }
            return try await self.backUpToICloud(accountId: accountId)
        }
    }

    private func scheduleICloudRefresh(delay: Duration) {
        guard iCloudRefreshTask == nil else { return }
        let token = UUID()
        iCloudRefreshToken = token
        iCloudRefreshTask = Task(priority: .utility) { [weak self] in
            defer {
                if self?.iCloudRefreshToken == token {
                    self?.iCloudRefreshTask = nil
                    self?.iCloudRefreshToken = nil
                }
            }
            do { try await Task.sleep(for: delay) } catch { return }
            await self?.refreshICloudBackupsIfNeeded()
        }
    }

    @concurrent private static func firstFile(in directory: URL) async -> URL? {
        let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return items?.first { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    /// Selects another configured profile; its screens replace the current ones.
    func switchAccount(to accountId: Int) async throws {
        guard let client, activeAccountId != accountId else { return }
        // A call keeps its own profile's screens and network; it ends before the profile changes.
        guard calls.call == nil else {
            throw OnboardingError(String(localized: "Finish the call before changing profiles."))
        }
        try beginProfileChange()
        defer { isSettingUp = false }
        // Loaded while the current screens stay up, so the new ones arrive complete.
        await screens.prepare(accountId, client: client)
        try await CoreIOLock.holding {
            try Task.checkCancellation()
            try await client.selectAccount(accountId: accountId)
        }
        publish(accountId)
        await writeDebugInvite(client, accountId: accountId)
    }

    /// A switch asked from the profile list or the Chats menu; a failure shows as an alert.
    func selectProfile(_ accountId: Int) {
        guard !isSettingUp else { return }
        run(LinkPrompt.Action(title: "") { [self] in try await switchAccount(to: accountId) })
    }

    /// Shows a profile core has already selected: after a setup, or as the one left after a removal.
    private func show(_ accountId: Int, client: any CoreClient) async {
        await profiles.reload().value
        await screens.prepare(accountId, client: client)
        addProfile = nil
        publish(accountId)
        // The iPhone's welcome step hands it back as it closes.
        if !showsWelcome { handleQueuedLink() }
        await writeDebugInvite(client, accountId: accountId)
    }

    private func publish(_ accountId: Int) {
        leaveOpenScreens(for: accountId)
        phase = .ready(accountId: accountId)
        reconcileIO()
    }

    /// Nothing of the outgoing profile outlives its screens: they close (a chat saves its draft as it leaves), and
    /// prompts or routes meant for it are dropped.
    private func leaveOpenScreens(for destination: Int?) {
        screens.leave()
        linkPrompt = nil
        if chatToOpen?.accountId != destination { chatToOpen = nil }
    }

    /// Closes the Add Profile sheet; a setup still running is stopped and cleans up after itself.
    func cancelAddProfile() {
        addProfile = nil
        guard let client, let accountId = settingUpAccountId else { return }
        Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: CoreNull.self) }
    }

    /// Summary of a configured profile, for Settings → Profiles.
    struct ProfileSummary: Identifiable, Equatable, Sendable {
        let id: Int
        let displayName: String
        let address: String
        let profileImage: String?
        let color: String?
        let isActive: Bool
    }

    func listProfiles() async throws -> [ProfileSummary] {
        guard let client else { return [] }
        let ids = try await client.getAllAccountIds()
        let activeId = activeAccountId
        var summaries: [ProfileSummary] = []
        for id in ids {
            let configured = (try? await client.isConfigured(accountId: id)) ?? false
            // Include the active offline demo profile even if unconfigured.
            guard configured || id == activeId else { continue }
            let info = try? await client.getAccountInfo(accountId: id)
            let contact = try? await client.getContact(accountId: id, contactId: 1)
            let configName = (try? await client.getConfig(accountId: id, key: "displayname"))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let infoName = info?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let contactName = contact?.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName =
                [infoName, configName, contactName].compactMap { $0 }.first { !$0.isEmpty }
                ?? String(localized: "Profile \(id)")
            summaries.append(
                ProfileSummary(
                    id: id,
                    displayName: displayName,
                    address: contact?.address ?? "",
                    profileImage: info?.profileImage ?? contact?.profileImage,
                    color: info?.color ?? contact?.color,
                    isActive: id == activeId))
        }
        return summaries
    }

    /// Adds a new chatmail profile from Settings and switches to it.
    func createAdditionalProfile(name: String, relay: ChatmailRelay) async throws {
        guard let client else { return }
        try beginProfileChange()
        defer { isSettingUp = false }
        let accountId = try await add(in: client) { accountId in
            try await client.setConfig(accountId: accountId, key: "displayname", value: name)
            try await client.addTransportFromQR(accountId: accountId, qr: relay.accountQR)
        }
        await show(accountId, client: client)
    }

    /// Adds a profile from an invite, like Parla GTK: a relay code makes the profile on that relay; a contact,
    /// group or channel invite makes a chatmail profile, joins with it and opens the chat.
    func createAdditionalProfile(inviteCode code: String) async throws {
        guard let client else { return }
        try beginProfileChange()
        defer { isSettingUp = false }
        let joined = Joined()
        let accountId = try await add(in: client) { accountId in
            switch try await client.checkQR(accountId: accountId, qr: code).kind {
            case "account", "login":
                try await client.addTransportFromQR(accountId: accountId, qr: code)
            case "askVerifyContact", "askVerifyGroup", "askJoinBroadcast":
                try await client.addTransportFromQR(accountId: accountId, qr: ChatmailRelay.all[0].accountQR)
                await joined.set(try await client.request("secure_join", [accountId, code], as: Int.self))
            default:
                throw OnboardingError(String(localized: "This code can't create a profile."))
            }
        }
        await show(accountId, client: client)
        if let chatId = joined.chatId { requestOpenChat(PendingChat(accountId: accountId, chatId: chatId)) }
    }

    /// The chat an invite joined, handed out of the setup closure.
    @MainActor private final class Joined {
        var chatId: Int?
        func set(_ chatId: Int) { self.chatId = chatId }
    }

    /// Adds and configures an account next to the profile on screen; a failed or cancelled setup removes it again.
    private func add(in client: any CoreClient, configure: @escaping @Sendable (Int) async throws -> Void) async throws -> Int {
        // The new profile's screens replace the ones the call belongs to.
        guard calls.call == nil else {
            throw OnboardingError(String(localized: "Finish the call before changing profiles."))
        }
        defer { settingUpAccountId = nil }
        let accountId = try await AccountSelection.add(in: client, replacing: activeAccountId) { [weak self] accountId in
            await self?.noteSetup(of: accountId)
            try await configure(accountId)
        }
        AccountsLocation.rememberConfiguredProfile()
        return accountId
    }

    private func noteSetup(of accountId: Int) { settingUpAccountId = accountId }

    /// Adds an existing profile as a second device from Settings and switches to it.
    func addSecondDeviceProfile(qr: String) async throws {
        guard let client else { return }
        try beginProfileChange()
        defer { isSettingUp = false }
        let accountId = try await add(in: client) { accountId in
            let kind = try await client.checkQR(accountId: accountId, qr: qr).kind
            guard kind == "backup2" else {
                throw OnboardingError(
                    kind == "backupTooNew"
                        ? String(localized: "The other device uses a newer version. Update Digues first.")
                        : String(localized: "This isn't a QR code for linking a device."))
            }
            try await client.getBackup(accountId: accountId, qr: qr)
        }
        await show(accountId, client: client)
    }

    /// Restores a profile from a Delta Chat backup file (.tar) alongside existing profiles and switches to it.
    func addBackupProfile(from filePath: String, passphrase: String? = nil) async throws {
        guard let client else { return }
        try beginProfileChange()
        defer { isSettingUp = false }
        let secret = passphrase?.isEmpty == true ? nil : passphrase
        let accountId = try await add(in: client) { accountId in
            _ = try await client.request("import_backup", [accountId, filePath, secret], as: CoreNull.self)
        }
        await RecoveryKey.adopt(secret, client: client, accountId: accountId)
        await show(accountId, client: client)
    }

    /// Deletes a profile. If it was active, switches to another configured profile or returns to onboarding.
    func deleteAccount(
        _ accountId: Int,
        deleteOnRelay: (@MainActor (any CoreClient, Int) async throws -> Void)? = nil
    ) async throws {
        guard let client else { return }
        // Removing stops the profile's network, and replacing the screens would take the call's.
        guard calls.call == nil else {
            throw OnboardingError(String(localized: "Finish the call before changing profiles."))
        }
        try beginProfileChange()
        defer {
            isSettingUp = false
            handleQueuedLink()
        }
        if let deleteOnRelay {
            // Stop this profile's IMAP/SMTP before deleting on the relay so core doesn't reconnect mid-delete.
            _ = try? await client.request("stop_io", [accountId], as: CoreNull.self)
            do {
                try await deleteOnRelay(client, accountId)
            } catch {
                _ = try? await client.request("start_io", [accountId], as: CoreNull.self)
                throw error
            }
        }
        let wasActive = activeAccountId == accountId
        // Read while the profile still exists: what the app keeps about its files is keyed by their folder.
        let blobs = (try? await client.request("get_blob_dir", [accountId], as: String?.self)) ?? nil
        let backupProfile = await RecoveryKey.profile(client, accountId: accountId)
        #if os(iOS)
            // The iPhone shows the next profile first, loaded, so no empty screen stands in while core deletes this one.
            let next = wasActive ? profiles.profiles.first { $0.id != accountId }?.id : nil
        #else
            let next: Int? = nil
        #endif
        if let next {
            await screens.prepare(next, client: client)
            try await CoreIOLock.holding { try await client.selectAccount(accountId: next) }
            publish(next)
        } else if wasActive {
            leaveOpenScreens(for: nil)
            phase = .starting
        }
        do {
            await beforeAccountRemoval(client, accountId)
            try await withAccountRemoval(accountId) {
                try await CoreIOLock.holding { try await client.removeAccount(accountId: accountId) }
            }
        } catch {
            #if os(iOS)
                // The profile stays, so its push registration comes back.
                await PushToken.registerCurrentTokenIfNeeded(
                    client: client, authorized: notificationsAuthorized, defaults: defaults)
            #endif
            // With the next profile already on screen, the alert reports it; the profile is still listed.
            if wasActive, next == nil { phase = .failed(error.localizedDescription) }
            throw error
        }
        if pendingAccountId == accountId { pendingAccountId = nil }
        // What the app kept about the profile outside core goes with it.
        screens.forget(accountId: accountId, files: blobs.map { URL(filePath: $0) }, in: defaults)
        ChatListStore.forget(accountId: accountId, in: defaults)
        ChatFolderStore.forget(accountId: accountId, in: defaults)
        await ChatStore.forgetDrafts(accountId: accountId, in: defaults)
        LinkPreviewStore.forget(accountId: accountId, in: defaults)
        // A duplicate of another profile on this device, restored from a backup, takes no key with it.
        if let backupProfile, await !RecoveryKey.inUse(backupProfile, client: client) {
            RecoveryKey.forget(backupProfile, in: defaults)
            // Only deleting the account on the relay removes its iCloud backup; local removal keeps it for other devices.
            if deleteOnRelay != nil {
                removeICloudBackup(for: backupProfile)
            }
        }
        await forgetNotifications(accountId: accountId)
        if chatToOpen?.accountId == accountId { chatToOpen = nil }
        await profiles.reload().value
        if let next { await writeDebugInvite(client, accountId: next) }
        guard wasActive, next == nil else { return }
        do {
            if let fallback = try await AccountSelection.restore(in: client) {
                await screens.prepare(fallback, client: client)
                phase = .ready(accountId: fallback)
                await writeDebugInvite(client, accountId: fallback)
            } else {
                AccountsLocation.clearConfiguredProfile()
                phase = .onboarding
                // No profile is left to invite to: this only deletes the file.
                await writeDebugInvite(client, accountId: accountId)
            }
            reconcileIO()
        } catch {
            phase = .onboarding
            throw error
        }
    }

    private func beginProfileChange() throws {
        guard !isSettingUp else { throw OnboardingError(String(localized: "Another profile change is in progress.")) }
        isSettingUp = true
    }

    func scenePhaseChanged(_ scenePhase: ScenePhase) {
        self.scenePhase = scenePhase
        // A background launch can fail while iOS protects the account files. Open
        // the stores again when the user returns, after the device is unlocked.
        if scenePhase == .active, session == nil, case .failed = phase {
            phase = .starting
            startTask = nil
            Task { await start() }
        }
        if scenePhase == .background {
            iCloudRefreshTask?.cancel()
            iCloudRefreshTask = nil
            iCloudRefreshToken = nil
        }
        #if os(iOS)
            if scenePhase != .inactive { Task { await MessageNotification.removeQuiet() } }
            if scenePhase == .background {
                AppDelegate.scheduleICloudBackupTask(hasOptedInProfiles: !ICloudProfile.all().isEmpty)
            }
        #endif
        if scenePhase == .active, case .ready = phase {
            scheduleICloudRefresh(delay: .seconds(5))
        }
        reconcileIO()
    }

    /// Test peers (scripts/test-peer) read this to secure-join the simulator profile without scanning a QR code.
    private func writeDebugInvite(_ client: any CoreClient, accountId: Int) async {
        #if DEBUG
            guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            let file = docs.appending(path: "invite.txt")
            if let invite = try? await client.getChatSecurejoinQRCode(accountId: accountId) {
                try? invite.write(to: file, atomically: true, encoding: .utf8)
            } else {
                // Never leave the invite of another profile for a peer to join.
                try? FileManager.default.removeItem(at: file)
            }
        #endif
    }

    /// Whether core's network should run; nil leaves it alone until a scene is known.
    /// A call needs it in the background too, to hear that the peer hung up; a pause waits for the call to end.
    nonisolated static func runsIO(
        in scenePhase: ScenePhase?, inCall: Bool = false, sharingLocation: Bool = false, paused: Bool = false
    ) -> Bool? {
        if inCall || sharingLocation { return true }
        return paused ? false : scenePhase.map { $0 != .background }
    }

    /// Posted with the session's `EventDispatcher` when the network starts, once no extension is still writing to the
    /// profiles: what one wrote meanwhile brought no events here.
    static let networkStarted = Notification.Name("DiguesNetworkStarted")

    /// Network runs only for a ready profile in the foreground. Serialized so quick transitions end in the latest state.
    func reconcileIO() {
        guard let client else { return }
        ioReconciler.run { [self] in
            let sharing = !LocationSharing.shared.sessions.isEmpty
            guard case .ready = phase,
                let runsIO = Self.runsIO(
                    in: scenePhase, inCall: calls.call != nil, sharingLocation: sharing, paused: SyncPause.shared.isOn)
            else { return }
            if runsIO {
                // From here an extension that asks leaves its fetch or sending to this process.
                let wasRunning = isIORunning
                isIORunning = true
                #if os(iOS)
                    guard await CoreIOLock.waitUntilFree(within: .seconds(25)) else {
                        // An extension still runs core's network; never both at once, so this tries again.
                        isIORunning = false
                        reconcileIO()
                        return
                    }
                #endif
                if !wasRunning { ioStarts += 1 }
                // Stopped here, inside the serialized start, so the restart never races a stop or an extension.
                let ids = reconnecting
                reconnecting = []
                for id in ids { _ = try? await client.request("stop_io", [id], as: CoreNull.self) }
                if !wasRunning { NotificationCenter.default.post(name: Self.networkStarted, object: session?.events) }
                try? await client.startIOForAllAccounts()
                if !showsWelcome { requestNotificationPermission() }
            } else {
                // The next start connects through the new proxy anyway.
                reconnecting = []
                try? await client.stopIOForAllAccounts()
                isIORunning = false
            }
        }
    }

    /// Reconnects one profile so a proxy change takes effect now; core reads the proxy only when it connects.
    func reconnect(accountId: Int) {
        reconnecting.insert(accountId)
        reconcileIO()
    }

    /// Reuses the profile of an interrupted setup, so retries don't pile up empty profiles.
    private func accountForSetup(_ client: any CoreClient) async throws -> Int {
        if let id = pendingAccountId { return id }
        let id = try await AccountSelection.forSetup(in: client)
        pendingAccountId = id
        return id
    }

    #if DEBUG
        /// Offline profile with device messages: the M0 acceptance path and screenshots without a relay.
        private func makeOfflineDemoAccount(_ client: RPCClient) async throws -> Int {
            let id = try await accountForSetup(client)
            try await client.setConfig(accountId: id, key: "displayname", value: "Digues")
            _ = try await client.addDeviceMessage(
                accountId: id, label: "digues-welcome",
                text: "Welcome to Digues, a Delta Chat client.")
            _ = try await client.addDeviceMessage(
                accountId: id, label: "digues-demo-\(Int(Date().timeIntervalSince1970))",
                text: "This message was added at \(Date().formatted(date: .omitted, time: .shortened)).")
            if ProcessInfo.processInfo.arguments.contains("-DiguesOfflineDemoRich") {
                await seedOfflineDemoChats(client, accountId: id)
            }
            return id
        }

        /// Purely local SQLite chats/contacts for offline Mac UI verification; uses no relay or network.
        private func seedOfflineDemoChats(_ client: RPCClient, accountId: Int) async {
            // Drafts and quotes need an own address; a pseudo transport gives one without any relay.
            if (try? await client.getConfig(accountId: accountId, key: "configured_addr"))??.isEmpty ?? true {
                _ = try? await client.request(
                    "add_pseudo_transport", [accountId, "demo@example.invalid"], as: CoreNull.self)
            }
            func makeDemoContact(_ address: String, _ name: String) async -> Int? {
                guard let peer = try? await client.addAccount() else { return nil }
                _ = try? await client.request("add_pseudo_transport", [peer, address], as: CoreNull.self)
                try? await client.setConfig(accountId: peer, key: "displayname", value: name)
                let vcard = try? await client.request("make_vcard", [peer, [1]], as: String.self)
                try? await client.removeAccount(accountId: peer)
                guard let vcard else { return nil }
                return (try? await client.request("import_vcard_contents", [accountId, vcard], as: [Int].self))?.first
            }
            let alice = await makeDemoContact("alice@example.invalid", "Alice Rivera")
            let bob = await makeDemoContact("bob@example.invalid", "Bob Chen")
            let clara = await makeDemoContact("clara@example.invalid", "Clara Soler")
            if let alice,
                let aliceChat = try? await client.request("create_chat_by_contact_id", [accountId, alice], as: Int.self)
            {
                try? await client.setDraft(
                    accountId: accountId, chatId: aliceChat, text: "Draft reply to Alice", quotedMessageId: nil)
                _ = try? await client.request("set_chat_visibility", [accountId, aliceChat, "Pinned"], as: Int?.self)
            }
            if let bob, let bobChat = try? await client.request("create_chat_by_contact_id", [accountId, bob], as: Int.self) {
                _ = try? await client.request("set_chat_mute_duration", [accountId, bobChat, ["kind": "Forever"]], as: Int?.self)
            }
            if let clara,
                let claraChat = try? await client.request("create_chat_by_contact_id", [accountId, clara], as: Int.self)
            {
                _ = try? await client.request("set_chat_visibility", [accountId, claraChat, "Archived"], as: Int?.self)
            }
            if let group = try? await client.request("create_group_chat", [accountId, "Design Team", false], as: Int.self) {
                if let alice { _ = try? await client.request("add_contact_to_chat", [accountId, group, alice], as: Int?.self) }
                if let bob { _ = try? await client.request("add_contact_to_chat", [accountId, group, bob], as: Int?.self) }
                _ = try? await client.request(
                    "misc_send_text_message", [accountId, group, "See you at the review"], as: Int.self)
            }
            // DC_CONTACT_ID_SELF: a pinned Saved Messages row with a note.
            if let saved = try? await client.request("create_chat_by_contact_id", [accountId, 1], as: Int.self) {
                _ = try? await client.request(
                    "misc_send_text_message", [accountId, saved, "Groceries for Saturday"], as: Int.self)
                _ = try? await client.request("set_chat_visibility", [accountId, saved, "Pinned"], as: Int?.self)
            }
            _ = try? await client.request("create_broadcast", [accountId, "Release Notes"], as: Int.self)
        }

        /// Three offline profiles, the second with unread messages: screenshots of the switcher without a relay.
        private func makeDemoProfiles(_ client: RPCClient) async throws -> Int {
            var ids: [Int] = []
            for (name, address, unread) in [
                ("Anna", "anna@nine.testrun.org", 0), ("Feina", "anna.feina@chatmail.cat", 3),
                ("Club", "club@arcanechat.me", 0),
            ] {
                let id = try await client.addAccount()
                _ = try await client.request("add_pseudo_transport", [id, address], as: CoreNull.self)
                try await client.setConfig(accountId: id, key: "displayname", value: name)
                for index in 0..<max(unread, 1) {
                    _ = try await client.addDeviceMessage(
                        accountId: id, label: "digues-demo-\(index)", text: "Welcome to Digues.")
                }
                if unread == 0 {
                    for chat in try await client.getChatlistEntries(accountId: id) {
                        try await client.marknoticedChat(accountId: id, chatId: chat)
                    }
                }
                ids.append(id)
            }
            guard let first = ids.first else { throw CoreError.invalidResponse }
            try await client.selectAccount(accountId: first)
            return first
        }

        /// Debug seed for screenshots of outgoing bubbles: needs a configured profile (Saved Messages needs an address).
        private func seedOutgoing(_ client: RPCClient, accountId: Int) async throws {
            let selfChat = try await client.request("create_chat_by_contact_id", [accountId, 1], as: Int.self)  // 1 = self
            _ = try await client.miscSendTextMessage(
                accountId: accountId, chatId: selfChat, text: "Notes to self look like this.")
            _ = try await client.miscSendTextMessage(
                accountId: accountId, chatId: selfChat,
                text: "A longer outgoing message wraps onto a second line, and the time and checks follow the last line.")
        }
    #endif
}

/// Opens the Add Profile sheet: on its choices, or straight on the transfer with a scanned second-device code.
struct AddProfileRequest: Identifiable {
    let id = UUID()
    var backupCode: String?
}

nonisolated enum AccountSelection {
    static func add(in client: any CoreClient, replacing previous: Int?, configure: @Sendable (Int) async throws -> Void)
        async throws -> Int
    {
        let selection: Int? = if let previous { previous } else { try await client.getSelectedAccountId() }
        var added: Int?
        do {
            let id = try await CoreIOLock.holding { try await client.addAccount() }
            added = id
            try await configure(id)
            try await CoreIOLock.holding { try await client.selectAccount(accountId: id) }
            return id
        } catch var failure {
            if let added {
                do { try await CoreIOLock.holding { try await client.removeAccount(accountId: added) } } catch { failure = error }
            }
            // Removing the selected account makes core select the first remaining profile.
            if let selection { try await CoreIOLock.holding { try await client.selectAccount(accountId: selection) } }
            throw failure
        }
    }

    // Core selects a new account before setup finishes. Recover in the user's account order.
    static func restore(in client: any CoreClient) async throws -> Int? {
        guard let account = try await find(in: client, configured: true) else { return nil }
        if !account.isSelected { try await CoreIOLock.holding { try await client.selectAccount(accountId: account.id) } }
        return account.id
    }

    /// Only an unfinished account can receive a new identity or a backup.
    static func forSetup(in client: any CoreClient) async throws -> Int {
        if let pending = try await find(in: client, configured: false) { return pending.id }
        return try await CoreIOLock.holding { try await client.addAccount() }
    }

    private static func find(in client: any CoreClient, configured: Bool) async throws -> (id: Int, isSelected: Bool)? {
        let ids = try await client.getAllAccountIds()
        let selected = try await client.getSelectedAccountId()
        if let selected, ids.contains(selected), try await client.isConfigured(accountId: selected) == configured {
            return (selected, true)
        }
        for id in ids where id != selected {
            if try await client.isConfigured(accountId: id) == configured { return (id, false) }
        }
        return nil
    }
}

struct OnboardingError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
