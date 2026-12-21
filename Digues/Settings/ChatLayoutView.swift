import SwiftUI

/// Modern-mode Chat Layout screen: header style, header buttons and composer shortcuts, with a live miniature preview.
struct ChatLayoutView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var transcription = TranscriptionSettings.shared

    private var chat: ModernLayout.ChatChrome { appearance.settings.resolvedLayout.chat }
    private var modern: ModernAppearance { appearance.settings.resolvedModern }
    private var activeFlavour: ModernThemeFlavour { modern.resolvedFlavour(systemIsDark: systemColorScheme == .dark) }
    private var activeAccentHex: UInt32 { modern.activeAccentHex(for: activeFlavour) }

    /// Enabled actions in the user's order, then the hidden ones.
    private var orderedActions: [ModernLayout.ChatChrome.HeaderAction] {
        chat.actions + ModernLayout.ChatChrome.HeaderAction.allCases.filter { !chat.actions.contains($0) }
    }

    var body: some View {
        List {
            previewSection
            headerStyleSection
            headerButtonsSection
            composerSection
            resetSection
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Chat Layout")
    }

    private var previewSection: some View {
        Section {
            ChatLayoutPreviewCard(
                chat: chat, dictation: transcription.dictationEnabled, flavour: activeFlavour, accentHex: activeAccentHex
            )
            .clipShape(ConcentricRectangle())
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    private var headerStyleSection: some View {
        let palette = activeFlavour.resolvedPalette(accentRGB: modern.accentOverrideRGB)
        return Section {
            ModernSegmentedPicker(
                options: [ModernLayout.ChatChrome.HeaderStyle.capsule, .centered, .classic],
                selected: chat.header,
                palette: palette,
                title: { style in
                    switch style {
                    case .capsule: String(localized: "Capsule")
                    case .centered: String(localized: "Centered")
                    case .classic: String(localized: "Classic")
                    }
                },
                onSelect: { newStyle in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        appearance.updateLayout { $0.chat.header = newStyle }
                    }
                    DiguesHaptics.tap()
                }
            )
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        } header: {
            Text("Header").diguesSectionHeaderStyle()
        } footer: {
            Group {
                switch chat.header {
                case .capsule: Text("Name and photo in a floating capsule on the left.")
                case .centered: Text("Photo and name centered at the top of the chat.")
                case .classic: Text("Name centered, photo on the right.")
                }
            }
            .diguesSectionFooterStyle()
        }
    }

    private var headerButtonsSection: some View {
        Section {
            ForEach(orderedActions) { action in
                actionRow(action)
            }
        } header: {
            Text("Header Buttons").diguesSectionHeaderStyle()
        } footer: {
            Text(
                "Capsule and Centered show up to 2 buttons, Classic shows 1. Calls appear only in one-to-one chats. A button that isn't available is replaced by the next enabled one."
            )
            .diguesSectionFooterStyle()
        }
    }

    private func actionRow(_ action: ModernLayout.ChatChrome.HeaderAction) -> some View {
        let index = chat.actions.firstIndex(of: action)
        return HStack(spacing: 12) {
            Button {
                toggle(action)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: index == nil ? "circle" : "checkmark.circle.fill")
                        .foregroundStyle(index == nil ? theme.list.secondaryText : theme.accent)
                    Image(systemName: Self.symbol(action))
                        .frame(width: 24)
                        .foregroundStyle(theme.list.secondaryText)
                    Text(Self.title(action))
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(index == nil ? [] : .isSelected)

            if let index {
                HStack(spacing: 0) {
                    moveButton("chevron.up", label: "Move Up", enabled: index > 0) { move(action, by: -1) }
                    moveButton("chevron.down", label: "Move Down", enabled: index < chat.actions.count - 1) {
                        move(action, by: 1)
                    }
                }
            }
        }
    }

    private func moveButton(
        _ symbol: String, label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private var composerSection: some View {
        Section {
            toggleRow("Camera", isOn: chatBinding(\.camera))
            toggleRow("Stickers and Emoji", isOn: chatBinding(\.stickers))
            toggleRow("Voice Messages", isOn: chatBinding(\.voiceNote))
            toggleRow("Voice Dictation", isOn: $transcription.dictationEnabled)
            TabNavigationLink {
                VoiceTranscriptionSettingsView()
            } label: {
                Text("Voice & Transcription").font(DiguesTypography.listRowTitle)
            }
        } header: {
            Text("Composer").diguesSectionHeaderStyle()
        } footer: {
            Text("Stickers and emoji stay available from the + menu when hidden.").diguesSectionFooterStyle()
        }
    }

    private func toggleRow(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).font(DiguesTypography.listRowTitle)
        }
        .tint(theme.list.switchOn)
    }

    private var resetSection: some View {
        Section {
            Button(role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearance.updateLayout { $0.chat = ModernLayout.ChatChrome() }
                }
                DiguesHaptics.tap()
            } label: {
                Text("Reset to Defaults")
                    .font(DiguesTypography.listRowTitle)
                    .frame(maxWidth: .infinity)
            }
            .disabled(chat == ModernLayout.ChatChrome())
        }
    }

    private func chatBinding<Value>(_ keyPath: WritableKeyPath<ModernLayout.ChatChrome, Value>) -> Binding<Value> {
        Binding(
            get: { chat[keyPath: keyPath] },
            set: { value in
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearance.updateLayout { $0.chat[keyPath: keyPath] = value }
                }
            }
        )
    }

    private func toggle(_ action: ModernLayout.ChatChrome.HeaderAction) {
        withAnimation(.easeInOut(duration: 0.2)) {
            appearance.updateLayout { state in
                if state.chat.actions.contains(action) {
                    state.chat.actions.removeAll { $0 == action }
                } else {
                    state.chat.actions.append(action)
                }
            }
        }
        DiguesHaptics.tap()
    }

    private func move(_ action: ModernLayout.ChatChrome.HeaderAction, by offset: Int) {
        withAnimation(.easeInOut(duration: 0.2)) {
            appearance.updateLayout { state in
                guard let index = state.chat.actions.firstIndex(of: action) else { return }
                let target = index + offset
                guard state.chat.actions.indices.contains(target) else { return }
                state.chat.actions.swapAt(index, target)
            }
        }
        DiguesHaptics.tap()
    }

    fileprivate static func symbol(_ action: ModernLayout.ChatChrome.HeaderAction) -> String {
        switch action {
        case .audioCall: "phone.fill"
        case .videoCall: "video.fill"
        case .search: "magnifyingglass"
        case .mute: "bell.slash.fill"
        }
    }

    private static func title(_ action: ModernLayout.ChatChrome.HeaderAction) -> LocalizedStringKey {
        switch action {
        case .audioCall: "Audio Call"
        case .videoCall: "Video Call"
        case .search: "Search"
        case .mute: "Mute"
        }
    }
}

// MARK: - Miniature Chat Preview Card

private struct ChatLayoutPreviewCard: View {
    let chat: ModernLayout.ChatChrome
    let dictation: Bool
    let flavour: ModernThemeFlavour
    let accentHex: UInt32

    private static let height: CGFloat = 214

    var body: some View {
        let palette = flavour.resolvedPalette(accentRGB: accentHex)
        let accent = Color(hex: accentHex)
        let accentOnText: Color =
            ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accentHex)
                >= ModernThemeCatalog.wcagContrastRatio(0x000000, accentHex)
            ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)

        VStack(spacing: 8) {
            header(palette: palette, accent: accent)
            VStack(spacing: 5) {
                bubble("See you tomorrow!", outgoing: false, palette: palette, accent: accent, onAccent: accentOnText)
                bubble("Great, see you", outgoing: true, palette: palette, accent: accent, onAccent: accentOnText)
            }
            .padding(.top, chat.header == .centered ? 6 : 0)
            Spacer(minLength: 0)
            composer(palette: palette, accent: accent, onAccent: accentOnText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(Color(hex: palette.canvas))
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chat layout preview")
    }

    private func glass(_ palette: ModernFlavourPalette) -> some View {
        Capsule().fill(Color(hex: palette.surface))
            .overlay { Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }
    }

    private func circle(_ symbol: String, palette: ModernFlavourPalette, size: CGFloat = 24, tint: Color? = nil) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tint ?? Color(hex: palette.primaryText))
            .frame(width: size, height: size)
            .background(glass(palette))
    }

    private func avatar(_ size: CGFloat, accent: Color) -> some View {
        Circle().fill(accent.opacity(0.25)).frame(width: size, height: size)
            .overlay {
                Text(verbatim: "M").font(DiguesFont(size: size * 0.45, weight: .bold, scalesWithDynamicType: false))
                    .foregroundStyle(accent)
            }
    }

    private func title(palette: ModernFlavourPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "Marta").font(DiguesFont(size: 10.5, weight: .semibold, scalesWithDynamicType: false)).foregroundStyle(
                Color(hex: palette.primaryText))
            Text("online").font(DiguesFont(size: 8.5, scalesWithDynamicType: false)).foregroundStyle(
                Color(hex: palette.secondaryText))
        }
    }

    private var actions: [ModernLayout.ChatChrome.HeaderAction] {
        chat.resolvedActions(canCall: true, canSearch: true, canMute: true)
    }

    private func actionCapsule(palette: ModernFlavourPalette) -> some View {
        HStack(spacing: 8) {
            ForEach(actions) { action in
                Image(systemName: ChatLayoutView.symbol(action))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(hex: palette.primaryText))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(glass(palette))
        .opacity(actions.isEmpty ? 0 : 1)
    }

    @ViewBuilder
    private func header(palette: ModernFlavourPalette, accent: Color) -> some View {
        switch chat.header {
        case .capsule:
            HStack(spacing: 6) {
                circle("chevron.left", palette: palette)
                HStack(spacing: 5) {
                    avatar(18, accent: accent)
                    title(palette: palette)
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .background(glass(palette))
                Spacer(minLength: 0)
                actionCapsule(palette: palette)
            }
        case .centered:
            ZStack(alignment: .top) {
                HStack(spacing: 6) {
                    circle("chevron.left", palette: palette)
                    Spacer(minLength: 0)
                    actionCapsule(palette: palette)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                HStack(spacing: 3) {
                    title(palette: palette)
                    Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color(hex: palette.secondaryText))
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(glass(palette))
                .padding(.top, 19)
                avatar(22, accent: accent)
                    .background(Circle().fill(Color(hex: palette.canvas)))
            }
            .frame(height: 44)
        case .classic:
            HStack(spacing: 6) {
                circle("chevron.left", palette: palette)
                Spacer(minLength: 0)
                title(palette: palette)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(glass(palette))
                Spacer(minLength: 0)
                if let action = actions.first {
                    circle(ChatLayoutView.symbol(action), palette: palette)
                }
                avatar(26, accent: accent)
            }
        }
    }

    private func bubble(
        _ text: LocalizedStringKey, outgoing: Bool, palette: ModernFlavourPalette, accent: Color, onAccent: Color
    ) -> some View {
        HStack {
            if outgoing { Spacer(minLength: 40) }
            Text(text)
                .font(DiguesFont(size: 10.5, scalesWithDynamicType: false))
                .foregroundStyle(outgoing ? onAccent : Color(hex: palette.primaryText))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(outgoing ? accent : Color(hex: palette.surface)))
            if !outgoing { Spacer(minLength: 40) }
        }
    }

    private func composer(palette: ModernFlavourPalette, accent: Color, onAccent: Color) -> some View {
        let secondary = Color(hex: palette.secondaryText)
        return HStack(spacing: 6) {
            circle("plus", palette: palette, size: 26)
            HStack(spacing: 7) {
                Text("Message").font(DiguesFont(size: 10.5, scalesWithDynamicType: false)).foregroundStyle(secondary)
                Spacer(minLength: 0)
                if dictation { Image(systemName: "waveform") }
                if chat.stickers { Image(systemName: "face.smiling") }
                if chat.camera { Image(systemName: "camera") }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(secondary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(glass(palette))
            if chat.voiceNote {
                circle("mic.fill", palette: palette, size: 26, tint: onAccent)
                    .background(Circle().fill(accent))
            }
        }
    }
}
