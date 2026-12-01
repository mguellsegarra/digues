import Chatmail
import SwiftUI
import UserNotifications

/// Owns the core session and the selected profile.
@MainActor @Observable
final class AppModel {
    enum Phase {
        case starting
        case onboarding
        case ready(accountId: Int)
        case failed(String)
    }

    private(set) var phase: Phase = .starting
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
    /// One profile setup at a time: both onboarding screens share the unfinished account.
    private(set) var isSettingUp = false
    /// Link that arrived before the profile was known.
    var queuedLink: DeepLink?

    var client: RPCClient? { session?.client }
    let calls = CallManager()
    /// Set up at init, so a tap that cold-launches the app still reaches it.
    private let notificationTaps = NotificationTaps()

    init() {
        notificationTaps.model = self
        UNUserNotificationCenter.current().delegate = notificationTaps
    }

    func start() async {
        if startTask == nil { startTask = Task { await boot() } }
        await startTask?.value
    }

    private func boot() async {
        Log.info(
            "Digues \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")) on iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        )
        do {
            // Opening the accounts directory touches disk; keep it off the main actor.
            let (session, accountId) = try await Task.detached { try await AccountsLocation.open() }.value
            self.session = session
            // Before anything can make core write a text of its own.
            await StockStrings.apply(to: session.client)
            session.events.register(Self.logCoreEvent)
            session.events.register { [weak self] in self?.notifyIfInactive($0) }
            calls.attach(session)
            calls.onCallChanged = { [weak self] in self?.reconcileIO() }
            session.events.start()
            let client = session.client

            if let accountId {
                phase = .ready(accountId: accountId)
                reconcileIO()
                if ProcessInfo.processInfo.arguments.contains("-DiguesSeedOutgoing") {
                    try await seedOutgoing(client, accountId: accountId)
                }
                await writeDebugInvite(client, accountId: accountId)
            } else if ProcessInfo.processInfo.arguments.contains("-DiguesOfflineDemo") {
                phase = .ready(accountId: try await makeOfflineDemoAccount(client))
            } else {
                phase = .onboarding
            }
        } catch {
            Log.error("start failed: \(error)")
            phase = .failed(error.localizedDescription)
        }
        handleQueuedLink()
    }

    /// Core's own log lines; the text can hold addresses, names or message text, so it only goes to the opt-in log.
    private static func logCoreEvent(_ event: CoreEvent) {
        switch event.kind {
        case .info: Log.info("core[\(event.contextId)] \(event.message ?? "")")
        case .warning: Log.warning("core[\(event.contextId)] \(event.message ?? "")")
        case .error: Log.error("core[\(event.contextId)] \(event.message ?? "")")
        case .unknown("ErrorSelfNotInGroup"): Log.error("core[\(event.contextId)] self not in group")
        case .msgFailed: Log.warning("core[\(event.contextId)] message \(event.msgId ?? 0) failed")
        default: break
        }
    }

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
        try await client.selectAccount(accountId: accountId)
        phase = .ready(accountId: accountId)
        reconcileIO()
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
            Log.shared.flush()
            if case .ready = phase { scheduleRefresh() }
        }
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
    private func accountForSetup(_ client: RPCClient) async throws -> Int {
        if let id = pendingAccountId { return id }
        let id = try await AccountSelection.forSetup(in: client)
        pendingAccountId = id
        return id
    }

    /// Offline profile with device messages: the M0 acceptance path and screenshots without a relay.
    private func makeOfflineDemoAccount(_ client: RPCClient) async throws -> Int {
        let id = try await accountForSetup(client)
        try await client.setConfig(accountId: id, key: "displayname", value: "Digues")
        _ = try await client.addDeviceMessage(
            accountId: id, label: "digues-welcome",
            text: "Welcome to Digues, a Delta Chat client for iOS.")
        _ = try await client.addDeviceMessage(
            accountId: id, label: "digues-demo-\(Int(Date().timeIntervalSince1970))",
            text: "This message was added at \(Date().formatted(date: .omitted, time: .shortened)).")
        return id
    }

    /// Debug seed for screenshots of outgoing bubbles: needs a configured profile (Saved Messages needs an address).
    private func seedOutgoing(_ client: RPCClient, accountId: Int) async throws {
        let selfChat = try await client.request("create_chat_by_contact_id", [accountId, 1], as: Int.self)  // 1 = self
        _ = try await client.miscSendTextMessage(accountId: accountId, chatId: selfChat, text: "Notes to self look like this.")
        _ = try await client.miscSendTextMessage(
            accountId: accountId, chatId: selfChat,
            text: "A longer outgoing message wraps onto a second line, and the time and checks follow the last line.")
    }
}

nonisolated enum AccountSelection {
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
