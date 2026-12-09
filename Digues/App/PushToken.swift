import CryptoKit
import Foundation

/// Web Push token for the core: notifications.delta.chat posts to our bridge, which forwards the push to APNs.
/// The APNs token travels encrypted in the bridge URL, so the bridge keeps no list of devices.
enum PushToken {
    static let bridgeURL = "https://digues-push.marc-7a1.workers.dev/"
    // Public half of BRIDGE_PRIVATE_JWK ("Digues push bridge key" in 1Password).
    static let bridgePublicKey = "BLuzCjWgstNnB0DbvJmqmLd-ReXYEAP5VY15HPaGqmT5tEmCnrC8ZJG7yOH1SNsCr0bMxKGU35VJNfu0DW3OZXk"

    #if DEBUG
        static let environmentPrefix = "sandbox:"
    #else
        static let environmentPrefix = ""
    #endif

    /// Same token for the same APNs token, so the core doesn't register a new one with the relay on every launch.
    static func webPush(apnsToken: Data, defaults: UserDefaults = .standard) throws -> String {
        let hex = apnsToken.map { String(format: "%02x", $0) }.joined()
        let key = "pushToken." + hex
        if let cached = defaults.string(forKey: key) { return cached }
        let token = try make(plaintext: environmentPrefix + hex, bridgeKey: bridgePublicKey)
        defaults.set(token, forKey: key)
        return token
    }

    /// `webpush:<bridge>/<sealed token>|<receiver key>|<auth>`. The receiver key and auth only encrypt
    /// the "ping" payload, which the bridge ignores.
    static func make(plaintext: String, bridgeKey: String) throws -> String {
        let bridge = try P256.KeyAgreement.PublicKey(x963Representation: base64URLDecoded(bridgeKey))
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: bridge)
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(), sharedInfo: Data("digues-push-v1".utf8), outputByteCount: 32)
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key)
        let path = ephemeral.publicKey.x963Representation + sealed.nonce + sealed.ciphertext + sealed.tag
        let receiver = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        let auth = SymmetricKey(size: .init(bitCount: 128)).withUnsafeBytes { Data($0) }
        return "webpush:\(bridgeURL)\(base64URL(path))|\(base64URL(receiver))|\(base64URL(auth))"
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
