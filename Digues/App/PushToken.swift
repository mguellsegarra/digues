import Chatmail
import CryptoKit
import Foundation
import Network

/// Web Push token for the core: notifications.delta.chat posts to our bridge, which forwards the push to APNs.
/// The APNs token travels sealed in the bridge URL; the bridge forwards each alert and keeps only hashes, for a minute.
enum PushToken {
    static let bridgeURL = "https://push.digues.me/"
    // Public half of BRIDGE_PRIVATE_JWK ("Digues push bridge key" in 1Password).
    static let bridgePublicKey = "BLuzCjWgstNnB0DbvJmqmLd-ReXYEAP5VY15HPaGqmT5tEmCnrC8ZJG7yOH1SNsCr0bMxKGU35VJNfu0DW3OZXk"

    #if DEBUG
        static let environmentPrefix = "sandbox:"
    #else
        static let environmentPrefix = ""
    #endif

    /// Same token while the APNs token, bridge and environment stay the same, so the core doesn't register a new one
    /// with the relay on every launch; a new bridge key or URL in an update seals it again. Every token made is kept, so
    /// going back to a build of the other APNs environment reuses its string and the relay doesn't store one more.
    static func webPush(apnsToken: Data, defaults: UserDefaults = .standard) throws -> String {
        let source = [plaintext(apnsToken), bridgeURL, bridgePublicKey].joined(separator: "|")
        var made = defaults.dictionary(forKey: "pushTokens") as? [String: String] ?? [:]
        if let current = defaults.string(forKey: "pushTokenSource"), let cached = defaults.string(forKey: "pushToken") {
            made[current] = cached
        }
        let token = try made[source] ?? make(plaintext: plaintext(apnsToken), bridgeKey: bridgePublicKey)
        made[source] = token
        defaults.set(made, forKey: "pushTokens")
        defaults.set(source, forKey: "pushTokenSource")
        defaults.set(token, forKey: "pushToken")
        return token
    }

    /// `webpush:<bridge>/<sealed token>|<receiver key>|<auth>`. The receiver key and auth only encrypt
    /// the "ping" payload, which the bridge ignores.
    static func make(plaintext: String, bridgeKey: String) throws -> String {
        let path = try sealed(plaintext, bridgeKey: bridgeKey, info: pushInfo)
        let receiver = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        let auth = SymmetricKey(size: .init(bitCount: 128)).withUnsafeBytes { Data($0) }
        return "webpush:\(bridgeURL)\(path)|\(base64URL(receiver))|\(base64URL(auth))"
    }

    static let pushInfo = "digues-push-v1"
    /// Its own key, so a push URL the relay saw can't register or unregister the device.
    static let registerInfo = "digues-register-v1"

    /// Ephemeral public key, nonce, ciphertext and tag, base64url.
    static func sealed(_ plaintext: String, bridgeKey: String, info: String) throws -> String {
        let bridge = try P256.KeyAgreement.PublicKey(x963Representation: base64URLDecoded(bridgeKey))
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: bridge)
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(), sharedInfo: Data(info.utf8), outputByteCount: 32)
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key)
        return base64URL(ephemeral.publicKey.x963Representation + sealed.nonce + sealed.ciphertext + sealed.tag)
    }

    static func plaintext(_ apnsToken: Data) -> String {
        environmentPrefix + apnsToken.map { String(format: "%02x", $0) }.joined()
    }

    static let pushRelayRegisterURL = "https://\(ChatmailRelay.pushDomain)/push-token"

    struct RelayTransportCredential: Decodable, Sendable {
        let addr: String
        let password: String
    }

    /// Remembers which `(addr, token)` pairs were registered on `chat.digues.me` in this launch so we don't re-POST.
    @MainActor final class DirectTokenCache {
        var synced: [String: String] = [:]
    }

    @MainActor private static let directCache = DirectTokenCache()
    @MainActor private static let directSyncCoalescer = Coalescer()
    @MainActor private static var latestDirectSync: DirectSyncRequest?

    private struct DirectSyncRequest {
        let client: any CoreClient
        let token: String
        let cache: DirectTokenCache
        let enabled: @MainActor () -> Bool
        let offline: @MainActor () -> Bool
        let send: @Sendable (String, String, String, String?) async -> Bool
    }

    /// Registers the current Web Push token directly with `chat.digues.me` for every configured profile that uses it.
    /// Core encrypts IMAP metadata tokens for `notifications.delta.chat`, so our relay can't read them without this.
    /// Skips Offline Mode, disabled/unauthorized notifications, and profiles whose proxy can't carry the request.
    @MainActor static func syncDirectRelayTokens(
        client: any CoreClient,
        token: String,
        authorized: Bool,
        enabled: @escaping @MainActor @autoclosure () -> Bool = NotificationPreferences.isEnabled(),
        offline: @escaping @MainActor @autoclosure () -> Bool = SyncPause.shared.isOn,
        cache: DirectTokenCache? = nil,
        send: @escaping @Sendable (String, String, String, String?) async -> Bool = registerOnPushRelay
    ) async {
        guard authorized, enabled(), !offline(), token.hasPrefix("webpush:\(bridgeURL)") else { return }
        latestDirectSync = DirectSyncRequest(
            client: client, token: token, cache: cache ?? directCache,
            enabled: enabled, offline: offline, send: send)
        await directSyncCoalescer.run {
            // Coalescer re-runs the first closure on follow-up passes, so read the newest request from stored state.
            guard let request = latestDirectSync else { return }
            latestDirectSync = nil
            await performDirectRelaySync(request)
        }.value
    }

    @MainActor private static func performDirectRelaySync(_ request: DirectSyncRequest) async {
        guard !Task.isCancelled, request.enabled(), !request.offline() else { return }
        guard let ids = try? await request.client.getAllAccountIds() else { return }
        let suffix = "@\(ChatmailRelay.pushDomain)"
        for accountId in ids {
            guard !Task.isCancelled, request.enabled(), !request.offline() else { return }
            guard (try? await request.client.isConfigured(accountId: accountId)) == true else { continue }
            guard let route = await relayRoute(client: request.client, accountId: accountId) else { continue }
            guard
                let transports = try? await request.client.request(
                    "list_transports", [accountId], as: [RelayTransportCredential].self)
            else { continue }
            for transport in transports {
                guard !Task.isCancelled, request.enabled(), !request.offline() else { return }
                let addr = transport.addr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard addr.hasSuffix(suffix), !transport.password.isEmpty else { continue }
                guard request.cache.synced[addr] != request.token else { continue }
                if await request.send(addr, transport.password, request.token, route.proxy) {
                    request.cache.synced[addr] = request.token
                }
            }
        }
    }

    @MainActor static func registerCurrentTokenIfNeeded(
        client: any CoreClient, authorized: Bool, defaults: UserDefaults = .standard
    ) async {
        guard let token = defaults.string(forKey: "pushToken"), !token.isEmpty else { return }
        await syncDirectRelayTokens(client: client, token: token, authorized: authorized)
    }

    /// Best-effort DELETE of the device token for every configured profile on `chat.digues.me`.
    @MainActor static func unregisterAllDirectRelayTokens(
        client: any CoreClient,
        defaults: UserDefaults = .standard,
        offline: Bool = SyncPause.shared.isOn,
        cache: DirectTokenCache? = nil,
        timeout: TimeInterval = 5,
        send: @Sendable (String, String, String, String?, TimeInterval) async -> Bool = deleteOnPushRelay
    ) async {
        guard !offline, let ids = try? await client.getAllAccountIds() else { return }
        for accountId in ids {
            guard !Task.isCancelled else { return }
            guard (try? await client.isConfigured(accountId: accountId)) == true else { continue }
            await unregisterDirectRelayTokens(
                client: client, accountId: accountId, defaults: defaults, offline: offline,
                cache: cache, timeout: timeout, send: send)
        }
    }

    /// Best-effort DELETE of the device token for every `chat.digues.me` transport of `accountId` (or one `address`).
    @MainActor static func unregisterDirectRelayTokens(
        client: any CoreClient,
        accountId: Int,
        address: String? = nil,
        defaults: UserDefaults = .standard,
        offline: Bool = SyncPause.shared.isOn,
        cache: DirectTokenCache? = nil,
        timeout: TimeInterval = 5,
        send: @Sendable (String, String, String, String?, TimeInterval) async -> Bool = deleteOnPushRelay
    ) async {
        let suffix = "@\(ChatmailRelay.pushDomain)"
        let target = address?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let target, !target.hasSuffix(suffix) { return }
        guard !offline, let token = defaults.string(forKey: "pushToken"), !token.isEmpty else { return }
        guard let route = await relayRoute(client: client, accountId: accountId),
            let transports = try? await client.request(
                "list_transports", [accountId], as: [RelayTransportCredential].self)
        else { return }
        let store = cache ?? directCache
        for transport in transports {
            let normalized = transport.addr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard normalized.hasSuffix(suffix), !transport.password.isEmpty else { continue }
            if let target, normalized != target { continue }
            // Cleared first so a sync running during the request can't keep a stale entry; a failed DELETE re-registers next sync.
            store.synced.removeValue(forKey: normalized)
            _ = await send(normalized, transport.password, token, route.proxy, timeout)
        }
    }

    /// How to reach `chat.digues.me` for a profile: `proxy` nil goes direct, otherwise through that proxy URL.
    struct RelayRoute: Equatable {
        let proxy: String?
    }

    /// nil when the request must not be made: the proxy settings can't be read, or the proxy in use can't carry it.
    /// An unset proxy_enabled reads as nil, which means off.
    @MainActor static func relayRoute(client: any CoreClient, accountId: Int) async -> RelayRoute? {
        do {
            guard try await client.getConfig(accountId: accountId, key: "proxy_enabled") == "1" else {
                return RelayRoute(proxy: nil)
            }
            // Core uses the first proxy of the list.
            let url = try await client.getConfig(accountId: accountId, key: "proxy_url")?
                .split(whereSeparator: \.isNewline).first.map(String.init)
            guard let url, proxyConfiguration(url) != nil else { return nil }
            return RelayRoute(proxy: url)
        } catch {
            return nil
        }
    }

    struct ParsedProxy: Equatable, Sendable {
        let scheme: String
        let host: String
        let port: UInt16
        let username: String?
        let password: String?
    }

    nonisolated static func parseProxy(_ url: String) -> ParsedProxy? {
        guard let parts = URLComponents(string: url), let rawHost = parts.host, !rawHost.isEmpty,
            let scheme = parts.scheme?.lowercased(), let defaultPort = ["socks5": 1080, "http": 80, "https": 443][scheme],
            let port = UInt16(exactly: parts.port ?? defaultPort), port > 0
        else { return nil }
        let host =
            if rawHost.hasPrefix("["), rawHost.hasSuffix("]"), rawHost.count > 2 {
                String(rawHost.dropFirst().dropLast())
            } else {
                rawHost
            }
        guard !host.isEmpty else { return nil }
        let hasCredentials = parts.user != nil || parts.password != nil
        return ParsedProxy(
            scheme: scheme, host: host, port: port,
            username: hasCredentials ? (parts.user ?? "") : nil,
            password: hasCredentials ? (parts.password ?? "") : nil)
    }

    /// SOCKS5, HTTP and HTTPS proxies as core reads them; nil for Shadowsocks and anything else.
    nonisolated static func proxyConfiguration(_ url: String) -> ProxyConfiguration? {
        guard let parsed = parseProxy(url), let port = NWEndpoint.Port(rawValue: parsed.port) else { return nil }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(parsed.host), port: port)
        var config =
            switch parsed.scheme {
            case "socks5": ProxyConfiguration(socksv5Proxy: endpoint)
            case "http": ProxyConfiguration(httpCONNECTProxy: endpoint)
            default: ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: NWProtocolTLS.Options())
            }
        if let username = parsed.username, let password = parsed.password {
            config.applyCredential(username: username, password: password)
        }
        config.allowFailover = false
        return config
    }

    @concurrent static func registerOnPushRelay(addr: String, password: String, token: String, proxy: String?) async
        -> Bool
    {
        await sendPushRelayRequest(method: "POST", addr: addr, password: password, token: token, proxy: proxy, timeout: 15)
    }

    @concurrent static func deleteOnPushRelay(
        addr: String, password: String, token: String, proxy: String?, timeout: TimeInterval
    ) async -> Bool {
        await sendPushRelayRequest(
            method: "DELETE", addr: addr, password: password, token: token, proxy: proxy, timeout: timeout)
    }

    /// Deletes every `chat.digues.me` account of the profile on the relay; throws unless at least one is deleted and none fail.
    @MainActor static func deleteRelayAccounts(
        client: any CoreClient,
        accountId: Int,
        cache: DirectTokenCache? = nil,
        send: @Sendable (String, String, String?, TimeInterval) async -> Bool = deleteAccountOnPushRelay
    ) async throws {
        let failure = OnboardingError(
            String(localized: "Couldn't delete the account on the server. Check your connection and try again."))
        guard let route = await relayRoute(client: client, accountId: accountId),
            let transports = try? await client.request(
                "list_transports", [accountId], as: [RelayTransportCredential].self)
        else { throw failure }
        let suffix = "@\(ChatmailRelay.pushDomain)"
        let matching = transports.compactMap { transport -> (addr: String, password: String)? in
            let addr = transport.addr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard addr.hasSuffix(suffix) else { return nil }
            return (addr, transport.password)
        }
        guard !matching.isEmpty else { throw failure }
        let store = cache ?? directCache
        for target in matching {
            guard !target.password.isEmpty else { throw failure }
            store.synced.removeValue(forKey: target.addr)
            guard await send(target.addr, target.password, route.proxy, 15) else { throw failure }
        }
    }

    @concurrent static func deleteAccountOnPushRelay(
        addr: String, password: String, proxy: String?, timeout: TimeInterval
    ) async -> Bool {
        await sendPushRelayRequest(
            method: "DELETE", url: relayAccountURL, addr: addr, password: password, token: nil,
            proxy: proxy, timeout: timeout)
    }

    static let relayAccountURL = "https://\(ChatmailRelay.pushDomain)/account"

    @concurrent private static func sendPushRelayRequest(
        method: String, url: String = pushRelayRegisterURL, addr: String, password: String, token: String?,
        proxy: String?, timeout: TimeInterval
    ) async -> Bool {
        guard let url = URL(string: url) else { return false }
        let session: URLSession
        if let proxy {
            guard let proxyConfig = proxyConfiguration(proxy) else { return false }
            let config = URLSessionConfiguration.ephemeral
            config.proxyConfigurations = [proxyConfig]
            session = URLSession(configuration: config)
        } else {
            session = .shared
        }
        defer { if proxy != nil { session.finishTasksAndInvalidate() } }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        let credentials = Data("\(addr):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        request.httpBody = token.map { Data($0.utf8) }
        let response = try? await session.data(for: request).1 as? HTTPURLResponse
        return response?.statusCode == 204
    }

    /// Use the previous installation's token even if notification permission has since been denied.
    @MainActor static func unsubscribeLegacyHeartbeats(
        defaults: UserDefaults = .standard, send: @Sendable (String) async -> Bool = unregister
    ) async {
        let key = "heartbeatsRegistered"
        guard defaults.bool(forKey: key),
            let source = defaults.string(forKey: "pushTokenSource")?.split(separator: "|").first,
            let body = try? sealed(String(source), bridgeKey: bridgePublicKey, info: registerInfo),
            await send(body)
        else { return }
        defaults.removeObject(forKey: key)
    }

    @concurrent private static func unregister(_ body: String) async -> Bool {
        guard let url = URL(string: bridgeURL + "unregister") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        let response = try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse
        return response?.statusCode == 204
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecoded(_ string: String) -> Data {
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        return Data(base64Encoded: s) ?? Data()
    }
}
