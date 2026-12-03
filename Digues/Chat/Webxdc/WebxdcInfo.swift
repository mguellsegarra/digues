import Chatmail
import Foundation
import UIKit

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
}

/// Info and icons of the webxdc messages seen so far, so a bubble's first frame never waits for core.
/// Keys carry the profile: message ids repeat across profiles.
@MainActor @Observable final class WebxdcStore {
    static let shared = WebxdcStore()

    struct Key: Hashable { let accountId: Int, messageId: Int }

    private(set) var infos: [Key: WebxdcInfo] = [:]
    private var icons: [Key: UIImage] = [:]
    @ObservationIgnored private var loading: Set<Key> = []
    @ObservationIgnored private var client: (any CoreClient)?
    @ObservationIgnored private var events: EventDispatcher?
    @ObservationIgnored private var token: UUID?

    private init() {}

    /// Follows the session's events once; a new session (profile data was reopened) replaces the old subscription.
    func attach(client: any CoreClient, events: EventDispatcher) {
        guard self.events !== events else { return }
        if let token { self.events?.unregister(token) }
        self.client = client
        self.events = events
        token = events.register { [weak self] in self?.handle($0) }
    }

    func info(accountId: Int, messageId: Int) -> WebxdcInfo? { infos[Key(accountId: accountId, messageId: messageId)] }

    func icon(accountId: Int, messageId: Int) -> UIImage? { icons[Key(accountId: accountId, messageId: messageId)] }

    func load(accountId: Int, messageId: Int) async {
        let key = Key(accountId: accountId, messageId: messageId)
        guard let client, !loading.contains(key) else { return }
        loading.insert(key)
        defer { loading.remove(key) }
        guard let info = try? await client.request("get_webxdc_info", [accountId, messageId], as: WebxdcInfo.self) else {
            return  // The bubble keeps its placeholder; the next event or appearance retries.
        }
        if infos[key] != info { infos[key] = info }
        if icons[key] == nil, let data = try? await client.webxdcBlob(accountId: accountId, messageId: messageId, path: info.icon)
        {
            let image = await Self.decodeIcon(data)
            if let image { icons[key] = image }
        }
    }

    /// A summary or name change reaches core as a message change on the instance.
    private func handle(_ event: CoreEvent) {
        guard event.kind == .msgsChanged, let messageId = event.msgId else { return }
        let key = Key(accountId: event.contextId, messageId: messageId)
        guard infos[key] != nil else { return }
        Task { await load(accountId: key.accountId, messageId: key.messageId) }
    }

    @concurrent private static func decodeIcon(_ data: Data) async -> UIImage? {
        await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 240, height: 240))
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
