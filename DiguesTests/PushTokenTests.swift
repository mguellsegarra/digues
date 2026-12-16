import Chatmail
import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import Digues

@Suite(.serialized)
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

    @MainActor @Test(.timeLimit(.minutes(1))) func directRelaySyncFollowUpUsesLatestToken() async {
        let core = DirectPushCore()
        let cache = PushToken.DirectTokenCache()
        let token1 = "webpush:\(PushToken.bridgeURL)\(String(repeating: "a", count: 64))|key1|auth1"
        let token2 = "webpush:\(PushToken.bridgeURL)\(String(repeating: "b", count: 64))|key2|auth2"

        let firstStarted = AsyncStream<Void>.makeStream()
        let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
        let sent = Mutex<[(String, String)]>([])

        let first = Task { @MainActor in
            await PushToken.syncDirectRelayTokens(
                client: core, token: token1, authorized: true, enabled: true, offline: false, cache: cache
            ) { addr, _, tok, _ in
                let shouldHold = sent.withLock { list -> Bool in
                    list.append((addr, tok))
                    return list.count == 1
                }
                if shouldHold {
                    await withCheckedContinuation { cont in
                        gate.withLock { $0 = cont }
                        firstStarted.continuation.yield()
                        firstStarted.continuation.finish()
                    }
                }
                return true
            }
        }

        for await _ in firstStarted.stream { break }

        let second = Task { @MainActor in
            await PushToken.syncDirectRelayTokens(
                client: core, token: token2, authorized: true, enabled: true, offline: false, cache: cache
            ) { addr, _, tok, _ in
                sent.withLock { $0.append((addr, tok)) }
                return true
            }
        }

        // Lets the second sync queue behind the first before the first finishes.
        await Task.yield()
        gate.withLock { $0 }?.resume()
        await first.value
        await second.value

        #expect(cache.synced["me@chat.digues.me"] == token2)
        #expect(cache.synced["socks@chat.digues.me"] == token2)
        #expect(sent.withLock { $0.contains { $0.0 == "me@chat.digues.me" && $0.1 == token2 } })
        #expect(sent.withLock { $0.contains { $0.0 == "socks@chat.digues.me" && $0.1 == token2 } })
    }

    @MainActor @Test func directRelaySyncRechecksOfflineBeforeEachSend() async {
        let core = DirectPushCore()
        let cache = PushToken.DirectTokenCache()
        let token = "webpush:\(PushToken.bridgeURL)\(String(repeating: "c", count: 64))|key|auth"
        var offline = false
        let sent = Mutex<[String]>([])

        await PushToken.syncDirectRelayTokens(
            client: core, token: token, authorized: true, enabled: true, offline: offline, cache: cache
        ) { addr, _, _, _ in
            sent.withLock { $0.append(addr) }
            await MainActor.run { offline = true }
            return true
        }

        // Flipping offline after the first account's send stops the second account from sending.
        #expect(sent.withLock { $0 } == ["me@chat.digues.me"])
    }

    @MainActor @Test func unregisterOnProfileDeletionDeletesAllPushRelayTransportsWithShortTimeout() async throws {
        let core = DirectPushCore()
        let cache = PushToken.DirectTokenCache()
        let suite = "PushTokenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let token = "webpush:\(PushToken.bridgeURL)\(String(repeating: "d", count: 64))|key|auth"
        defaults.set(token, forKey: "pushToken")
        cache.synced["me@chat.digues.me"] = token
        cache.synced["socks@chat.digues.me"] = token

        let deleted = Mutex<[(String, String, String, String?, TimeInterval)]>([])
        await PushToken.unregisterDirectRelayTokens(
            client: core, accountId: 1, defaults: defaults, offline: false, cache: cache
        ) { addr, pass, tok, proxy, timeout in
            deleted.withLock { $0.append((addr, pass, tok, proxy, timeout)) }
            return true
        }

        let calls = deleted.withLock { $0 }
        #expect(calls.count == 1)
        #expect(calls.first?.0 == "me@chat.digues.me")
        #expect(calls.first?.1 == "p2")
        #expect(calls.first?.2 == token)
        #expect(calls.first?.3 == nil)
        #expect(calls.first?.4 == 5)
        #expect(cache.synced["me@chat.digues.me"] == nil)
        #expect(cache.synced["socks@chat.digues.me"] == token)
    }

    @MainActor @Test func deleteAccountRunsUnregisterHookBeforeRemovingAccount() async throws {
        let core = DirectPushCore()
        let suite = "PushTokenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var events: [String] = []
        let model = AppModel(
            client: core,
            defaults: defaults,
            withAccountRemoval: { accountId, remove in
                events.append("remove:\(accountId)")
                try await remove()
            },
            beforeAccountRemoval: { _, accountId in
                events.append("unregister:\(accountId)")
            })

        try await model.deleteAccount(1)
        #expect(events == ["unregister:1", "remove:1"])
    }

    @Test func proxyParsingValidatesPortsStripsIPv6BracketsAndSupportsUserOnlyCredentials() throws {
        #expect(PushToken.parseProxy("socks5://proxy.example:99999") == nil)
        #expect(PushToken.proxyConfiguration("socks5://proxy.example:99999") == nil)
        #expect(PushToken.parseProxy("socks5://proxy.example:0") == nil)
        #expect(PushToken.proxyConfiguration("socks5://proxy.example:0") == nil)

        let ipv6 = try #require(PushToken.parseProxy("socks5://[::1]:1080"))
        #expect(ipv6.host == "::1")
        #expect(ipv6.port == 1080)
        #expect(PushToken.proxyConfiguration("socks5://[::1]:1080") != nil)

        let userOnly = try #require(PushToken.parseProxy("socks5://alice@proxy.example:1080"))
        #expect(userOnly.username == "alice")
        #expect(userOnly.password == "")
        #expect(PushToken.proxyConfiguration("socks5://alice@proxy.example:1080") != nil)
    }

    @Test func deleteRelayAccountsRequiresMatchingTransportAndPasswordAndSupportsRetry() async throws {
        let core = DeleteRelayCore()
        // Account 1 has no chat.digues.me transport -> must fail instead of silently succeeding.
        await #expect(throws: Error.self) {
            try await PushToken.deleteRelayAccounts(client: core, accountId: 1) { _, _, _, _ in true }
        }
        // Account 2 has an empty password -> must fail instead of skipping.
        await #expect(throws: Error.self) {
            try await PushToken.deleteRelayAccounts(client: core, accountId: 2) { _, _, _, _ in true }
        }
        // Account 3 has two chat.digues.me transports: fail the second, then retry and succeed.
        let attempts = Mutex<[String]>([])
        await #expect(throws: Error.self) {
            try await PushToken.deleteRelayAccounts(client: core, accountId: 3) { addr, _, _, _ in
                attempts.withLock { $0.append(addr) }
                return addr == "first@chat.digues.me"
            }
        }
        #expect(attempts.withLock { $0 } == ["first@chat.digues.me", "second@chat.digues.me"])

        attempts.withLock { $0.removeAll() }
        try await PushToken.deleteRelayAccounts(client: core, accountId: 3) { addr, _, _, _ in
            attempts.withLock { $0.append(addr) }
            return true
        }
        #expect(attempts.withLock { $0 } == ["first@chat.digues.me", "second@chat.digues.me"])
    }
}

private final class DeleteRelayCore: CoreClient {
    func request<Result: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as type: Result.Type
    ) async throws -> Result {
        let json: String
        switch method {
        case "get_config":
            json = "null"
        case "list_transports":
            switch params.first as? Int ?? 0 {
            case 1:
                json = #"[{"addr":"me@nine.testrun.org","password":"p1"}]"#
            case 2:
                json = #"[{"addr":"empty@chat.digues.me","password":""}]"#
            default:
                json =
                    #"[{"addr":"first@chat.digues.me","password":"p1"},{"addr":"second@chat.digues.me","password":"p2"}]"#
            }
        default:
            json = "null"
        }
        return try JSONDecoder().decode(Result.self, from: Data(json.utf8))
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
    ("socks5://u@proxy.example:1080", true),
    ("socks5://[::1]:1080", true),
    ("socks5://proxy.example", true),
    ("http://proxy.example:3128", true),
    ("https://proxy.example", true),
    ("socks5://proxy.example:99999", false),
    ("socks5://proxy.example:0", false),
    ("ss://YWVzLTI1Ni1nY206cGFzcw@proxy.example:8388", false),
    ("ftp://proxy.example:21", false),
    ("not a url", false),
])
func relayProxyTypes(url: String, supported: Bool) {
    #expect((PushToken.proxyConfiguration(url) != nil) == supported)
}
