import SwiftUI

// MARK: - Palette & Initials

public enum DiguesAvatarPalette {
    /// Saved Messages and a shown archive.
    public static var blueGradient: (top: Color, bottom: Color) { peerGradients[5] }
    /// 7 deterministic peer avatar gradients (top lighter -> bottom saturated).
    public static let peerGradients: [(top: Color, bottom: Color)] = [
        (Color(hex: 0xFF885E), Color(hex: 0xFF516A)),  // 0 Red
        (Color(hex: 0xFFCD6A), Color(hex: 0xFFA85C)),  // 1 Orange
        (Color(hex: 0x82B1FF), Color(hex: 0x665FFF)),  // 2 Violet
        (Color(hex: 0xA0DE7E), Color(hex: 0x54CB68)),  // 3 Green
        (Color(hex: 0x00FCFD), Color(hex: 0x4ACCCD)),  // 4 Cyan
        (Color(hex: 0x72D5FD), Color(hex: 0x2A9EF1)),  // 5 Blue
        (Color(hex: 0xE0A2F3), Color(hex: 0xD669ED)),  // 6 Pink
    ]

    public static let accentSystemGradient: (top: Color, bottom: Color) = (
        Color(hex: 0x9A4AD6),
        Color(hex: 0xB5309A)
    )

    public static let contactRequestsGradient: (top: Color, bottom: Color) = (
        Color(hex: 0xFFCD6A),
        Color(hex: 0xFFA85C)
    )

    public static let deletedAccountGradient: (top: Color, bottom: Color) = (
        Color(hex: 0xCDCDCD),
        Color(hex: 0xB1B1B1)
    )

    public static let archivedInactiveLightGradient: (top: Color, bottom: Color) = (
        Color(hex: 0xDEDEE5),
        Color(hex: 0xC5C6CC)
    )

    public static let archivedInactiveDarkGradient: (top: Color, bottom: Color) = (
        Color(hex: 0x666666),
        Color(hex: 0x666666)
    )

    /// Deterministic gradient pair for `abs(id) % 7` (safe for `Int.min`).
    public static func gradient(for id: Int) -> (top: Color, bottom: Color) {
        let index = Int(id.magnitude % UInt(peerGradients.count))
        return peerGradients[index]
    }

    private static let paletteHues = peerGradients.map { hue(of: $0.bottom) }

    /// A person's key has the same colour in contact, chat and message records, even when their local IDs differ.
    static func gradient(for id: Int, coreColor: String?) -> (top: Color, bottom: Color) {
        guard let color = Color(coreHex: coreColor) else { return gradient(for: id) }
        let target = hue(of: color)
        func distance(_ index: Int) -> CGFloat {
            let difference = abs(paletteHues[index] - target)
            return min(difference, 1 - difference)
        }
        guard let index = paletteHues.indices.min(by: { distance($0) < distance($1) }) else { return gradient(for: id) }
        return peerGradients[index]
    }

    private static func hue(of color: Color) -> CGFloat {
        var hue: CGFloat = 0
        PlatformColor(color).getHue(&hue, saturation: nil, brightness: nil, alpha: nil)
        return hue
    }

    /// Digits and `#` are emoji scalars too; they only count with a presentation selector or keycap.
    static func isEmojiCharacter(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.count > 1)
    }

    /// Extracts 1–2 uppercase initials (first character of first and last word).
    public static func initials(for name: String) -> String {
        let words =
            name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
        guard let firstWord = words.first, let firstChar = firstWord.first else {
            return ""
        }
        // Two emojis overflow a small circle, so an emoji initial stands alone.
        if words.count >= 2, !isEmojiCharacter(firstChar), let lastChar = words.last?.first {
            return (String(firstChar) + String(lastChar)).uppercased()
        }
        return String(firstChar).uppercased()
    }
}

// MARK: - Style

public enum DiguesAvatarStyle: Sendable, Hashable {
    case peer(id: Int)
    case deviceMessages
    case savedMessages
    case contactRequests
    case archived(isActive: Bool)
    case deletedAccount
    case symbol(systemName: String, top: Color, bottom: Color)
    /// Initials on a gradient other than the one the id picks.
    case initials(top: Color, bottom: Color)
}
