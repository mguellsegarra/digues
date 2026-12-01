import SwiftUI

struct AppearanceSettingsView: View {
    let accountId: Int
    let profile: SettingsProfile
    @Environment(AppearanceStore.self) private var appearance

    var body: some View {
        List {
            Section {
                VStack(spacing: 0) {
                    AppearancePreviewCard(
                        author: profile.name,
                        nameColor: appearance.settings.profileColors?[accountId]?.name?.last.map { Color(hex: $0) })
                    ChatThemeStrip(selected: appearance.settings.currentStyleID)
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)

                TabNavigationLink {
                    ChatThemesView()
                } label: {
                    Text("Chat Themes")
                }
                .listRowInsets(.horizontal, 16)
                TabNavigationLink {
                    ChatBackgroundView()
                } label: {
                    Text("Chat Wallpaper")
                }
                .listRowInsets(.horizontal, 16)
                TabNavigationLink {
                    YourColorView(accountId: accountId, profile: profile)
                } label: {
                    Text("Your Color")
                    Spacer(minLength: 8)
                    ProfileColorSwatch(colors: appearance.settings.profileColors?[accountId])
                }
                .listRowInsets(.horizontal, 16)
            } header: {
                AppearanceHeading(
                    title: appearance.settings.autoNightMode == .disabled ? "Color Theme" : "Color Theme — Auto-Night Mode")
            }
            NightModeSection()
            Section {
                TabNavigationLink {
                    MessageAppearanceEditor(kind: .textSize)
                } label: {
                    Text("Text Size")
                    Spacer(minLength: 8)
                    Text(MessageAppearanceStore.shared.textSizeLabel).foregroundStyle(.secondary)
                }
                TabNavigationLink {
                    MessageAppearanceEditor(kind: .corners)
                } label: {
                    Text("Message Corners")
                }
                AppearanceMediaRows()
            }
            .listRowInsets(.horizontal, 16)
            AppearanceExtrasSections()
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Appearance")
    }

}

extension View {
    func appearanceList(topInset: CGFloat? = nil, sectionSpacing: CGFloat = 36) -> some View {
        modifier(AppearanceListStyle(topInset: topInset, sectionSpacing: sectionSpacing))
    }
}

struct AppearanceHeading: View {
    let title: LocalizedStringKey
    @Environment(\.diguesTheme) private var theme
    var body: some View {
        Text(title)
            .textCase(.uppercase)
            .font(DiguesTypography.listSectionHeader)
            .foregroundStyle(theme.list.sectionHeaderText)
            .accessibilityAddTraits(.isHeader)
            .listRowInsets(.horizontal, 16)
    }
}

private struct AppearanceListStyle: ViewModifier {
    let topInset: CGFloat?
    let sectionSpacing: CGFloat
    @Environment(\.diguesTheme) private var theme

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .contentMargins(.top, topInset, for: .scrollContent)
            .listSectionSpacing(sectionSpacing)
            .environment(\.defaultMinListRowHeight, 53.5)
            .font(DiguesTypography.listRowTitle)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .tint(theme.accent)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// The sample sizes itself from its messages, so a change of text size never clips the reply.
struct AppearancePreviewCard: View {
    var author = String(localized: "Bob Harris")
    var nameColor: Color?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            SampleBubble(
                text: String(localized: "Do you know what time it is?"), direction: .incoming, time: Self.time,
                quoteAuthor: author.isEmpty ? String(localized: "You") : author, quoteColor: nameColor)
            SampleBubble(
                text: String(localized: "It's morning in Valls 😎"), direction: .outgoing, time: Self.time, status: .read)
        }
        .messageAppearance(MessageAppearanceStore.shared.appearance)
        .padding(.horizontal, 5)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Appearance.previewHeight, maxHeight: .infinity)
        .background { ChatWallpaperView() }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chat preview")
    }

    static let time = (Calendar.current.date(bySettingHour: 19, minute: 20, second: 0, of: .now) ?? .now)
        .formatted(date: .omitted, time: .shortened)
}

struct SampleBubble: View {
    let text: String
    let direction: BubbleDirection
    let time: String
    var status: MessageDeliveryStatus?
    var quoteAuthor: String?
    var quoteColor: Color?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let font = DiguesTypography.messageBody().pointSize(for: dynamicTypeSize)
        BubbleColumnLayout(spacing: 4) {
            if let quoteAuthor {
                let ink = quoteColor ?? (theme.isDark ? Color(hex: 0x55A6DC) : Color(hex: 0x246AA0))
                VStack(alignment: .leading, spacing: 0) {
                    Text(quoteAuthor).font(DiguesTypography.replyAuthor).foregroundStyle(ink)
                        .lineLimit(1)
                    Text("Good morning! 👋").font(DiguesTypography.replySnippet)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(InlineBlockBackground(color: ink))
                .fillsBubbleColumn()
            }
            BubbleTimestampLayout(text: text, fontSize: font, baselineOffset: 1 - hairline) {
                Text(text)
                    .font(DiguesTypography.messageBody())
                    .lineSpacing(DiguesTypography.messageLineSpacing(size: font))
                BubbleTimestampView(timeText: time, isOutgoing: direction == .outgoing, status: status)
            }
        }
        .foregroundStyle(direction == .outgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
        .padding(direction.textContentInsets(hairline: hairline))
        .frame(minHeight: DiguesMetrics.Bubble.minHeight)
        .background(BubbleBackground(direction: direction))
        .frame(maxWidth: .infinity, alignment: direction == .outgoing ? .trailing : .leading)
    }
}

/// The same wallpaper, bubble fills and outlines as the conversation, with space reserved for the style emoji.
struct WallpaperThumbnail: View {
    var emoji: String?
    var body: some View {
        Color.clear.overlay {
            GeometryReader { geo in
                let width = geo.size.width
                let height = geo.size.height
                ZStack {
                    ChatWallpaperView()
                        .frame(width: width, height: height)
                    if let emoji {
                        BubbleBackground(direction: .outgoing)
                            .frame(width: width * 0.63, height: height * 0.22)
                            .position(x: width * 0.62, y: height * 0.22)
                        BubbleBackground(direction: .incoming)
                            .frame(width: width * 0.65, height: height * 0.22)
                            .position(x: width * 0.38, y: height * 0.49)
                        Text(verbatim: emoji)
                            .font(DiguesTypography.avatarInitials(diameter: width * 0.78))
                            .position(x: width * 0.5, y: height * 0.80)
                    } else {
                        BubbleBackground(direction: .incoming)
                            .frame(width: width * 0.58, height: height * 0.24)
                            .position(x: width * 0.38, y: height * 0.35)
                        BubbleBackground(direction: .outgoing)
                            .frame(width: width * 0.60, height: height * 0.24)
                            .position(x: width * 0.62, y: height * 0.68)
                    }
                }
            }
        }
        .clipShape(.rect(cornerRadius: DiguesMetrics.Appearance.thumbnailRadius))
        .overlay {
            RoundedRectangle(cornerRadius: DiguesMetrics.Appearance.thumbnailRadius)
                .strokeBorder(.primary.opacity(0.09), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// Accent circle; the selected one shows a ring around a smaller dot. Same footprint either way.
struct AccentCircle: View {
    let color: Color
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(color, lineWidth: DiguesMetrics.Appearance.ringWidth)
                .opacity(isSelected ? 1 : 0)
            Circle()
                .fill(color)
                .frame(
                    width: isSelected ? DiguesMetrics.Appearance.accentInnerSize : DiguesMetrics.Appearance.accentCircleSize,
                    height: isSelected ? DiguesMetrics.Appearance.accentInnerSize : DiguesMetrics.Appearance.accentCircleSize)
        }
        .frame(width: DiguesMetrics.Appearance.accentCircleSize, height: DiguesMetrics.Appearance.accentCircleSize)
    }
}

extension View {
    /// Rounded selection ring around a thumbnail. The gap is always reserved so selecting moves nothing.
    func selectionRing(_ isSelected: Bool, color: Color) -> some View {
        let gap = DiguesMetrics.Appearance.ringGap
        return padding(gap)
            .overlay {
                RoundedRectangle(cornerRadius: DiguesMetrics.Appearance.thumbnailRadius + gap, style: .continuous)
                    .strokeBorder(color, lineWidth: DiguesMetrics.Appearance.ringWidth)
                    .opacity(isSelected ? 1 : 0)
            }
    }
}
