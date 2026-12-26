import Chatmail
import SwiftUI

/// Per-profile snooze state for the automatic `chat.digues.me` push relay prompt.
enum PushRelayPrompt {
    static let snoozedUntilKey = "ui.ios.push_relay_snoozed_until"
    static let dismissalsKey = "ui.ios.push_relay_dismissals"
    static let snoozeDuration: TimeInterval = 14 * 24 * 60 * 60
    static let maxAutoDismissals = 2

    /// Pure decision so tests can cover snooze and dismissal limits without a core.
    nonisolated static func shouldPrompt(snoozedUntil: Double?, dismissals: Int, now: Date = .now) -> Bool {
        guard dismissals < maxAutoDismissals else { return false }
        if let snoozedUntil, snoozedUntil > now.timeIntervalSince1970 { return false }
        return true
    }

    @MainActor static func shouldPrompt(client: any CoreClient, accountId: Int, now: Date = .now) async -> Bool {
        do {
            let until = try await client.getConfig(accountId: accountId, key: snoozedUntilKey).flatMap(Double.init)
            let count = try await client.getConfig(accountId: accountId, key: dismissalsKey).flatMap(Int.init) ?? 0
            return shouldPrompt(snoozedUntil: until, dismissals: count, now: now)
        } catch {
            // A failed read is never treated as 0 dismissals.
            return false
        }
    }

    @MainActor static func recordDismissal(client: any CoreClient, accountId: Int, now: Date = .now) async {
        do {
            let current = try await client.getConfig(accountId: accountId, key: dismissalsKey).flatMap(Int.init) ?? 0
            let until = String(Int(now.timeIntervalSince1970 + snoozeDuration))
            try await client.setConfig(accountId: accountId, key: dismissalsKey, value: String(current + 1))
            try await client.setConfig(accountId: accountId, key: snoozedUntilKey, value: until)
        } catch {
            // Don't overwrite dismissal state if the read failed.
        }
    }

    @MainActor static func clear(client: any CoreClient, accountId: Int) async {
        try? await client.setConfig(accountId: accountId, key: dismissalsKey, value: nil)
        try? await client.setConfig(accountId: accountId, key: snoozedUntilKey, value: nil)
    }

    /// Records a dismissal only for an automatic prompt that didn't finish and still belongs to the active profile.
    nonisolated static func shouldRecordDismissal(
        isAutomatic: Bool,
        completed: Bool,
        alreadyRecorded: Bool,
        activeProfileMatches: Bool
    ) -> Bool {
        isAutomatic && !completed && !alreadyRecorded && activeProfileMatches
    }

    /// Relays that may be replaced: excludes `primaryAddress`, and returns empty when the primary is unknown.
    nonisolated static func removableRelays(from transports: [String]?, primaryAddress: String?) -> [String] {
        guard let transports, transports.count > 1,
            let primary = normalizedAddress(primaryAddress)
        else { return [] }
        let filtered = transports.filter { normalizedAddress($0) != primary }
        return filtered.count < transports.count ? filtered : []
    }

    /// Fails closed: allows removing `address` only when the primary address is known, still listed, and differs.
    nonisolated static func canRemove(_ address: String, primaryAddress: String?, in transports: [String]) -> Bool {
        guard let primary = normalizedAddress(primaryAddress),
            let candidate = normalizedAddress(address),
            candidate != primary
        else { return false }
        let listed = transports.compactMap { normalizedAddress($0) }
        return listed.contains(primary) && listed.contains(candidate)
    }

    private nonisolated static func normalizedAddress(_ address: String?) -> String? {
        guard let trimmed = address?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    @concurrent static func isPushRelayReachable(proxy: String? = nil) async -> Bool {
        guard let url = URL(string: "https://\(ChatmailRelay.pushDomain)/") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        let code = await URLSession.withProxy(proxy) { session in
            let response = try? await session.data(for: request).1 as? HTTPURLResponse
            return response?.statusCode
        }
        guard let code else { return false }
        return (200..<500).contains(code)
    }
}

extension URLSession {
    /// Runs `body` with an ephemeral proxied session when `proxy` is set, or `.shared` otherwise, and invalidates
    /// any ephemeral session on exit. Returns `nil` when `proxy` is non-nil but unsupported.
    @concurrent static func withProxy<T: Sendable>(
        _ proxy: String?,
        _ body: (URLSession) async -> T?
    ) async -> T? {
        let session: URLSession
        if let proxy {
            guard let proxyConfig = PushToken.proxyConfiguration(proxy) else { return nil }
            let config = URLSessionConfiguration.ephemeral
            config.proxyConfigurations = [proxyConfig]
            session = URLSession(configuration: config)
        } else {
            session = .shared
        }
        defer { if proxy != nil { session.finishTasksAndInvalidate() } }
        return await body(session)
    }
}

/// Guides an existing iOS profile to add `chat.digues.me` (1 tap when there is room, or choosing one of the 4
/// non-primary relays to replace when full).
struct PushRelaySheet: View {
    private enum Mode {
        case add, replace, done
    }

    let client: RPCClient
    let accountId: Int
    let isAutomatic: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @Environment(AppModel.self) private var model

    @State private var store: RelaysStore
    @State private var mode: Mode
    @State private var primaryAddress: String?
    @State private var selectedToRemove: String?
    @State private var confirmRemoval: String?
    @State private var isBusy = false
    @State private var removedOldRelay = false
    @State private var recordedDismissal = false
    @State private var errorMessage: String?

    init(
        client: RPCClient,
        accountId: Int,
        initialState: ChatmailRelay.PushRelayState = .canAdd,
        initialTransports: [String]? = nil,
        initialPrimaryAddress: String? = nil,
        isAutomatic: Bool
    ) {
        self.client = client
        self.accountId = accountId
        self.isAutomatic = isAutomatic
        _store = State(initialValue: RelaysStore(client: client, accountId: accountId, initialTransports: initialTransports))
        _mode = State(initialValue: initialState == .full ? .replace : .add)
        let trimmedPrimary = initialPrimaryAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        _primaryAddress = State(initialValue: trimmedPrimary?.isEmpty == false ? trimmedPrimary : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    switch mode {
                    case .done:
                        successContent
                    case .replace:
                        replaceContent
                    case .add:
                        addContent
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 28)
            }
            .background(theme.list.blocksBackground.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !isBusy && mode != .done {
                        Button("Close") { dismissPrompt() }
                    }
                }
            }
        }
        .presentationDetents(mode == .replace ? [.large] : [.medium, .large])
        // The automatic prompt closes only through its buttons, so a dismissal is always the user's choice and
        // never an app-driven close (opening a notification, switching profiles).
        .presentationDragIndicator(isAutomatic && mode != .done ? .hidden : .visible)
        .interactiveDismissDisabled(isBusy || (isAutomatic && mode != .done))
        .task {
            await loadInitialState()
        }
        .alert(
            "Remove \(confirmRemoval ?? "")?",
            isPresented: Binding(get: { confirmRemoval != nil }, set: { if !$0 { confirmRemoval = nil } }),
            presenting: confirmRemoval
        ) { address in
            Button("Cancel", role: .cancel) {}
            Button("Remove and Replace", role: .destructive) {
                Task { await replaceSelected(address) }
            }
        } message: { _ in
            Text("Messages that haven't been downloaded from this relay may be lost.")
        }
    }

    /// Every listed relay is the main one or can't be removed here, so the user has to free a slot in Settings.
    private var emptyReplaceMessage: String? {
        guard store.transports != nil, removableRelays.isEmpty else { return nil }
        return String(localized: "No relays can be removed here. Remove one in Settings > Relays, then try again.")
    }

    private var removableRelays: [String] {
        PushRelayPrompt.removableRelays(from: store.transports, primaryAddress: primaryAddress)
    }

    private var activeProfileMatches: Bool {
        if case .ready(let id) = model.phase { id == accountId } else { false }
    }

    private var addContent: some View {
        VStack(spacing: 16) {
            iconBadge("bell.badge.fill", color: theme.accent)
            Text("Get Notifications on This iPhone")
                .font(DiguesTypography.stageTitle)
                .foregroundStyle(theme.list.primaryText)
                .multilineTextAlignment(.center)
            Text(
                removedOldRelay
                    ? "The old relay was removed, but chat.digues.me couldn't be added. Try again to finish setting up notifications."
                    : "Your current relays can't send push notifications to this iPhone. Add chat.digues.me so new messages alert you again. Your chats and existing addresses stay the same."
            )
            .font(DiguesTypography.onboardingSubtitle)
            .foregroundStyle(theme.list.secondaryText)
            .multilineTextAlignment(.center)
            if let errorMessage {
                Text(verbatim: errorMessage)
                    .font(DiguesTypography.listSectionFooter)
                    .foregroundStyle(theme.list.destructive)
                    .multilineTextAlignment(.center)
            }
            primaryActionButton(title: errorMessage == nil ? String(localized: "Add Relay") : String(localized: "Try Again")) {
                Task { await addPushRelay() }
            }
            .padding(.top, 8)
            Button("Not Now") { dismissPrompt() }
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.secondaryText)
                .disabled(isBusy)
        }
    }

    private var replaceContent: some View {
        VStack(spacing: 16) {
            iconBadge("arrow.triangle.2.circlepath", color: theme.accent)
            Text("Replace a Relay")
                .font(DiguesTypography.stageTitle)
                .foregroundStyle(theme.list.primaryText)
                .multilineTextAlignment(.center)
            Text(
                "This profile already has 5 relays, the maximum. Choose one to replace with chat.digues.me. Your main address stays."
            )
            .font(DiguesTypography.onboardingSubtitle)
            .foregroundStyle(theme.list.secondaryText)
            .multilineTextAlignment(.center)
            VStack(spacing: 0) {
                ForEach(Array(removableRelays.enumerated()), id: \.element) { index, address in
                    Button {
                        selectedToRemove = address
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "circlebadge.fill")
                                .font(DiguesTypography.listRowTitle)
                                .imageScale(.small)
                                .foregroundStyle(statusColor(store.statuses[address]?.connection))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: address)
                                    .font(DiguesTypography.listRowTitle)
                                    .foregroundStyle(theme.list.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                // Reserve the status line's height before connectivity arrives so rows don't jump.
                                let detail = store.statuses[address]?.detail
                                Text(verbatim: detail ?? " ")
                                    .font(DiguesTypography.listSectionFooter)
                                    .foregroundStyle(theme.list.secondaryText)
                                    .lineLimit(1)
                                    .opacity(detail == nil ? 0 : 1)
                                    .accessibilityHidden(detail == nil)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: selectedToRemove == address ? "checkmark.circle.fill" : "circle")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(selectedToRemove == address ? theme.accent : theme.list.switchOff)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                    if index < removableRelays.count - 1 {
                        Divider().padding(.leading, 40)
                    }
                }
            }
            .background(theme.list.blockCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let errorMessage = errorMessage ?? emptyReplaceMessage {
                Text(verbatim: errorMessage)
                    .font(DiguesTypography.listSectionFooter)
                    .foregroundStyle(theme.list.destructive)
                    .multilineTextAlignment(.center)
            }
            primaryActionButton(title: String(localized: "Replace Relay")) {
                if let selectedToRemove { confirmRemoval = selectedToRemove }
            }
            .disabled(selectedToRemove == nil || isBusy)
            Button("Not Now") { dismissPrompt() }
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.secondaryText)
                .disabled(isBusy)
        }
    }

    private var successContent: some View {
        VStack(spacing: 16) {
            iconBadge("checkmark.circle.fill", color: .green)
            Text("Relay Added")
                .font(DiguesTypography.stageTitle)
                .foregroundStyle(theme.list.primaryText)
                .multilineTextAlignment(.center)
            Text("Alerts start once your contacts' apps pick up the new relay")
                .font(DiguesTypography.onboardingSubtitle)
                .foregroundStyle(theme.list.secondaryText)
                .multilineTextAlignment(.center)
            Button("Done") { dismiss() }
                .buttonStyle(.primary)
                .padding(.top, 8)
        }
    }

    private func iconBadge(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 32, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 64, height: 64)
            .background(color.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }

    private func primaryActionButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(isBusy ? 0 : 1)
                if isBusy { ProgressView().tint(.white) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary)
        .disabled(isBusy)
    }

    private func statusColor(_ level: RelayStatus.Level?) -> Color {
        switch level {
        case .ok: .green
        case .warning: .orange
        case .error: .red
        case nil: theme.list.switchOff
        }
    }

    private func loadInitialState() async {
        await refreshPrimaryAddress()
        await store.reload()
        guard !Task.isCancelled else { return }
        if !isBusy, mode != .done, !removedOldRelay, let transports = store.transports {
            if store.hasPushRelay {
                await finishAdded()
                return
            }
            mode = transports.count >= ChatmailRelay.maxRelays ? .replace : .add
        }
        preselectErrorRelayIfNeeded()
    }

    private func refreshPrimaryAddress() async {
        // Keep the last good value on a failed or empty read.
        if let value = try? await client.getConfig(accountId: accountId, key: "configured_addr") {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { primaryAddress = trimmed }
        }
    }

    private func preselectErrorRelayIfNeeded() {
        guard selectedToRemove == nil else { return }
        if let failing = removableRelays.first(where: { store.statuses[$0]?.connection == .error }) {
            selectedToRemove = failing
        }
    }

    private func dismissPrompt() {
        recordDismissalIfNeeded()
        dismiss()
    }

    private func recordDismissalIfNeeded() {
        guard
            PushRelayPrompt.shouldRecordDismissal(
                isAutomatic: isAutomatic,
                completed: mode == .done,
                alreadyRecorded: recordedDismissal,
                activeProfileMatches: activeProfileMatches)
        else { return }
        recordedDismissal = true
        Task { await PushRelayPrompt.recordDismissal(client: client, accountId: accountId) }
    }

    private func addPushRelay() async {
        guard !isBusy, activeProfileMatches else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        await store.reload()
        guard activeProfileMatches else { return }
        guard let transports = store.transports else {
            errorMessage = String(localized: "Couldn't add chat.digues.me. Try again.")
            return
        }
        if store.hasPushRelay {
            await finishAdded()
            return
        }
        if !removedOldRelay, transports.count >= ChatmailRelay.maxRelays {
            mode = .replace
            preselectErrorRelayIfNeeded()
            return
        }
        if await store.add(ChatmailRelay.pushDomain) {
            await finishAdded()
        } else {
            errorMessage = store.error ?? String(localized: "Couldn't add chat.digues.me. Try again.")
        }
    }

    private func replaceSelected(_ address: String) async {
        guard !isBusy, activeProfileMatches else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        // Fail closed: require online, a usable route (direct or supported proxy), and a live probe before deleting.
        guard !SyncPause.shared.isOn,
            let route = await PushToken.relayRoute(client: client, accountId: accountId),
            await PushRelayPrompt.isPushRelayReachable(proxy: route.proxy)
        else {
            errorMessage = String(localized: "Can't reach chat.digues.me right now. Check your connection and try again.")
            return
        }
        // Re-read relays and primary right before mutating (another device may have synced); any failed read aborts.
        let transports: [String]
        let freshPrimary: String?
        do {
            freshPrimary = try await client.getConfig(accountId: accountId, key: "configured_addr")
            transports = try await client.listTransports(accountId: accountId).map(\.addr)
        } catch {
            errorMessage = String(localized: "Couldn't remove \(address). Try again.")
            return
        }
        primaryAddress = freshPrimary
        await store.reload()
        guard activeProfileMatches, !SyncPause.shared.isOn else { return }
        if ChatmailRelay.domainCounts(of: transports).keys.contains(ChatmailRelay.pushDomain) {
            await finishAdded()
            return
        }
        if transports.count < ChatmailRelay.maxRelays {
            if await store.add(ChatmailRelay.pushDomain) {
                await finishAdded()
            } else {
                mode = .add
                errorMessage = store.error ?? String(localized: "Couldn't add chat.digues.me. Try again.")
            }
            return
        }
        guard PushRelayPrompt.canRemove(address, primaryAddress: primaryAddress, in: transports) else {
            selectedToRemove = nil
            errorMessage = String(localized: "Couldn't remove \(address). Try again.")
            return
        }
        let result = await store.replace(address, with: ChatmailRelay.pushDomain)
        switch result {
        case .added:
            await finishAdded()
        case .removedButAddFailed:
            removedOldRelay = true
            mode = .add
            errorMessage = store.error ?? String(localized: "Couldn't add chat.digues.me. Try again.")
        case .failed:
            errorMessage = store.error ?? String(localized: "Couldn't remove \(address). Try again.")
        }
    }

    private func finishAdded() async {
        model.reconcileIO()
        await PushRelayPrompt.clear(client: client, accountId: accountId)
        mode = .done
        let authorized = model.notificationsAuthorized
        Task {
            await PushToken.registerCurrentTokenIfNeeded(client: client, authorized: authorized)
        }
    }
}
