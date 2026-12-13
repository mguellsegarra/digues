import Foundation

/// Pack and bot reference embedded in a `.tgs` Lottie JSON under `meta.stickerPack`.
struct StickerPackRef: Equatable, Sendable {
    let pack: String
    let part: String
    let number: String?
    let botInvite: BotInvite?

    struct BotInvite: Equatable, Sendable {
        /// Normalized QR string for core's `check_qr` / `secure_join`.
        let qr: String
        /// 40-char uppercase hex OpenPGP fingerprint.
        let fingerprint: String
        /// Bot's email address (`a=`), shown to the user before joining an unknown bot.
        let address: String
    }

    /// Plain text command sent to the bot to request this pack part.
    var command: String {
        if let number { return "/pack \(pack) \(number)" }
        return "/pack \(part)"
    }

    /// Parses `meta.stickerPack` from unpacked Lottie JSON bytes; nil when absent or invalid.
    nonisolated static func parse(json: Data) -> StickerPackRef? {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
            let meta = root["meta"] as? [String: Any],
            let entry = meta["stickerPack"] as? [String: Any],
            (entry["v"] as? Int) == 1,
            let pack = entry["pack"] as? String, isValidSlug(pack),
            let part = entry["part"] as? String, isValidSlug(part)
        else { return nil }
        let number: String?
        if let raw = entry["n"] as? String {
            guard isValidNumber(raw) else { return nil }
            number = raw
        } else {
            number = nil
        }
        let botInvite = (entry["bot"] as? String).flatMap(parseBotInvite)
        return StickerPackRef(pack: pack, part: part, number: number, botInvite: botInvite)
    }

    /// Validates a 1:1 SecureJoin contact invite without touching core; rejects group, broadcast and malformed links.
    nonisolated static func parseBotInvite(_ raw: String) -> BotInvite? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
            ["https", "openpgp4fpr"].contains(url.scheme?.lowercased()),
            case .qr(let qr)? = DeepLink(url)
        else { return nil }

        let payload: String
        let separator: Character
        if url.scheme?.lowercased() == "openpgp4fpr" {
            let prefix = "openpgp4fpr:"
            guard qr.lowercased().hasPrefix(prefix) else { return nil }
            payload = String(qr.dropFirst(prefix.count))
            separator = "#"
        } else {
            guard let hash = qr.firstIndex(of: "#") else { return nil }
            payload = String(qr[qr.index(after: hash)...])
            separator = "&"
        }

        let fprPart: Substring
        let paramsPart: Substring
        if let split = payload.firstIndex(of: separator) {
            fprPart = payload[..<split]
            paramsPart = payload[payload.index(after: split)...]
        } else {
            return nil
        }

        guard fprPart.count == 40, fprPart.unicodeScalars.allSatisfy(isASCIIHex) else { return nil }
        var params: [String: String] = [:]
        for pair in paramsPart.split(separator: "&", omittingEmptySubsequences: true) {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = String(pair[..<eq]).lowercased()
            let rawValue = String(pair[pair.index(after: eq)...])
            guard params[key] == nil,
                let value = rawValue.replacing("+", with: " ").removingPercentEncoding
            else { return nil }
            params[key] = value
        }

        // Only 1:1 contact invites: reject group (`g`), broadcast/channel (`b`, `j`, `x`) and invites missing `a`/`i`/`s`.
        guard params["g"] == nil, params["x"] == nil, params["b"] == nil, params["j"] == nil,
            let address = params["a"], isValidAddress(address),
            let invite = params["i"], !invite.isEmpty,
            let auth = params["s"], !auth.isEmpty
        else { return nil }

        return BotInvite(qr: qr, fingerprint: String(fprPart).uppercased(), address: address)
    }

    private nonisolated static func isValidSlug(_ value: String) -> Bool {
        guard (1...64).contains(value.utf8.count), !value.hasPrefix("-"), !value.hasSuffix("-") else { return false }
        return value.utf8.allSatisfy { b in
            (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 45
        }
    }

    private nonisolated static func isValidNumber(_ value: String) -> Bool {
        guard (1...6).contains(value.utf8.count) else { return false }
        return value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private nonisolated static func isASCIIHex(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (48...57).contains(v) || (65...70).contains(v) || (97...102).contains(v)
    }

    /// Printable ASCII email address only (no whitespace, control, bidi or homoglyph characters).
    private nonisolated static func isValidAddress(_ value: String) -> Bool {
        guard (3...128).contains(value.utf8.count),
            let at = value.firstIndex(of: "@"), at != value.startIndex, value.index(after: at) != value.endIndex,
            value.utf8.allSatisfy({ (0x21...0x7E).contains($0) })
        else { return false }
        return true
    }
}
