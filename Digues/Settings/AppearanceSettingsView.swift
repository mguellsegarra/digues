import SwiftUI

struct AppearanceSettingsView: View {
    let profile: SettingsProfile
    @Environment(AppearanceStore.self) private var appearance

    var body: some View {
        let messages = MessageAppearanceStore.shared
        List {
            Section {
                VStack(spacing: 0) {
                    AppearancePreviewCard(author: profile.name)
                    ChatThemeStrip(selected: appearance.settings.currentStyleID)
                }
                // The wallpaper reaches the row's edges; follow the card's rounded top corners.
                .clipShape(ConcentricRectangle())
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)

                TabNavigationLink {
                    ChatThemesView()
                } label: {
                    Text("Chat Themes").font(DiguesTypography.listRowTitle)
                }
                TabNavigationLink {
                    ChatBackgroundView()
                } label: {
                    Text("Chat Wallpaper").font(DiguesTypography.listRowTitle)
                }
            }
            NightModeSection()
            Section {
                TabNavigationLink {
                    MessageAppearanceEditor(kind: .textSize)
                } label: {
                    SettingsValueRow(title: "Text Size", value: messages.textSizeLabel)
                }
                TabNavigationLink {
                    MessageAppearanceEditor(kind: .corners)
                } label: {
                    SettingsValueRow(
                        title: "Message Corners", value: String(localized: "\(Int(messages.appearance.cornerRadius)) pt"))
                }
            } header: {
                Text("Messages")
            }
            AppearanceExtrasSections()
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Appearance")
    }

}

extension View {
    func appearanceList(topInset: CGFloat? = nil) -> some View {
        modifier(AppearanceListStyle(topInset: topInset))
    }
}

private struct AppearanceListStyle: ViewModifier {
    let topInset: CGFloat?
    @Environment(\.diguesTheme) private var theme

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .contentMargins(.top, topInset, for: .scrollContent)
            .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
            .environment(\.defaultMinListRowHeight, 53.5)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .tint(theme.accent)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// The sample sizes itself from its messages, so a change of text size never clips the reply.
struct AppearancePreviewCard: View {
    var author = String(localized: "Bob Harris")
    @Environment(\.diguesTheme) private var theme
    @Environment(\.diguesDesignMode) private var designMode

    var body: some View {
        var messages = MessageAppearanceStore.shared.appearance
        messages.modern = designMode == .modern
        return VStack(spacing: 6) {
            SampleBubble(
                text: String(localized: "Do you know what time it is?"), direction: .incoming, time: Self.time,
                quoteAuthor: author.isEmpty ? String(localized: "You") : author)
            SampleBubble(
                text: String(localized: "It's morning in Valls 😎"), direction: .outgoing, time: Self.time, status: .read)
        }
        .messageAppearance(messages)
        .padding(.horizontal, designMode == .modern ? 12 : 5)
        .padding(.vertical, 10)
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
    @Environment(\.diguesTheme) private var theme
    @Environment(\.diguesDesignMode) private var designMode
    @Environment(\.hairline) private var hairline
    @Environment(\.bubbleTailGutter) private var tailGutter
    @Environment(\.modernChat) private var modernChat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let font = DiguesTypography.messageBody().pointSize(for: dynamicTypeSize)
        let useInter = designMode == .modern
        BubbleColumnLayout(spacing: 4) {
            if let quoteAuthor {
                let ink =
                    modernChat
                    ? (direction == .outgoing ? Color.white : theme.bubbles.incomingAccentText)
                    : (theme.isDark ? Color(hex: 0x55A6DC) : Color(hex: 0x246AA0))
                let fill =
                    modernChat
                    ? (direction == .outgoing
                        ? Color.black.opacity(0.20) : (theme.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)))
                    : ink.opacity(0.1)
                let authorColor = modernChat && direction == .incoming ? theme.bubbles.incomingText : ink
                VStack(alignment: .leading, spacing: 0) {
                    Text(quoteAuthor).font(DiguesTypography.replyAuthor).foregroundStyle(authorColor)
                        .lineLimit(1)
                    Text("Good morning! 👋").font(DiguesTypography.replySnippet)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, modernChat ? 12 : 9)
                .padding(.vertical, modernChat ? 6 : 3)
                .background {
                    let shape = RoundedRectangle(cornerRadius: modernChat ? 10 : 4, style: .continuous)
                    shape.fill(fill)
                        .overlay(alignment: .leading) { ink.frame(width: modernChat ? 4 : 3) }
                        .clipShape(shape)
                }
                .fillsBubbleColumn()
            }
            BubbleTimestampLayout(
                measure: BubbleTextMeasure(
                    last: NSAttributedString(
                        string: text,
                        attributes: [.font: DiguesTypography.messageBody().uiFont(for: dynamicTypeSize, useInter: useInter)]),
                    blocksAbove: false),
                fontSize: font,
                baselineOffset: 1 - hairline
            ) {
                Text(text)
                    .font(DiguesTypography.messageBody())
                    .lineSpacing(DiguesTypography.messageLineSpacing(size: font, useInter: useInter))
                BubbleTimestampView(timeText: time, isOutgoing: direction == .outgoing, status: status)
            }
        }
        .foregroundStyle(direction == .outgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
        .padding(
            modernChat
                ? EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
                : direction.textContentInsets(hairline: hairline, includeTailGutter: tailGutter > 0)
        )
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
