import Chatmail
import Foundation

@MainActor @Observable
final class TrackingFilterStore {
    static let shared = TrackingFilterStore()
    private let key = "pastedLinkFilter"
    private let defaults: UserDefaults
    private(set) var filter: TrackingFilter? {
        didSet {
            PastedLinkCleaner.forgetReceived()
            revision += 1
        }
    }
    /// Changes with every new list, so open chats clean their rows again.
    private(set) var revision = 0
    private(set) var address = ""
    private var expires = Date.distantPast
    private var refresh: Task<Void, Never>?
    private var generation = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let cache = defaults.dictionary(forKey: key), let url = cache["url"] as? String,
            let text = cache["text"] as? String, let parsed = TrackingFilter(text)
        {
            address = url
            filter = parsed
            expires = cache["expires"] as? Date ?? .distantPast
        }
    }

    func accountChanged(model: AppModel) {
        generation += 1
        refresh?.cancel()
        guard defaults.bool(forKey: PastedLinkCleaner.preferenceKey) || defaults.bool(forKey: PastedLinkCleaner.receivedKey),
            !address.isEmpty, expires <= Date(),
            case .ready = model.phase
        else { return }
        let request = generation
        refresh = Task {
            guard !Task.isCancelled, request == generation else { return }
            try? await apply(address, model: model)
        }
    }

    func apply(_ value: String, model: AppModel) async throws {
        generation += 1
        let current = generation
        let url = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if url.isEmpty {
            defaults.removeObject(forKey: key)
            address = ""
            filter = nil
            return
        }
        // Core fetches it: only https on a public host, like link previews.
        guard let parsed = URL(string: url), LinkPreviewStore.isFetchable(parsed) else {
            throw URLError(.badURL)
        }
        guard case .ready(let account) = model.phase, let client = model.client else { throw URLError(.notConnectedToInternet) }
        let (text, list) = try await Self.download(url, account: account, client: client)
        try Task.checkCancellation()
        guard current == generation, model.phase == .ready(accountId: account) else { throw CancellationError() }
        expires = Date().addingTimeInterval(list.lifetime)
        defaults.set(["text": text, "expires": expires, "url": url], forKey: key)
        filter = list
        address = url
    }

    @concurrent private static func download(_ url: String, account: Int, client: any CoreClient) async throws -> (
        String, TrackingFilter
    ) {
        struct Response: Decodable, Sendable { let blob: String }
        let result = try await client.request("get_http_response", [account, url], as: Response.self)
        let size = result.blob.utf8.count
        guard size <= 4_000_000, let data = Data(base64Encoded: result.blob + String(repeating: "=", count: (4 - size % 4) % 4)),
            let text = String(data: data, encoding: .utf8), let list = TrackingFilter(text)
        else { throw URLError(.cannotParseResponse) }
        return (text, list)
    }
}
