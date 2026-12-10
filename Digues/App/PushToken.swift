import CryptoKit
import Foundation

/// Web Push token for the core: notifications.delta.chat posts to our bridge, which forwards the push to APNs.
/// The APNs token travels sealed in the bridge URL; the bridge only keeps it if the device registers for heartbeats.
enum PushToken {
    static let bridgeURL = "https://push.ondori.dev/"
    // Public half of BRIDGE_PRIVATE_JWK ("Digues push bridge key" in 1Password).
    static let bridgePublicKey = "BLuzCjWgstNnB0DbvJmqmLd-ReXYEAP5VY15HPaGqmT5tEmCnrC8ZJG7yOH1SNsCr0bMxKGU35VJNfu0DW3OZXk"

    #if DEBUG
        static let environmentPrefix = "sandbox:"
    #else
        static let environmentPrefix = ""
    #endif

    /// Same token while the APNs token, bridge and environment stay the same, so the core doesn't register a new one
    /// with the relay on every launch; a new bridge key or URL in an update seals it again.
    static func webPush(apnsToken: Data, defaults: UserDefaults = .standard) throws -> String {
        let hex = apnsToken.map { String(format: "%02x", $0) }.joined()
        let source = [environmentPrefix + hex, bridgeURL, bridgePublicKey].joined(separator: "|")
        if defaults.string(forKey: "pushTokenSource") == source, let cached = defaults.string(forKey: "pushToken") {
            return cached
        }
        let token = try make(plaintext: environmentPrefix + hex, bridgeKey: bridgePublicKey)
        defaults.set(source, forKey: "pushTokenSource")
        defaults.set(token, forKey: "pushToken")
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

    /// Lets the bridge send heartbeats to this device. It sees the device's IP; the token arrives sealed as in the push URL.
    static func registerForHeartbeats(_ webPushToken: String) async {
        let prefix = "webpush:" + bridgeURL
        guard webPushToken.hasPrefix(prefix), let url = URL(string: bridgeURL + "register") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(webPushToken.dropFirst(prefix.count).prefix { $0 != "|" }.utf8)
        // Without it the device only misses heartbeats; the next launch registers again.
        _ = try? await URLSession.shared.data(for: request)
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
