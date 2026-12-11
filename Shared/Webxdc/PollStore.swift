import Chatmail
import Foundation
import Observation

/// Loads, caches, and updates Digues Poll webxdc instances directly through core RPC without launching a WebView.
@MainActor @Observable final class PollStore {
    static let shared = PollStore()

    private var states: [WebxdcStore.Key: PollState] = [:]
    private var loaded: Set<WebxdcStore.Key> = []
    @ObservationIgnored private var loads: [WebxdcStore.Key: Coalescer] = [:]
    @ObservationIgnored private var client: (any CoreClient)?
    @ObservationIgnored private var events: EventDispatcher?
    @ObservationIgnored private var token: UUID?

    private init() {}

    func attach(client: any CoreClient, events: EventDispatcher) {
        guard self.events !== events else { return }
        if let token { self.events?.unregister(token) }
        states.removeAll()
        loaded.removeAll()
        loads.removeAll()
        self.client = client
        self.events = events
        token = events.register { [weak self] in self?.handle($0) }
    }

    func forget(accountId: Int) {
        states = states.filter { $0.key.accountId != accountId }
        loaded = loaded.filter { $0.accountId != accountId }
        loads = loads.filter { $0.key.accountId != accountId }
    }

    func state(accountId: Int, messageId: Int) -> PollState? {
        states[WebxdcStore.Key(accountId: accountId, messageId: messageId)]
    }

    func hasLoaded(accountId: Int, messageId: Int) -> Bool {
        loaded.contains(WebxdcStore.Key(accountId: accountId, messageId: messageId))
    }

    /// Stable anonymous voter identifier per (account, poll message), kept only on this device.
    func voterId(for state: PollState, accountId: Int, messageId: Int, selfAddr: String) -> String {
        guard state.isAnonymous else { return selfAddr }
        let key = "digues.poll.anon.\(accountId).\(messageId)"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let fresh = "a:\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }

    func load(accountId: Int, messageId: Int) async {
        let key = WebxdcStore.Key(accountId: accountId, messageId: messageId)
        guard let client else { return }
        let reload = loads[key] ?? Coalescer()
        loads[key] = reload
        await reload.run { [self] in
            guard loads[key] === reload,
                let json = try? await client.request(
                    "get_webxdc_status_updates", [accountId, messageId, 0], as: String.self),
                loads[key] === reload
            else { return }
            let updates = PollReducer.decodeUpdates(from: json)
            let reduced = PollReducer.reduce(updates)
            loaded.insert(key)
            if states[key] != reduced {
                states[key] = reduced
            }
        }.value
    }

    /// Sends the initial `create` update right after the `.xdc` message is sent.
    func initializePoll(accountId: Int, messageId: Int, draft: PollDraft) async {
        guard let client else { return }
        let info = try? await client.request("get_webxdc_info", [accountId, messageId], as: WebxdcInfo.self)
        let creator = info?.selfAddr ?? ""
        guard let (payload, encoded) = PollReducer.createEnvelope(from: draft, creatorAddr: creator) else { return }
        let key = WebxdcStore.Key(accountId: accountId, messageId: messageId)
        var optimistic: PollState?
        PollReducer.apply(payload, to: &optimistic)
        if let optimistic {
            states[key] = optimistic
            loaded.insert(key)
        }
        _ = try? await client.request(
            "send_webxdc_status_update", [accountId, messageId, encoded, nil as String?], as: CoreNull.self)
    }

    func vote(
        accountId: Int, messageId: Int, optionIds: [String], selfAddr: String, selfName: String
    ) async {
        let key = WebxdcStore.Key(accountId: accountId, messageId: messageId)
        guard let client, let current = states[key], !current.isClosed, !optionIds.isEmpty else { return }
        let voter = voterId(for: current, accountId: accountId, messageId: messageId, selfAddr: selfAddr)
        let payload = PollUpdatePayload(
            v: PollSchema.version,
            t: "vote",
            voter: voter,
            name: current.isAnonymous ? nil : (selfName.isEmpty ? selfAddr : selfName),
            ids: optionIds
        )
        var next: PollState? = current
        PollReducer.apply(payload, to: &next)
        guard let updated = next, updated != current else { return }
        states[key] = updated
        let envelope = PollStatusUpdateEnvelope(payload: payload, summary: updated.wireSummary)
        guard let encoded = PollReducer.encode(envelope) else { return }
        _ = try? await client.request(
            "send_webxdc_status_update", [accountId, messageId, encoded, nil as String?], as: CoreNull.self)
    }

    func retract(accountId: Int, messageId: Int, selfAddr: String) async {
        let key = WebxdcStore.Key(accountId: accountId, messageId: messageId)
        guard let client, let current = states[key], !current.isClosed, !current.isQuiz else { return }
        let voter = voterId(for: current, accountId: accountId, messageId: messageId, selfAddr: selfAddr)
        let payload = PollUpdatePayload(v: PollSchema.version, t: "retract", voter: voter)
        var next: PollState? = current
        PollReducer.apply(payload, to: &next)
        guard let updated = next, updated != current else { return }
        states[key] = updated
        let envelope = PollStatusUpdateEnvelope(payload: payload, summary: updated.wireSummary)
        guard let encoded = PollReducer.encode(envelope) else { return }
        _ = try? await client.request(
            "send_webxdc_status_update", [accountId, messageId, encoded, nil as String?], as: CoreNull.self)
    }

    func close(accountId: Int, messageId: Int, selfAddr: String, isAppSender: Bool) async {
        let key = WebxdcStore.Key(accountId: accountId, messageId: messageId)
        guard let client, let current = states[key], current.canClose(selfAddr: selfAddr, isAppSender: isAppSender) else {
            return
        }
        let payload = PollUpdatePayload(v: PollSchema.version, t: "close", by: selfAddr)
        var next: PollState? = current
        PollReducer.apply(payload, to: &next)
        guard let updated = next, updated != current else { return }
        states[key] = updated
        let envelope = PollStatusUpdateEnvelope(payload: payload, summary: updated.wireSummary)
        guard let encoded = PollReducer.encode(envelope) else { return }
        _ = try? await client.request(
            "send_webxdc_status_update", [accountId, messageId, encoded, nil as String?], as: CoreNull.self)
    }

    private func handle(_ event: CoreEvent) {
        guard event.kind == .unknown("WebxdcStatusUpdate") || event.kind == .msgsChanged else { return }
        if let messageId = event.msgId {
            let key = WebxdcStore.Key(accountId: event.contextId, messageId: messageId)
            guard loads[key] != nil else { return }
            Task { await load(accountId: key.accountId, messageId: key.messageId) }
        } else {
            // Some WebxdcStatusUpdate notifications arrive without a msgId in the generic wrapper: refresh loaded polls for this profile.
            let keys = Array(loads.keys.filter { $0.accountId == event.contextId })
            guard !keys.isEmpty else { return }
            Task {
                for key in keys {
                    await load(accountId: key.accountId, messageId: key.messageId)
                }
            }
        }
    }
}
