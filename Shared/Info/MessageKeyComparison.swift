// Adapted from Parla (GPL-3.0-or-later), see NOTICE

import Chatmail
import CryptoKit
import Foundation

enum MessageKeyComparison {
    struct Result: Equatable, Sendable {
        let fingerprints: [String]
        let emojiCode: String
    }

    // Keep this order stable so different releases display the same code.
    nonisolated static let emojis: [String] = [
        "🍎", "🍐", "🍊", "🍋", "🍌", "🍉", "🍇", "🍓",
        "🍒", "🍍", "🥝", "🥑", "🥕", "🌽", "🍄", "🥨",
        "🐶", "🐱", "🐭", "🐰", "🦊", "🐻", "🐼", "🐨",
        "🐯", "🦁", "🐮", "🐷", "🐸", "🐵", "🐔", "🐧",
        "🦉", "🦋", "🐝", "🐢", "🐙", "🐳", "🦀", "🐌",
        "🌵", "🌴", "🌻", "🌈", "⭐", "⚡", "🔥", "💧",
        "⚽", "🏀", "🎾", "🎲", "🎸", "🎺", "🥁", "🎈",
        "🚲", "🚀", "🚁", "⛵", "🚂", "⌛", "💡", "🔑",
    ]

    nonisolated private static let maxInfoLength = 65536

    nonisolated private static let fingerprintRegex: NSRegularExpression? = {
        let line = "[0-9A-Fa-f]{4}(?: [0-9A-Fa-f]{4}){4}"
        let pattern = ":\n(" + line + "\n" + line + "(?:\n" + line + "\n[0-9A-Fa-f]{4})?)(?=\n\n|\n?\\z)"
        return try? NSRegularExpression(pattern: pattern)
    }()

    nonisolated static func readFingerprints(_ info: String) -> [String] {
        guard info.utf8.count <= maxInfoLength, let regex = fingerprintRegex else { return [] }
        let range = NSRange(info.startIndex..<info.endIndex, in: info)
        var fingerprints: [String] = []
        var exceeded = false
        regex.enumerateMatches(in: info, range: range) { match, _, stop in
            if fingerprints.count == 2 {
                exceeded = true
                stop.pointee = true
                return
            }
            guard let match, let capture = Range(match.range(at: 1), in: info) else { return }
            fingerprints.append(info[capture].uppercased())
        }
        guard !exceeded, fingerprints.count == 2, fingerprints[0] != fingerprints[1] else { return [] }
        return fingerprints
    }

    nonisolated static func emojiCode(_ firstFingerprint: String, _ secondFingerprint: String) -> String {
        var first = firstFingerprint.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\n", with: "")
        var second = secondFingerprint.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\n", with: "")
        if second.utf8.lexicographicallyPrecedes(first.utf8) {
            swap(&first, &second)
        }

        // Shared wire label for cross-client compatibility; do not rename.
        let pair = "Parla message key comparison v1\n" + first + "\n" + second
        let digest = Array(SHA256.hash(data: Data(pair.utf8)))

        var code = ""
        for index in 0..<10 {
            if index > 0 { code += index == 5 ? "\n" : " " }
            code += emojis[Int(digest[index] & 63)]
        }
        return code
    }

    nonisolated static func result(fromEncryptionInfo info: String) -> Result? {
        let fingerprints = readFingerprints(info)
        guard fingerprints.count == 2 else { return nil }
        return Result(fingerprints: fingerprints, emojiCode: emojiCode(fingerprints[0], fingerprints[1]))
    }

    static func load(client: any CoreClient, accountId: Int, contactId: Int) async -> Result? {
        do {
            let contact = try await client.peerContact(accountId: accountId, contactId: contactId)
            guard !Task.isCancelled, contact.e2eeAvail else { return nil }
            let info = try await client.request("get_contact_encryption_info", [accountId, contactId], as: String.self)
            guard !Task.isCancelled else { return nil }
            return result(fromEncryptionInfo: info)
        } catch {
            return nil
        }
    }

    static func load(client: any CoreClient, accountId: Int, chatId: Int) async -> Result? {
        do {
            let ids = try await client.request("get_chat_contacts", [accountId, chatId], as: [Int].self)
            guard !Task.isCancelled, let contactId = ids.first(where: { $0 > 9 }) else { return nil }
            return await load(client: client, accountId: accountId, contactId: contactId)
        } catch {
            return nil
        }
    }
}
