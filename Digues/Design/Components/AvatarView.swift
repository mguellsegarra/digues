import SwiftUI
import UIKit

// MARK: - Palette & Initials

public enum DiguesAvatarPalette {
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
        Color(hex: 0x525252)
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
        UIColor(color).getHue(&hue, saturation: nil, brightness: nil, alpha: nil)
        return hue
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
        if words.count >= 2, !BubbleContentKind.isLargeEmoji(String(firstChar)), let lastChar = words.last?.first {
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

// MARK: - AvatarView

public struct AvatarView: View {
    @Environment(\.diguesTheme) private var theme

    private let style: DiguesAvatarStyle
    private let coreColor: String?
    private let name: String
    private let image: UIImage?
    private let size: CGFloat
    private let isOnline: Bool
    private let onlineRingColor: Color?

    public init(
        id: Int,
        name: String,
        coreColor: String? = nil,
        image: UIImage? = nil,
        size: CGFloat = DiguesMetrics.ChatList.avatarSize,
        isOnline: Bool = false,
        onlineRingColor: Color? = nil
    ) {
        self.style = .peer(id: id)
        self.coreColor = coreColor
        self.name = name
        self.image = image
        self.size = size
        self.isOnline = isOnline
        self.onlineRingColor = onlineRingColor
    }

    public init(
        style: DiguesAvatarStyle,
        name: String = "",
        image: UIImage? = nil,
        size: CGFloat = DiguesMetrics.ChatList.avatarSize,
        isOnline: Bool = false,
        onlineRingColor: Color? = nil
    ) {
        self.style = style
        self.coreColor = nil
        self.name = name
        self.image = image
        self.size = size
        self.isOnline = isOnline
        self.onlineRingColor = onlineRingColor
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            avatarCircle
                .frame(width: size, height: size)
                .clipShape(Circle())

            if isOnline {
                onlineBadge
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
    }

    @ViewBuilder
    private var avatarCircle: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            let pair = gradientColors
            ZStack {
                LinearGradient(
                    colors: [pair.top, pair.bottom],
                    startPoint: .top,
                    endPoint: .bottom
                )

                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: (size * 0.45).rounded(), weight: .semibold))
                        .foregroundStyle(.white)
                } else {
                    let letters = DiguesAvatarPalette.initials(for: name)
                    if !letters.isEmpty {
                        Text(letters)
                            .font(DiguesTypography.avatarInitials(diameter: size))
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                    } else {
                        Image(systemName: "person.fill")
                            .font(.system(size: (size * 0.44).rounded(), weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    private var onlineBadge: some View {
        let scale = size / DiguesMetrics.ChatList.avatarSize
        let outerDiameter = max(10, (DiguesMetrics.ChatList.onlineDotOuterSize * scale).rounded())
        let ringWidth = max(1.5, (DiguesMetrics.ChatList.onlineDotRingWidth * scale))
        let ringColor = onlineRingColor ?? theme.chatList.background

        return Circle()
            .fill(theme.chatList.onlineDot)
            .frame(width: outerDiameter - ringWidth * 2, height: outerDiameter - ringWidth * 2)
            .padding(ringWidth)
            .background(Circle().fill(ringColor))
            .offset(x: 1, y: 1)
    }

    private var gradientColors: (top: Color, bottom: Color) {
        switch style {
        case .peer(let id):
            DiguesAvatarPalette.gradient(for: id, coreColor: coreColor)
        case .deviceMessages, .savedMessages:
            accentGradient
        case .contactRequests:
            DiguesAvatarPalette.contactRequestsGradient
        case .archived(let isActive):
            if isActive {
                accentGradient
            } else if theme.isDark {
                DiguesAvatarPalette.archivedInactiveDarkGradient
            } else {
                DiguesAvatarPalette.archivedInactiveLightGradient
            }
        case .deletedAccount:
            DiguesAvatarPalette.deletedAccountGradient
        case .symbol(_, let top, let bottom), .initials(let top, let bottom):
            (top, bottom)
        }
    }

    /// The preset's own accent keeps the drawn gradient; a custom accent tints the system avatars.
    private var accentGradient: (top: Color, bottom: Color) {
        guard theme.accent != theme.preset.theme.accent else { return DiguesAvatarPalette.accentSystemGradient }
        return (theme.accent.mix(with: .white, by: 0.2), theme.accent)
    }

    private var symbolName: String? {
        switch style {
        case .peer, .initials:
            nil
        case .deviceMessages:
            "iphone"
        case .savedMessages:
            "bookmark.fill"
        case .contactRequests:
            "person.crop.circle.badge.questionmark"
        case .archived:
            "archivebox.fill"
        case .deletedAccount:
            "person.fill"
        case .symbol(let name, _, _):
            name
        }
    }

    private var accessibilityTitle: String {
        if !name.isEmpty { return name }
        switch style {
        case .peer, .initials:
            return String(localized: "Avatar")
        case .deviceMessages:
            return String(localized: "Device Messages")
        case .savedMessages:
            return String(localized: "Saved Messages")
        case .contactRequests:
            return String(localized: "Contact Requests")
        case .archived:
            return String(localized: "Archived Chats")
        case .deletedAccount:
            return String(localized: "Deleted Account")
        case .symbol:
            return String(localized: "Avatar")
        }
    }
}

// MARK: - Previews

private struct AvatarPreviewContent: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 12) {
                ForEach(0..<7, id: \.self) { id in
                    AvatarView(id: id, name: "User \(id)", size: 44)
                }
            }

            HStack(spacing: 16) {
                AvatarView(id: 3, name: "Alice Example", size: 38)
                AvatarView(id: 5, name: "Bob Example", size: 40)
                AvatarView(id: 0, name: "Carol Example", size: 60, isOnline: true)
                AvatarView(id: 2, name: "Digues", size: 72)
            }

            HStack(spacing: 16) {
                AvatarView(style: .deviceMessages, size: 52)
                AvatarView(style: .contactRequests, size: 52)
                AvatarView(style: .savedMessages, size: 52)
                AvatarView(style: .archived(isActive: false), size: 52)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.chatList.background)
    }
}

#Preview("Light") {
    AvatarPreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    AvatarPreviewContent()
        .preferredColorScheme(.dark)
}
