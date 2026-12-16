import Chatmail
import CryptoKit
import Foundation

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

    /// Registers the current Web Push token directly with `chat.digues.me` for every configured profile that uses it.
    /// Core encrypts IMAP metadata tokens for `notifications.delta.chat`, so our relay can't read them without this.
    /// Skips Offline Mode, disabled/unauthorized notifications, and profiles using a proxy (or unreadable proxy config).
    @MainActor static func syncDirectRelayTokens(
        client: any CoreClient,
        token: String,
        authorized: Bool,
        enabled: Bool = NotificationPreferences.isEnabled(),
        offline: Bool = SyncPause.shared.isOn,
        cache: DirectTokenCache? = nil,
        send: @escaping @Sendable (String, String, String) async -> Bool = registerOnPushRelay
    ) async {
        guard authorized, enabled, !offline, token.hasPrefix("webpush:\(bridgeURL)") else { return }
        let store = cache ?? directCache
        await directSyncCoalescer.run {
            await performDirectRelaySync(client: client, token: token, cache: store, send: send)
        }.value
    }

    @MainActor private static func performDirectRelaySync(
        client: any CoreClient,
        token: String,
        cache: DirectTokenCache,
        send: @Sendable (String, String, String) async -> Bool
    ) async {
        guard let ids = try? await client.getAllAccountIds() else { return }
        let suffix = "@\(ChatmailRelay.pushDomain)"
        for accountId in ids {
            guard !Task.isCancelled else { return }
            guard (try? await client.isConfigured(accountId: accountId)) == true else { continue }
            // Fail closed: never bypass a profile's proxy or leak IP if proxy_enabled cannot be read.
            guard let proxyRaw = try? await client.getConfig(accountId: accountId, key: "proxy_enabled"),
                proxyRaw != "1"
            else { continue }
            guard
                let transports = try? await client.request(
                    "list_transports", [accountId], as: [RelayTransportCredential].self)
            else { continue }
            for transport in transports {
                guard !Task.isCancelled else { return }
                let addr = transport.addr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard addr.hasSuffix(suffix), !transport.password.isEmpty else { continue }
                guard cache.synced[addr] != token else { continue }
                if await send(addr, transport.password, token) {
                    cache.synced[addr] = token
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

    /// Best-effort DELETE of the device token from `chat.digues.me` before removing that transport.
    @MainActor static func unregisterDirectRelayToken(
        client: any CoreClient,
        accountId: Int,
        address: String,
        defaults: UserDefaults = .standard,
        offline: Bool = SyncPause.shared.isOn,
        cache: DirectTokenCache? = nil,
        send: @Sendable (String, String, String) async -> Bool = deleteOnPushRelay
    ) async {
        let normalized = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !offline, normalized.hasSuffix("@\(ChatmailRelay.pushDomain)"),
            let token = defaults.string(forKey: "pushToken"), !token.isEmpty
        else { return }
        guard let proxyRaw = try? await client.getConfig(accountId: accountId, key: "proxy_enabled"),
            proxyRaw != "1"
        else { return }
        guard
            let transports = try? await client.request(
                "list_transports", [accountId], as: [RelayTransportCredential].self),
            let match = transports.first(where: {
                $0.addr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized
            }), !match.password.isEmpty
        else { return }
        if await send(normalized, match.password, token) {
            (cache ?? directCache).synced.removeValue(forKey: normalized)
        }
    }

    @concurrent static func registerOnPushRelay(addr: String, password: String, token: String) async -> Bool {
        await sendPushRelayRequest(method: "POST", addr: addr, password: password, token: token)
    }

    @concurrent static func deleteOnPushRelay(addr: String, password: String, token: String) async -> Bool {
        await sendPushRelayRequest(method: "DELETE", addr: addr, password: password, token: token)
    }

    @concurrent private static func sendPushRelayRequest(
        method: String, addr: String, password: String, token: String
    ) async -> Bool {
        guard let url = URL(string: pushRelayRegisterURL) else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        let credentials = Data("\(addr):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        request.httpBody = Data(token.utf8)
        let response = try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse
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
