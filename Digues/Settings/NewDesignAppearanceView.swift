// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
import SwiftUI

struct ColorOrGradientSwatch: View {
    enum ShapeMode {
        case circle
        case rectangle
    }

    let setting: ColorOrGradientSetting
    let shapeMode: ShapeMode

    var body: some View {
        switch setting {
        case .solidColor(let hex):
            if shapeMode == .circle {
                Circle().fill(Color(hex: hex))
            } else {
                Rectangle().fill(Color(hex: hex))
            }
        case .gradient(let color1, let color2, let angleRadians):
            let points = ColorOrGradientSetting.gradientPoints(
                angleRadians: angleRadians, isCircle: shapeMode == .circle)
            let gradient = LinearGradient(
                colors: [Color(hex: color1), Color(hex: color2)],
                startPoint: points.start,
                endPoint: points.end)
            if shapeMode == .circle {
                Circle().fill(gradient)
            } else {
                Rectangle().fill(gradient)
            }
        }
    }
}

struct NewDesignBubblesPreview: View {
    let author: String
    let previewTheme: DiguesTheme
    var showsBackground = true

    var body: some View {
        var messages = MessageAppearanceStore.shared.appearance
        messages.modern = true
        return VStack(spacing: 6) {
            SampleBubble(
                text: String(localized: "Do you know what time it is?"),
                direction: .incoming,
                time: AppearancePreviewCard.time,
                quoteAuthor: author.isEmpty ? String(localized: "You") : author)
            SampleBubble(
                text: String(localized: "It's morning in Valls 😎"),
                direction: .outgoing,
                time: AppearancePreviewCard.time,
                status: .read)
        }
        .messageAppearance(messages)
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Appearance.previewHeight)
        .background {
            if showsBackground {
                ChatWallpaperView(wallpaper: previewTheme.wallpaper)
            }
        }
        .environment(\.diguesTheme, previewTheme)
        .environment(\.diguesDesignMode, .modern)
        .environment(\.colorScheme, previewTheme.isDark ? .dark : .light)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chat preview")
    }
}

struct NewDesignAppearanceView: View {
    let profile: SettingsProfile
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme

    private var config: NewDesignAppearance {
        appearance.settings.resolvedNewDesign
    }

    private var resolvedColor: ColorOrGradientSetting {
        appearance.settings.resolvedNewDesignChatColor(for: nil)
    }

    private var hasAnyColorOverride: Bool {
        if config.hasExplicitColor { return true }
        return (appearance.settings.newDesignChats ?? [:]).values.contains { $0.hasExplicitColor }
    }

    private var hasAnyWallpaper: Bool {
        if config.wallpaper != nil { return true }
        return (appearance.settings.newDesignChats ?? [:]).values.contains { $0.wallpaper != nil }
    }

    private var previewTheme: DiguesTheme {
        appearance.settings.previewNewDesignChatTheme(
            isDark: colorScheme == .dark, chat: nil, photo: appearance.photo(named:))
    }

    var body: some View {
        let messages = MessageAppearanceStore.shared
        List {
            Section {
                NewDesignBubblesPreview(author: profile.name, previewTheme: previewTheme)
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)

                Picker(
                    "Appearance",
                    selection: Binding(
                        get: { config.mode },
                        set: { newMode in
                            withAnimation(.easeInOut(duration: 0.22)) {
                                appearance.updateNewDesign { $0.mode = newMode }
                            }
                            DiguesHaptics.tap()
                        }
                    )
                ) {
                    ForEach(NewDesignMode.allCases) { mode in
                        Text(mode.localizedName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))

                if config.mode != .light {
                    Toggle(
                        "Pure Black",
                        isOn: Binding(
                            get: { config.pureBlack },
                            set: { enabled in
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    appearance.updateNewDesign { $0.pureBlack = enabled }
                                }
                                DiguesHaptics.tap()
                            }
                        )
                    )
                    .font(DiguesTypography.listRowTitle)
                    .tint(theme.list.switchOn)
                }
            }

            Section {
                TabNavigationLink {
                    NewDesignChatColorView(chat: nil, author: profile.name)
                } label: {
                    HStack {
                        Text("Chat Color")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                        Spacer()
                        ColorOrGradientSwatch(setting: resolvedColor, shapeMode: .circle)
                            .frame(width: 22, height: 22)
                            .overlay {
                                Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                            }
                    }
                }

                Button("Reset All Chat Colors", role: .destructive) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.resetAllNewDesignChatColors()
                    }
                    DiguesHaptics.tap()
                }
                .font(DiguesTypography.listRowTitle)
                .disabled(!hasAnyColorOverride)
            } header: {
                Text("Chat Color")
            }

            Section {
                TabNavigationLink {
                    NewDesignWallpaperPickerView(chat: nil, author: profile.name)
                } label: {
                    Text("Set Wallpaper")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }

                Toggle(
                    "Dim Wallpaper in Dark Mode",
                    isOn: Binding(
                        get: { config.dimWallpaperInDarkMode },
                        set: { enabled in
                            withAnimation(.easeInOut(duration: 0.22)) {
                                appearance.updateNewDesign { $0.dimWallpaperInDarkMode = enabled }
                            }
                            DiguesHaptics.tap()
                        }
                    )
                )
                .font(DiguesTypography.listRowTitle)
                .tint(theme.list.switchOn)
                .disabled(config.wallpaper == nil)

                Button("Reset All Wallpapers", role: .destructive) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.resetAllNewDesignWallpapers()
                    }
                    DiguesHaptics.tap()
                }
                .font(DiguesTypography.listRowTitle)
                .disabled(!hasAnyWallpaper)
            } header: {
                Text("Chat Wallpaper")
            }

            Section {
                TabNavigationLink {
                    MessageAppearanceEditor(kind: .textSize)
                } label: {
                    SettingsValueRow(title: "Text Size", value: messages.textSizeLabel)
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

struct NewDesignChatThemeView: View {
    let chat: String
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme

    private var chatStyle: NewDesignChatStyle? {
        appearance.settings.newDesignChats?[chat]
    }

    private var resolvedColor: ColorOrGradientSetting {
        appearance.settings.resolvedNewDesignChatColor(for: chat)
    }

    private var effectiveWallpaper: NewDesignWallpaperChoice? {
        appearance.settings.resolvedNewDesignWallpaper(for: chat)
    }

    private var effectiveDimInDarkMode: Bool {
        appearance.settings.resolvedNewDesignDimInDarkMode(for: chat)
    }

    private var previewTheme: DiguesTheme {
        appearance.settings.previewNewDesignChatTheme(
            isDark: colorScheme == .dark, chat: chat, photo: appearance.photo(named:))
    }

    var body: some View {
        List {
            Section {
                NewDesignBubblesPreview(author: "", previewTheme: previewTheme)
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }

            Section {
                TabNavigationLink {
                    NewDesignChatColorView(chat: chat, author: "")
                } label: {
                    HStack {
                        Text("Chat Color")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.primaryText)
                        Spacer()
                        ColorOrGradientSwatch(setting: resolvedColor, shapeMode: .circle)
                            .frame(width: 22, height: 22)
                            .overlay {
                                Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                            }
                    }
                }

                Button("Reset Chat Color", role: .destructive) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesignChat(chat) {
                            $0.chatColor = .auto
                            $0.inlineCustomColor = nil
                        }
                    }
                    DiguesHaptics.tap()
                }
                .font(DiguesTypography.listRowTitle)
                .disabled(!(chatStyle?.hasExplicitColor ?? false))
            } header: {
                Text("Chat Color")
            }

            Section {
                TabNavigationLink {
                    NewDesignWallpaperPickerView(chat: chat, author: "")
                } label: {
                    Text("Set Wallpaper")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }

                Toggle(
                    "Dim Wallpaper in Dark Mode",
                    isOn: Binding(
                        get: { effectiveDimInDarkMode },
                        set: { enabled in
                            withAnimation(.easeInOut(duration: 0.22)) {
                                appearance.updateNewDesignChat(chat) { $0.dimWallpaperInDarkMode = enabled }
                            }
                            DiguesHaptics.tap()
                        }
                    )
                )
                .font(DiguesTypography.listRowTitle)
                .tint(theme.list.switchOn)
                .disabled(effectiveWallpaper == nil)

                Button("Clear Wallpaper", role: .destructive) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesignChat(chat) {
                            $0.wallpaper = nil
                            $0.dimWallpaperInDarkMode = nil
                        }
                    }
                    DiguesHaptics.tap()
                }
                .font(DiguesTypography.listRowTitle)
                .disabled(chatStyle?.wallpaper == nil && chatStyle?.dimWallpaperInDarkMode == nil)
            } header: {
                Text("Chat Wallpaper")
            }
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Chat Theme")
    }
}
