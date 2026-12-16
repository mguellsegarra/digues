import Chatmail
import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import Digues

struct PushTokenTests {
    @MainActor @Test func legacyHeartbeatsRetryUntilUnsubscribed() async throws {
        let suite = "PushTokenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "heartbeatsRegistered")
        _ = try PushToken.webPush(apnsToken: Data(repeating: 3, count: 32), defaults: defaults)
        await PushToken.unsubscribeLegacyHeartbeats(defaults: defaults) { _ in false }
        #expect(defaults.bool(forKey: "heartbeatsRegistered"))
        await PushToken.unsubscribeLegacyHeartbeats(defaults: defaults) { !$0.isEmpty }
        #expect(!defaults.bool(forKey: "heartbeatsRegistered"))
        await PushToken.unsubscribeLegacyHeartbeats(defaults: defaults) { _ in
            Issue.record("Already unsubscribed")
            return false
        }
    }

    /// Mirrors the bridge's decryption (push-bridge/src/index.js).
    private func open(_ sealed: String, with bridge: P256.KeyAgreement.PrivateKey, info: String) throws -> String {
        let raw = PushToken.base64URLDecoded(sealed)
        let ephemeral = try P256.KeyAgreement.PublicKey(x963Representation: raw.prefix(65))
        let key = try bridge.sharedSecretFromKeyAgreement(with: ephemeral).hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(), sharedInfo: Data(info.utf8), outputByteCount: 32)
        let box = try AES.GCM.SealedBox(
            nonce: AES.GCM.Nonce(data: raw.dropFirst(65).prefix(12)), ciphertext: raw.dropFirst(77).dropLast(16),
            tag: raw.suffix(16))
        return String(decoding: try AES.GCM.open(box, using: key), as: UTF8.self)
    }

    @Test func theBridgeCanOpenTheSealedToken() throws {
        let bridge = P256.KeyAgreement.PrivateKey()
        let token = try PushToken.make(
            plaintext: "sandbox:abcd", bridgeKey: PushToken.base64URL(bridge.publicKey.x963Representation))

        let fields = token.split(separator: "|").map(String.init)
        #expect(fields.count == 3)
        let url = try #require(fields.first?.dropFirst("webpush:".count))
        #expect(url.hasPrefix(PushToken.bridgeURL))
        let sealed = String(url.dropFirst(PushToken.bridgeURL.count))
        #expect(try open(sealed, with: bridge, info: "digues-push-v1") == "sandbox:abcd")
        #expect(throws: (any Error).self) { try open(sealed, with: bridge, info: "digues-register-v1") }
        #expect(PushToken.base64URLDecoded(fields[1]).count == 65)
        #expect(PushToken.base64URLDecoded(fields[2]).count == 16)
    }

    /// `/register` and `/unregister` take the same token under their own key, so a push URL can't be replayed there.
    @Test func theBridgeCanOpenTheRegistrationToken() throws {
        let bridge = P256.KeyAgreement.PrivateKey()
        let sealed = try PushToken.sealed(
            "sandbox:abcd", bridgeKey: PushToken.base64URL(bridge.publicKey.x963Representation), info: PushToken.registerInfo)
        #expect(try open(sealed, with: bridge, info: "digues-register-v1") == "sandbox:abcd")
        #expect(throws: (any Error).self) { try open(sealed, with: bridge, info: "digues-push-v1") }
    }

    @Test func aTokenFitsTheCorePadding() throws {
        let token = try PushToken.make(
            plaintext: "sandbox:" + String(repeating: "ab", count: 32), bridgeKey: PushToken.bridgePublicKey)
        #expect(token.utf8.count <= 512)
    }

    @Test func theSameAPNsTokenGivesTheSameWebPushToken() throws {
        let suite = "PushTokenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let apns = Data(repeating: 7, count: 32)
        let first = try PushToken.webPush(apnsToken: apns, defaults: defaults)
        #expect(try PushToken.webPush(apnsToken: apns, defaults: defaults) == first)
        let other = try PushToken.webPush(apnsToken: Data(repeating: 8, count: 32), defaults: defaults)
        #expect(other != first)
        // Switching back to the build of the other APNs environment reuses its token.
        #expect(try PushToken.webPush(apnsToken: apns, defaults: defaults) == first)
        #expect(try PushToken.webPush(apnsToken: Data(repeating: 8, count: 32), defaults: defaults) == other)
    }

    @MainActor @Test func directRelayTokenSyncRespectsGuardsAndRetriesFailures() async {
        let core = DirectPushCore()
        let cache = PushToken.DirectTokenCache()
        let token = "webpush:\(PushToken.bridgeURL)\(String(repeating: "a", count: 64))|key|auth"
        let sent = Mutex<[(String, String, String, String?)]>([])

        // Unauthorized, disabled, or offline must never call send.
        await PushToken.syncDirectRelayTokens(
            client: core, token: token, authorized: false, enabled: true, offline: false, cache: cache
        ) { a, p, t, proxy in
            sent.withLock { $0.append((a, p, t, proxy)) }
            return true
        }
        await PushToken.syncDirectRelayTokens(
            client: core, token: token, authorized: true, enabled: false, offline: false, cache: cache
        ) { a, p, t, proxy in
            sent.withLock { $0.append((a, p, t, proxy)) }
            return true
        }
        await PushToken.syncDirectRelayTokens(
            client: core, token: token, authorized: true, enabled: true, offline: true, cache: cache
        ) { a, p, t, proxy in
            sent.withLock { $0.append((a, p, t, proxy)) }
            return true
        }
        #expect(sent.withLock { $0.isEmpty })

        // First attempt fails -> not cached; account 2 (Shadowsocks) and nine.testrun.org are skipped, and
        // account 3 goes through its SOCKS5 proxy.
        await PushToken.syncDirectRelayTokens(
            client: core, token: token, authorized: true, enabled: true, offline: false, cache: cache
        ) { a, p, t, proxy in
            sent.withLock { $0.append((a, p, t, proxy)) }
            return false
        }
        #expect(sent.withLock { $0.map(\.0) } == ["me@chat.digues.me", "socks@chat.digues.me"])
        #expect(sent.withLock { $0.map(\.3) } == [nil, "socks5://u:p@proxy.example:1080"])

        // Retry succeeds -> cached; third call is deduplicated.
        await PushToken.syncDirectRelayTokens(
            client: core, token: token, authorized: true, enabled: true, offline: false, cache: cache
        ) { a, p, t, proxy in
            sent.withLock { $0.append((a, p, t, proxy)) }
            return true
        }
        await PushToken.syncDirectRelayTokens(
            client: core, token: token, authorized: true, enabled: true, offline: false, cache: cache
        ) { a, p, t, proxy in
            sent.withLock { $0.append((a, p, t, proxy)) }
            return true
        }
        #expect(sent.withLock { $0.count } == 4)
    }
}

private final class DirectPushCore: CoreClient {
    func request<Result: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as type: Result.Type
    ) async throws -> Result {
        let json: String
        switch method {
        case "get_all_account_ids":
            json = "[1, 2, 3]"
        case "is_configured":
            json = "true"
        case "get_config":
            let accountId = params.first as? Int ?? 0
            let key = params.dropFirst().first as? String ?? ""
            // Account 1 never set proxy_enabled: core returns null, which must count as off.
            switch (accountId, key) {
            case (2, "proxy_enabled"), (3, "proxy_enabled"): json = "\"1\""
            case (2, "proxy_url"): json = "\"ss://YWVzLTI1Ni1nY206cGFzcw@proxy.example:8388\""
            case (3, "proxy_url"): json = "\"socks5://u:p@proxy.example:1080\\nhttp://second.example\""
            default: json = "null"
            }
        case "list_transports":
            let accountId = params.first as? Int ?? 0
            if accountId == 1 {
                json =
                    #"[{"addr":"me@nine.testrun.org","password":"p1"},{"addr":"me@chat.digues.me","password":"p2"}]"#
            } else if accountId == 2 {
                json = #"[{"addr":"proxied@chat.digues.me","password":"p3"}]"#
            } else {
                json = #"[{"addr":"socks@chat.digues.me","password":"p4"}]"#
            }
        default:
            json = "null"
        }
        return try JSONDecoder().decode(Result.self, from: Data(json.utf8))
    }
}

@Test(arguments: [
    ("socks5://u:p@proxy.example:1080", true),
    ("socks5://proxy.example", true),
    ("http://proxy.example:3128", true),
    ("https://proxy.example", true),
    ("ss://YWVzLTI1Ni1nY206cGFzcw@proxy.example:8388", false),
    ("ftp://proxy.example:21", false),
    ("not a url", false),
])
func relayProxyTypes(url: String, supported: Bool) {
    #expect((PushToken.proxyConfiguration(url) != nil) == supported)
}
