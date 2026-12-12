import CryptoKit
import Foundation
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
}
