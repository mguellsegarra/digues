import SwiftUI

/// Settings → Personalization → Chat Header: configures the chat header style and optional trailing buttons.
struct ChatHeaderSettingsView: View {
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @State private var settings = ChatHeaderSettings.shared

    private var reduceMotion: Bool {
        systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects)
    }

    private var styleBinding: Binding<ChatHeaderStyle> {
        Binding(
            get: { settings.style },
            set: { newStyle in
                let apply = { settings.style = newStyle }
                if reduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                DiguesHaptics.tap()
            }
        )
    }

    private func actionBinding(_ action: ChatHeaderAction) -> Binding<Bool> {
        Binding(
            get: { settings.isEnabled(action) },
            set: { enabled in
                let apply = { settings.setEnabled(enabled, for: action) }
                if reduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                DiguesHaptics.tap()
            }
        )
    }

    var body: some View {
        List {
            Group {
                Section {
                    ChatHeaderPreviewCard(
                        style: settings.style,
                        actions: settings.resolvedActions(canCall: true, canSearch: true, canMute: true)
                    )
                    .chatPreviewTheme()
                    .overlay {
                        ConcentricRectangle()
                            .stroke(theme.list.separator, lineWidth: hairline * 2)
                    }
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }

                Section {
                    Picker("Style", selection: styleBinding) {
                        ForEach(ChatHeaderStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                } header: {
                    Text("Style")
                } footer: {
                    Text(settings.style.description)
                }

                if settings.style != .classic {
                    Section {
                        ForEach(ChatHeaderAction.allCases) { action in
                            let isEnabled = settings.isEnabled(action)
                            let isLocked = !isEnabled && settings.isAtLimit
                            Toggle(isOn: actionBinding(action)) {
                                HStack(spacing: 12) {
                                    Image(systemName: action.symbolName)
                                        .font(.system(size: 18, weight: .regular))
                                        .foregroundStyle(theme.list.secondaryText)
                                        .frame(width: 26, height: 26)
                                        .accessibilityHidden(true)
                                    Text(action.title)
                                        .font(DiguesTypography.listRowTitle)
                                        .foregroundStyle(isLocked ? theme.list.secondaryText : theme.list.primaryText)
                                }
                            }
                            .tint(theme.list.switchOn)
                            .disabled(isLocked)
                        }
                    } header: {
                        Text("Header Buttons")
                    } footer: {
                        Text("Choose up to 2 buttons. Calls appear only in one-to-one chats.")
                    }
                }

                Section {
                    Button("Reset to Default") {
                        let apply = { settings.reset() }
                        if reduceMotion { apply() } else { withAnimation(.snappy(duration: 0.24), apply) }
                        DiguesHaptics.tap()
                    }
                    .font(DiguesTypography.listRowTitle)
                    .disabled(settings.isDefault)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Chat Header")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Non-interactive preview of the chat top bar over the active wallpaper; reserves Centered height for all styles.
private struct ChatHeaderPreviewCard: View {
    let style: ChatHeaderStyle
    let actions: [ChatHeaderAction]

    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ZStack(alignment: .top) {
            ChatWallpaperView()
            previewHeader
                .padding(.horizontal, 14)
                .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var previewHeader: some View {
        switch style {
        case .centered:
            ZStack(alignment: .top) {
                HStack {
                    backButton
                    Spacer(minLength: 0)
                    trailingActionsPill
                }
                VStack(spacing: -5) {
                    avatarCircle(size: 46)
                        .overlay { Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
                        .zIndex(1)
                    titleStack(centered: true)
                        .padding(.horizontal, 14)
                        .padding(.top, 6)
                        .padding(.bottom, 5)
                        .frame(minWidth: 96, minHeight: 38)
                        .diguesGlass(.panel, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                }
            }
        case .classic:
            ZStack {
                HStack(spacing: 8) {
                    backButton
                    Spacer(minLength: 0)
                    avatarCircle(size: 36)
                        .frame(width: 40, height: 40)
                        .diguesGlassCircle(.panel)
                }
                titleStack(centered: true)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 112, minHeight: 40)
                    .diguesGlassPill(.panel)
            }
            .padding(.top, 18)
        case .capsule:
            HStack(spacing: 8) {
                backButton
                HStack(spacing: 7) {
                    avatarCircle(size: 28)
                    titleStack(centered: false)
                }
                .padding(.leading, 6)
                .padding(.trailing, 12)
                .frame(height: 40)
                .diguesGlassPill(.panel)
                Spacer(minLength: 0)
                trailingActionsPill
            }
            .padding(.top, 18)
        }
    }

    private var backButton: some View {
        Image(systemName: "chevron.backward")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(theme.chrome.navBarPrimaryText)
            .frame(width: 40, height: 40)
            .diguesGlassCircle(.panel)
    }

    private func avatarCircle(size: CGFloat) -> some View {
        AvatarView(style: .initials(top: theme.accentFill, bottom: theme.accent), name: "Marta", image: nil, size: size)
    }

    private func titleStack(centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 0) {
            Text(verbatim: "Marta")
                .font(DiguesSystemFont.font(size: 14, weight: .semibold))
                .foregroundStyle(theme.chrome.navBarPrimaryText)
                .lineLimit(1)
            Text("online")
                .font(DiguesSystemFont.font(size: 11, weight: .medium))
                .foregroundStyle(theme.chrome.navBarSecondaryText)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var trailingActionsPill: some View {
        if !actions.isEmpty {
            HStack(spacing: 14) {
                ForEach(actions) { action in
                    Image(systemName: action.symbolName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.chrome.navBarPrimaryText)
                }
            }
            .padding(.horizontal, actions.count > 1 ? 14 : 0)
            .frame(minWidth: 40, minHeight: 40)
            .diguesGlassPill(.panel)
            .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }
}
