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

    private(set) var phase: Phase = .starting
    private var activeAccountId: Int? { if case .ready(let id) = phase { id } else { nil } }
    private(set) var session: CoreSession?
    /// nil until a scene reports it; a background refresh launch may never have one.
    private(set) var scenePhase: ScenePhase?
    /// Shared by the UI launch and a background refresh launch, so core opens once.
    private var startTask: Task<Void, Never>?
    private let ioReconciler = Coalescer()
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
    /// One profile setup at a time: both onboarding screens share the unfinished account.
    private(set) var isSettingUp = false
    /// Link that arrived before the profile was known.
    var queuedLink: DeepLink?

    private(set) var client: (any CoreClient)?
    let calls = CallManager()
    /// Set up at init, so a tap that cold-launches the app still reaches it.
    private let notificationTaps = NotificationTaps()
    private let withAccountRemoval: @MainActor (Int, () async throws -> Void) async throws -> Void

    init(
        client: (any CoreClient)? = nil,
        withAccountRemoval: @escaping @MainActor (Int, () async throws -> Void) async throws -> Void = { _, remove in
            try await remove()
        }
    ) {
        self.client = client
        self.withAccountRemoval = withAccountRemoval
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
            // Opening the accounts directory touches disk; keep it off the main actor.
            let (session, accountId) = try await Task.detached { try await AccountsLocation.open() }.value
            self.session = session
            client = session.client
            // Before anything can make core write a text of its own.
            await StockStrings.apply(to: session.client)
            session.events.register { [weak self] in self?.notifyIfInactive($0) }
            calls.attach(session)
            calls.onCallChanged = { [weak self] in self?.reconcileIO() }
            session.events.start()
            if let accountId {
                phase = .ready(accountId: accountId)
                reconcileIO()
                #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-DiguesSeedOutgoing") {
                        try await seedOutgoing(session.client, accountId: accountId)
                    }
                #endif
                await writeDebugInvite(session.client, accountId: accountId)
            } else {
                #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-DiguesOfflineDemo") {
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
    func createChatmailProfile(name: String, relay: ChatmailRelay) async throws {
        guard let client, case .onboarding = phase, !isSettingUp else { return }
        isSettingUp = true
        defer { isSettingUp = false }
        let accountId = try await accountForSetup(client)
        // Configuration can finish even if saving the selection fails.
        if try await !client.isConfigured(accountId: accountId) {
            try await client.setConfig(accountId: accountId, key: "displayname", value: name)
            try await client.addTransportFromQR(accountId: accountId, qr: relay.accountQR)
        }
        try await client.selectAccount(accountId: accountId)
        AccountsLocation.rememberConfiguredProfile()
        pendingAccountId = nil
        phase = .ready(accountId: accountId)
        reconcileIO()
        await writeDebugInvite(client, accountId: accountId)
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
                        ? String(localized: "That device runs a newer Delta Chat core than Digues. Update Digues first.")
                        : String(localized: "This isn't a QR code for linking a device."))
            }
            try await client.getBackup(accountId: accountId, qr: qr)
        }
        try await client.selectAccount(accountId: accountId)
        AccountsLocation.rememberConfiguredProfile()
        pendingAccountId = nil
        phase = .ready(accountId: accountId)
        reconcileIO()
    }

    /// Selects another configured profile (a link that names it); the main tabs restart for it.
    func switchAccount(to accountId: Int) async throws {
        guard let client else { return }
        try beginProfileChange()
        defer { isSettingUp = false }
        try await client.selectAccount(accountId: accountId)
        phase = .ready(accountId: accountId)
        reconcileIO()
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
        let accountId = try await AccountSelection.add(in: client, replacing: activeAccountId) { accountId in
            try await client.setConfig(accountId: accountId, key: "displayname", value: name)
            try await client.addTransportFromQR(accountId: accountId, qr: relay.accountQR)
        }
        AccountsLocation.rememberConfiguredProfile()
        phase = .ready(accountId: accountId)
        reconcileIO()
        await writeDebugInvite(client, accountId: accountId)
    }

    /// Adds an existing profile as a second device from Settings and switches to it.
    func addSecondDeviceProfile(qr: String) async throws {
        guard let client else { return }
        try beginProfileChange()
        defer { isSettingUp = false }
        let accountId = try await AccountSelection.add(in: client, replacing: activeAccountId) { accountId in
            let kind = try await client.checkQR(accountId: accountId, qr: qr).kind
            guard kind == "backup2" else {
                throw OnboardingError(
                    kind == "backupTooNew"
                        ? String(localized: "That device runs a newer Delta Chat core than Digues. Update Digues first.")
                        : String(localized: "This isn't a QR code for linking a device."))
            }
            try await client.getBackup(accountId: accountId, qr: qr)
        }
        AccountsLocation.rememberConfiguredProfile()
        phase = .ready(accountId: accountId)
        reconcileIO()
    }

    /// Deletes a profile. If it was active, switches to another configured profile or returns to onboarding.
    func deleteAccount(_ accountId: Int) async throws {
        guard let client else { return }
        try beginProfileChange()
        defer {
            isSettingUp = false
            handleQueuedLink()
        }
        let wasActive = activeAccountId == accountId
        if wasActive { phase = .starting }
        do {
            try await withAccountRemoval(accountId) { try await client.removeAccount(accountId: accountId) }
        } catch {
            if wasActive { phase = .failed(error.localizedDescription) }
            throw error
        }
        if pendingAccountId == accountId { pendingAccountId = nil }
        guard wasActive else { return }
        do {
            if let fallback = try await AccountSelection.restore(in: client) {
                phase = .ready(accountId: fallback)
            } else {
                AccountsLocation.clearConfiguredProfile()
                phase = .onboarding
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
        #if os(iOS)
            if scenePhase == .background, case .ready = phase { scheduleRefresh() }
        #endif
        reconcileIO()
    }

    /// Test peers (scripts/test-peer) read this to secure-join the simulator profile without scanning a QR code.
    private func writeDebugInvite(_ client: any CoreClient, accountId: Int) async {
        #if DEBUG
            if let invite = try? await client.getChatSecurejoinQRCode(accountId: accountId),
                let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            {
                try? invite.write(to: docs.appending(path: "invite.txt"), atomically: true, encoding: .utf8)
            }
        #endif
    }

    /// Whether core's network should run; nil leaves it alone until a scene is known (a refresh uses background_fetch).
    /// A call needs it in the background too, to hear that the peer hung up.
    nonisolated static func runsIO(in scenePhase: ScenePhase?, inCall: Bool = false) -> Bool? {
        inCall ? true : scenePhase.map { $0 != .background }
    }

    /// Network runs only for a ready profile in the foreground. Serialized so quick transitions end in the latest state.
    private func reconcileIO() {
        guard let client else { return }
        ioReconciler.run { [self] in
            guard case .ready = phase, let runsIO = Self.runsIO(in: scenePhase, inCall: calls.call != nil) else { return }
            if runsIO {
                try? await client.startIOForAllAccounts()
                requestNotificationPermission()
            } else {
                try? await client.stopIOForAllAccounts()
            }
        }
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
            let alice = try? await client.request(
                "create_contact", [accountId, "alice@example.invalid", "Alice Rivera"], as: Int.self)
            let bob = try? await client.request("create_contact", [accountId, "bob@example.invalid", "Bob Chen"], as: Int.self)
            let clara = try? await client.request(
                "create_contact", [accountId, "clara@example.invalid", "Clara Soler"], as: Int.self)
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
            if let group = try? await client.request("create_group_chat", [accountId, "Design Team", true], as: Int.self) {
                if let alice { _ = try? await client.request("add_contact_to_chat", [accountId, group, alice], as: Int?.self) }
                if let bob { _ = try? await client.request("add_contact_to_chat", [accountId, group, bob], as: Int?.self) }
            }
            _ = try? await client.request("create_broadcast", [accountId, "Release Notes"], as: Int.self)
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

nonisolated enum AccountSelection {
    static func add(in client: any CoreClient, replacing previous: Int?, configure: @Sendable (Int) async throws -> Void)
        async throws -> Int
    {
        let selection: Int? = if let previous { previous } else { try await client.getSelectedAccountId() }
        var added: Int?
        do {
            let id = try await client.addAccount()
            added = id
            try await configure(id)
            try await client.selectAccount(accountId: id)
            return id
        } catch var failure {
            if let added {
                do { try await client.removeAccount(accountId: added) } catch { failure = error }
            }
            // Removing the selected account makes core select the first remaining profile.
            if let selection { try await client.selectAccount(accountId: selection) }
            throw failure
        }
    }

    // Core selects a new account before setup finishes. Recover in the user's account order.
    static func restore(in client: any CoreClient) async throws -> Int? {
        guard let account = try await find(in: client, configured: true) else { return nil }
        if !account.isSelected { try await client.selectAccount(accountId: account.id) }
        return account.id
    }

    /// Only an unfinished account can receive a new identity or a backup.
    static func forSetup(in client: any CoreClient) async throws -> Int {
        if let pending = try await find(in: client, configured: false) { return pending.id }
        return try await client.addAccount()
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
