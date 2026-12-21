import Chatmail
import Foundation
import Observation
import WebKit

/// What core says about a webxdc instance (`get_webxdc_info`), camelCase like the rest of the API.
struct WebxdcInfo: Decodable, Sendable, Equatable {
    let name: String
    let icon: String
    let document: String?
    let summary: String?
    let sourceCodeUrl: String?
    let internetAccess: Bool
    let selfAddr: String
    let isAppSender: Bool
    let isBroadcast: Bool
    let sendUpdateInterval: Int
    let sendUpdateMaxSize: Int

    /// A document app shows the document's name, like a title in the app switcher.
    var title: String { document.flatMap { $0.isEmpty ? nil : $0 } ?? name }

    /// Each instance gets its own origin, so apps never share storage.
    nonisolated static func host(accountId: Int, messageId: Int) -> String { "acc\(accountId)-msg\(messageId).localhost" }
}

/// Info and icons of the webxdc messages seen so far, so a bubble's first frame never waits for core.
/// Keys carry the profile: message ids repeat across profiles.
@MainActor @Observable final class WebxdcStore {
    static let shared = WebxdcStore()

    struct Key: Hashable { let accountId: Int, messageId: Int }

    private var infos: [Key: WebxdcInfo] = [:]
    private var icons: [Key: ChatThumbnailImage] = [:]
    @ObservationIgnored private var loads: [Key: Coalescer] = [:]
    @ObservationIgnored private var sweeps: [Int: Coalescer] = [:]
    @ObservationIgnored private var client: (any CoreClient)?
    @ObservationIgnored private var events: EventDispatcher?
    @ObservationIgnored private var token: UUID?

    private init() {}

    /// Follows the session's events once; a new session (profile data was reopened) replaces the old subscription.
    func attach(client: any CoreClient, events: EventDispatcher) {
        guard self.events !== events else { return }
        if let token { self.events?.unregister(token) }
        infos.removeAll()
        icons.removeAll()
        loads.removeAll()
        self.client = client
        self.events = events
        token = events.register { [weak self] in self?.handle($0) }
        #if os(iOS)
            // Apps once kept their storage in the shared default store, where a removed profile's data stayed.
            if !UserDefaults.standard.bool(forKey: "webxdcSharedStoreCleared") {
                Task {
                    await WKWebsiteDataStore.default().removeData(
                        ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
                    UserDefaults.standard.set(true, forKey: "webxdcSharedStoreCleared")
                }
            }
        #endif
    }

    /// Each app keeps its storage in its own store, removed with its message or its profile.
    nonisolated static func dataStore(accountId: Int, messageId: Int) -> UUID {
        UUID(uuidString: storePrefix(accountId: accountId) + String(format: "4000-8000-%012llX", Int64(messageId))) ?? UUID()
    }

    private nonisolated static func storePrefix(accountId: Int) -> String {
        #if os(iOS)
            // Existing iPhone stores use this prefix; the origin still carries the full account id.
            let account = UInt32(UInt16(clamping: accountId))
        #else
            let account = UInt32(clamping: accountId)
        #endif
        return String(format: "%08X-%04X-", 0xD16E_5000 ^ (account >> 16), account & 0xFFFF)
    }

    func forget(accountId: Int) {
        loads = loads.filter { $0.key.accountId != accountId }
        infos = infos.filter { $0.key.accountId != accountId }
        icons = icons.filter { $0.key.accountId != accountId }
        Task {
            let prefix = Self.storePrefix(accountId: accountId)
            // The identifier list crashes WebKit until something has started it, as when no app was opened this launch.
            _ = WKWebsiteDataStore.default()
            for id in await WKWebsiteDataStore.allDataStoreIdentifiers where id.uuidString.hasPrefix(prefix) {
                await Self.removeStore(id)
            }
        }
    }

    /// Empties the store instead of deleting it: deleting waits for as long as a page of it stays open.
    // shortcut: each emptied store keeps an empty folder, sweep unused ones at launch if they ever pile up.
    static func removeStore(_ id: UUID) async {
        await WKWebsiteDataStore(forIdentifier: id).removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    func info(accountId: Int, messageId: Int) -> WebxdcInfo? { infos[Key(accountId: accountId, messageId: messageId)] }

    func icon(accountId: Int, messageId: Int) -> ChatThumbnailImage? { icons[Key(accountId: accountId, messageId: messageId)] }

    /// Seeds an offline preview entry in memory without touching core RPC.
    func seedMemory(accountId: Int, messageId: Int, info: WebxdcInfo, icon: ChatThumbnailImage?) {
        let key = Key(accountId: accountId, messageId: messageId)
        infos[key] = info
        if let icon { icons[key] = icon }
    }

    func load(accountId: Int, messageId: Int) async {
        guard accountId >= 0 else { return }
        let key = Key(accountId: accountId, messageId: messageId)
        guard let client else { return }
        let reload = loads[key] ?? Coalescer()
        loads[key] = reload
        await reload.run { [self] in
            guard loads[key] === reload,
                let info = try? await client.request("get_webxdc_info", [accountId, messageId], as: WebxdcInfo.self),
                loads[key] === reload
            else { return }
            if infos[key] != info { infos[key] = info }
            if icons[key] == nil,
                let data = try? await client.webxdcBlob(accountId: accountId, messageId: messageId, path: info.icon)
            {
                let image = await Self.decodeIcon(data)
                if loads[key] === reload, let image { icons[key] = image }
            }
        }.value
    }

    /// A deleted instance takes its storage. Chatmail decodes MsgDeleted without ids: the Mac reads the raw event,
    /// the iPhone sweeps the profile's stores (`sweepDeleted`).
    @discardableResult
    func remove(_ key: Key) -> Task<Void, Never> {
        loads[key] = nil
        infos[key] = nil
        icons[key] = nil
        return Task {
            let id = Self.dataStore(accountId: key.accountId, messageId: key.messageId)
            // Opening a store creates it, so a deleted message that was never an open app gets none.
            _ = WKWebsiteDataStore.default()
            guard await WKWebsiteDataStore.allDataStoreIdentifiers.contains(id) else { return }
            await Self.removeStore(id)
        }
    }

    /// Empties the stores of this profile's apps whose message core no longer has. A failed check removes nothing.
    @discardableResult
    func sweepDeleted(accountId: Int, client: any CoreClient) -> Task<Void, Never> {
        let sweep = sweeps[accountId] ?? Coalescer()
        sweeps[accountId] = sweep
        return sweep.run { [weak self] in
            // The identifier list crashes WebKit until something has started it.
            _ = WKWebsiteDataStore.default()
            let ids = await WKWebsiteDataStore.allDataStoreIdentifiers.compactMap {
                Self.messageId(inStore: $0, accountId: accountId)
            }
            guard !ids.isEmpty,
                let existing = try? await client.request("get_existing_msg_ids", [accountId, ids], as: [Int].self)
            else { return }
            for id in Set(ids).subtracting(existing) { await self?.remove(Key(accountId: accountId, messageId: id)).value }
        }
    }

    /// The message id a `dataStore(accountId:messageId:)` identifier was made for; nil for another profile's store.
    nonisolated static func messageId(inStore id: UUID, accountId: Int) -> Int? {
        let text = id.uuidString
        guard text.hasPrefix(storePrefix(accountId: accountId) + "4000-8000-") else { return nil }
        return Int(text.suffix(12), radix: 16)
    }

    /// A summary or name change reaches core as a message change on the instance.
    private func handle(_ event: CoreEvent) {
        #if os(iOS)
            if event.kind == .unknown("MsgDeleted") || event.kind == .unknown("ChatDeleted"), let client {
                sweepDeleted(accountId: event.contextId, client: client)
                return
            }
        #endif
        guard let messageId = event.msgId else { return }
        let key = Key(accountId: event.contextId, messageId: messageId)
        guard event.kind == .msgsChanged else { return }
        guard loads[key] != nil else { return }
        Task { await load(accountId: key.accountId, messageId: key.messageId) }
    }
}

extension CoreClient {
    func webxdcBlob(accountId: Int, messageId: Int, path: String) async throws -> Data {
        let encoded = try await request("get_webxdc_blob", [accountId, messageId, path], as: String.self)
        guard let data = WebxdcBlob.decode(encoded) else { throw CoreError.invalidResponse }
        return data
    }
}

enum WebxdcBlob {
    /// Core answers base64 without padding, which `Data(base64Encoded:)` rejects.
    nonisolated static func decode(_ base64: String) -> Data? {
        Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }
}
