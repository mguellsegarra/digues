import SwiftUI

/// Semantic color palette for `30x30pt` squircle Settings icons (spec §6.2).
public enum SettingsIconColor: Sendable, Hashable {
    case red
    case gray
    case green
    case cyan
    case blue
    case orange
    case purple
    case indigo
    case teal
    case custom(Color)

    public var color: Color {
        switch self {
        case .red: Color(hex: 0xFF453A)
        case .gray: Color(hex: 0x8E8E93)
        case .green: Color(hex: 0x34C759)
        case .cyan: Color(hex: 0x32ADE6)
        case .blue: Color(hex: 0x0A84FF)
        case .orange: Color(hex: 0xFF9F0A)
        case .purple: Color(hex: 0xAF52DE)
        case .indigo: Color(hex: 0x5E5CE6)
        case .teal: Color(hex: 0x00C7BE)
        case .custom(let color): color
        }
    }
}

/// `30x30pt` continuous squircle (`8pt` radius) badge with a centered white SF Symbol (spec §6.2).
public struct SettingsIconBadge: View {
    private let systemName: String
    private let backgroundColor: Color
    private let size: CGFloat
    @Environment(\.modernIconStyle) private var iconStyle
    @Environment(\.diguesTheme) private var theme

    public init(
        systemName: String,
        color: SettingsIconColor,
        size: CGFloat = DiguesMetrics.List.settingsIconSize
    ) {
        self.systemName = systemName
        self.backgroundColor = color.color
        self.size = size
    }

    public init(
        systemName: String,
        background: Color,
        size: CGFloat = DiguesMetrics.List.settingsIconSize
    ) {
        self.systemName = systemName
        self.backgroundColor = background
        self.size = size
    }

    public var body: some View {
        let cornerRadius = size * (DiguesMetrics.List.settingsIconRadius / DiguesMetrics.List.settingsIconSize)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            badgeBackground(shape: shape)

            // Each symbol fits the same box, so wide glyphs (a laptop, two gears) don't overflow the squircle.
            Image(systemName: systemName)
                .resizable()
                .fontWeight(.semibold)
                .scaledToFit()
                .frame(width: size * 0.62, height: size * 0.62)
                .foregroundStyle(glyphColor)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func badgeBackground(shape: RoundedRectangle) -> some View {
        switch iconStyle {
        case .colorful:
            shape
                .fill(backgroundColor)
                .overlay(
                    shape.fill(
                        LinearGradient(
                            colors: [.white.opacity(0.16), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                )
        case .tinted:
            shape
                .fill(theme.accent.opacity(theme.isDark ? 0.22 : 0.14))
                .overlay(shape.strokeBorder(theme.accent.opacity(0.35), lineWidth: 0.75))
        case .monochrome:
            shape
                .fill(theme.list.blockCardBackground)
                .overlay(shape.strokeBorder(theme.list.separator, lineWidth: 0.75))
        }
    }

    private var glyphColor: Color {
        switch iconStyle {
        case .colorful: .white
        case .tinted: theme.accent
        case .monochrome: theme.list.primaryText
        }
    }
}

// MARK: - Previews

private struct SettingsIconBadgePreviewContent: View {
    @Environment(\.diguesTheme) private var theme

    private let items: [(String, String, SettingsIconColor)] = [
        ("bell.badge.fill", "Notifications", .red),
        ("lock.fill", "Privacy & Security", .gray),
        ("checkmark.shield.fill", "Encryption", .green),
        ("paintbrush.fill", "Appearance", .cyan),
        ("folder.fill", "Chat Folders", .blue),
        ("laptopcomputer.and.iphone", "Devices", .orange),
        ("globe", "Language", .purple),
        ("bookmark.fill", "Saved Messages", .teal),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                HStack(spacing: 12) {
                    SettingsIconBadge(systemName: item.0, color: item.2)
                    Text(item.1)
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.list.disclosureChevron)
                }
                .padding(.horizontal, 16)
                .frame(height: DiguesMetrics.List.rowMinHeight)

                if index < items.count - 1 {
                    DiguesHairline()
                        .padding(.leading, 58)
                }
            }
        }
        .background(
            theme.list.blockCardBackground,
            in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous)
        )
        .padding(DiguesMetrics.List.insetGroupedMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.list.blocksBackground)
    }
}

#Preview("Light") {
    SettingsIconBadgePreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    SettingsIconBadgePreviewContent()
        .preferredColorScheme(.dark)
}
