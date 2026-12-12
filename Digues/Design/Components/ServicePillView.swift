import SwiftUI

/// Centered translucent chat service/system notice pill (`13pt` regular white, 7pt sides, 22pt per line).
public struct ServicePillView: View {
    @Environment(\.diguesTheme) private var theme

    @Environment(\.historySearchQuery) private var searchQuery

    private let text: String
    private let systemImage: String?
    private let leadingIcon: UIImage?
    private let reservesLeadingIcon: Bool
    private let useBlur: Bool

    public init(
        _ text: String,
        systemImage: String? = nil,
        leadingIcon: UIImage? = nil,
        reservesLeadingIcon: Bool = false,
        useBlur: Bool = false
    ) {
        self.text = text
        self.systemImage = systemImage
        self.leadingIcon = leadingIcon
        self.reservesLeadingIcon = reservesLeadingIcon
        self.useBlur = useBlur
    }

    public var body: some View {
        HStack(spacing: 5) {
            if reservesLeadingIcon || leadingIcon != nil {
                Group {
                    if let leadingIcon {
                        Image(uiImage: leadingIcon)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "app.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.bubbles.pillText.opacity(0.85))
                    }
                }
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.bubbles.pillText)
            }

            AttributedString(text).markingSearch(searchQuery)
                .textRenderer(SearchMatchRenderer(isDark: theme.isDark))
                .font(DiguesTypography.servicePill)
                .foregroundStyle(theme.bubbles.pillText)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, DiguesMetrics.Pills.servicePillHorizontalPadding)
        .padding(.vertical, DiguesMetrics.Pills.servicePillVerticalPadding)
        .background {
            let shape = RoundedRectangle(
                cornerRadius: DiguesMetrics.Pills.datePillHeight * 0.5,
                style: .continuous
            )
            if useBlur {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(theme.bubbles.servicePillBackground))
            } else {
                shape.fill(theme.bubbles.servicePillBackground)
            }
        }
        .background(HistoryBubbleMarker())
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Previews

private struct ServicePillPreviewContent: View {
    var body: some View {
        ZStack {
            ChatWallpaperView()

            VStack(spacing: 12) {
                ServicePillView("Marta created the group \"Weekend Trip\"")
                ServicePillView(
                    "Messages in this chat are now end-to-end encrypted",
                    systemImage: "lock.fill"
                )
                ServicePillView("Disappearing messages set to 7 days", useBlur: true)
            }
            .padding(.horizontal, 24)
        }
    }
}

#Preview("Light") {
    ServicePillPreviewContent()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    ServicePillPreviewContent()
        .preferredColorScheme(.dark)
}
