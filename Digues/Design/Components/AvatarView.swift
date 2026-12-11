import SwiftUI
import UIKit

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

                if case .savedMessages = style {
                    // The icon's 30pt canvas is drawn for a 60pt avatar.
                    Image(decorative: "AvatarSavedMessages")
                        .resizable()
                        .frame(width: size / 2, height: size / 2)
                        .foregroundStyle(.white)
                } else if case .archived = style {
                    // A 26x25pt glyph drawn for a 60pt avatar.
                    Image(decorative: "AvatarArchive")
                        .resizable()
                        .frame(width: size * 26 / 60, height: size * 25 / 60)
                        .foregroundStyle(symbolColor)
                } else if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: (size * 0.45).rounded(), weight: .semibold))
                        .foregroundStyle(symbolColor)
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
        case .deviceMessages:
            accentGradient
        case .savedMessages:
            DiguesAvatarPalette.blueGradient
        case .contactRequests:
            DiguesAvatarPalette.contactRequestsGradient
        case .archived(let isActive):
            if isActive {
                DiguesAvatarPalette.blueGradient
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

    /// A hidden archive in the dark theme is a flat grey disc with a black box.
    private var symbolColor: Color {
        if case .archived(false) = style, theme.isDark { return .black }
        return .white
    }

    private var symbolName: String? {
        switch style {
        case .peer, .initials, .savedMessages, .archived:
            nil
        case .deviceMessages:
            "iphone"
        case .contactRequests:
            "person.crop.circle.badge.questionmark"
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
