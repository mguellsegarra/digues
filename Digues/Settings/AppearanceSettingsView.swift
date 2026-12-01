import SwiftUI

/// Settings → Appearance: live preview, theme, accent colour, chat background and night mode.
struct AppearanceSettingsView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        List {
            Section {
                AppearancePreviewCard()
                    .frame(height: DiguesMetrics.Appearance.previewHeight)
                    .clipped()
                    .listRowInsets(EdgeInsets())
                themeRow
                accentRow
                TabNavigationLink {
                    ChatBackgroundView()
                } label: {
                    SettingsRow(title: "Chat Background", icon: "photo.fill", color: .cyan)
                }
            }
            nightModeSection
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var isDark: Bool { colorScheme == .dark }

    private func update(_ change: (inout AppearanceSettings) -> Void) {
        var settings = appearance.settings
        change(&settings)
        guard settings != appearance.settings else { return }
        Self.crossfadeWindow { appearance.settings = settings }
    }

    /// System colours and the wallpaper canvas change without animation when the theme or appearance flips,
    /// so a snapshot of the old look fades out over the new one and everything crossfades together.
    private static func crossfadeWindow(_ change: () -> Void) {
        guard let window = UIApplication.shared.activeWindow, let snapshot = window.snapshotView(afterScreenUpdates: false) else {
            change()
            return
        }
        snapshot.isUserInteractionEnabled = false
        window.addSubview(snapshot)
        change()
        UIView.animate(withDuration: DiguesMotion.themeSwitchDuration, delay: 0, options: .curveEaseInOut) {
            snapshot.alpha = 0
        } completion: { _ in
            snapshot.removeFromSuperview()
        }
    }

    // MARK: Theme

    private var themeRow: some View {
        let current = appearance.settings.preset(isDark: isDark)
        return HStack(spacing: 0) {
            ForEach(DiguesThemePreset.allCases) { preset in
                Button {
                    update { $0.select(preset, currentlyDark: isDark) }
                } label: {
                    VStack(spacing: 6) {
                        WallpaperThumbnail()
                            .frame(
                                width: DiguesMetrics.Appearance.themeThumbnailSize.width,
                                height: DiguesMetrics.Appearance.themeThumbnailSize.height
                            )
                            .environment(\.diguesTheme, appearance.theme(preset))
                            .selectionRing(preset == current, color: theme.accent)
                        Text(preset.displayName)
                            .font(DiguesTypography.themeThumbnailLabel)
                            .foregroundStyle(preset == current ? theme.accent : theme.list.primaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.displayName)
                .accessibilityAddTraits(preset == current ? .isSelected : [])
            }
        }
        .padding(.vertical, 12)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
    }

    // MARK: Accent

    private var accentRow: some View {
        let current = appearance.settings.preset(isDark: isDark)
        let selected = appearance.settings.accents[current.rawValue]
        let choices: [AccentChoice?] = [nil] + AccentChoice.all
        return HStack(spacing: 0) {
            ForEach(choices, id: \.?.id) { choice in
                let hex = choice?.hex(isDark: current.isDark)
                let color = hex.map { Color(hex: $0) } ?? current.theme.accent
                Button {
                    update { $0.accents[current.rawValue] = hex }
                } label: {
                    AccentCircle(color: color, isSelected: hex == selected)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.map { String(localized: $0.name) } ?? String(localized: "Theme Color"))
                .accessibilityAddTraits(hex == selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 12)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
    }

    // MARK: Night Mode

    private var nightModeSection: some View {
        let settings = appearance.settings
        return Section {
            Toggle(
                "Match System Appearance",
                isOn: Binding {
                    settings.followsSystem
                } set: { on in
                    update { $0.setFollowsSystem(on, currentlyDark: isDark) }
                }
            )
            .font(DiguesTypography.listRowTitle)
            .tint(theme.list.switchOn)
            if settings.followsSystem {
                themePicker("Day Theme", selection: \.lightTheme, dark: false)
                themePicker("Night Theme", selection: \.darkTheme, dark: true)
            }
        } header: {
            Text("Night Mode")
        } footer: {
            Text(
                settings.followsSystem
                    ? "The day theme shows in light mode and the night theme in dark mode."
                    : "\(settings.fixedTheme.displayName) shows all the time.")
        }
    }

    private func themePicker(
        _ title: LocalizedStringKey, selection: WritableKeyPath<AppearanceSettings, DiguesThemePreset>,
        dark: Bool
    ) -> some View {
        Picker(
            title,
            selection: Binding {
                appearance.settings[keyPath: selection]
            } set: { preset in
                update { $0[keyPath: selection] = preset }
            }
        ) {
            ForEach(DiguesThemePreset.allCases.filter { $0.isDark == dark }) { Text($0.displayName).tag($0) }
        }
        .font(DiguesTypography.listRowTitle)
        .tint(theme.list.secondaryText)
    }
}

// MARK: - Shared Pieces

/// Wallpaper and three sample messages drawn with the real bubble parts, in the environment theme.
/// The wallpaper bleeds into the safe area; callers clip it where it must stay inside a card.
struct AppearancePreviewCard: View {
    @Environment(\.hairline) private var hairline

    var body: some View {
        VStack(spacing: 2 * (DiguesMetrics.Bubble.clusterEndInset + hairline)) {
            SampleBubble(
                text: String(localized: "Did you see the sunset yesterday?"), direction: .incoming, time: Self.time(21, 14))
            SampleBubble(
                text: String(localized: "Yes! The whole sky turned orange 🌅"), direction: .outgoing, time: Self.time(21, 15),
                status: .read)
            SampleBubble(
                text: String(localized: "Next time let’s watch it from the beach"), direction: .incoming, time: Self.time(21, 16))
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ChatWallpaperView() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chat preview")
    }

    private static func time(_ hour: Int, _ minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        return BubbleTimestampView.formatTime(date)
    }
}

/// A text bubble built from the real bubble layout, timestamp and background.
struct SampleBubble: View {
    let text: String
    let direction: BubbleDirection
    let time: String
    var status: MessageDeliveryStatus?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    var body: some View {
        BubbleTimestampLayout(text: text, baselineOffset: 1 - hairline) {
            Text(text)
                .font(DiguesTypography.messageBody())
                .lineSpacing(DiguesTypography.messageBodyLineSpacing)
                .padding(.bottom, DiguesTypography.messageBodyLineSpacing)
                .foregroundStyle(direction == .outgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
            BubbleTimestampView(timeText: time, isOutgoing: direction == .outgoing, status: status)
        }
        .padding(direction.textContentInsets(hairline: hairline))
        .frame(minHeight: DiguesMetrics.Bubble.minHeight)
        .background(BubbleBackground(direction: direction, position: .standalone))
        .frame(maxWidth: .infinity, alignment: direction == .outgoing ? .trailing : .leading)
    }
}

/// A chat in miniature: the wallpaper and two empty bubbles, drawn at twice the size and scaled down
/// so the pattern keeps its proportions. Fills whatever frame it gets.
struct WallpaperThumbnail: View {
    var body: some View {
        Color.clear
            .overlay {
                GeometryReader { geometry in
                    let width = geometry.size.width * 2
                    VStack(spacing: 6) {
                        BubbleBackground(direction: .incoming)
                            .frame(width: width * 0.55, height: 34)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        BubbleBackground(direction: .outgoing)
                            .frame(width: width * 0.62, height: 34)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(10)
                    .frame(width: width, height: geometry.size.height * 2, alignment: .bottom)
                    .background { ChatWallpaperView() }
                    .scaleEffect(0.5, anchor: .topLeading)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DiguesMetrics.Appearance.thumbnailRadius, style: .continuous))
            // Keeps a white or black thumbnail visible on a card of the same colour.
            .overlay {
                RoundedRectangle(cornerRadius: DiguesMetrics.Appearance.thumbnailRadius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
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
