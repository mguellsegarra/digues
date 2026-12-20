import SwiftUI

/// Modern-mode Appearance screen: curated theme families, scheme & flavours, accents, typography, and extras.
struct ModernAppearanceView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var systemColorScheme

    private var modern: ModernAppearance {
        appearance.settings.resolvedModern
    }

    private var activeFlavour: ModernThemeFlavour {
        modern.resolvedFlavour(systemIsDark: systemColorScheme == .dark)
    }

    private var activeAccentHex: UInt32 {
        let override = modern.accentIndex == nil ? nil : modern.resolvedAccentRGB
        return activeFlavour.resolvedAccentHex(accentRGB: override)
    }

    private var selectedAccentIndex: Int {
        if let idx = modern.accentIndex, modern.family.accents.indices.contains(idx) {
            return idx
        }
        if let match = modern.family.accents.firstIndex(of: activeFlavour.palette.defaultAccent) {
            return match
        }
        return 0
    }

    var body: some View {
        let messages = MessageAppearanceStore.shared
        List {
            previewSection
            themeSection
            accentSection
            textSection(messages: messages)
            AppearanceExtrasSections()
        }
        .appearanceList(topInset: 22)
        .tint(theme.accent)
        .navigationTitle("Appearance")
        .onAppear { ModernFont.registerIfNeeded() }
    }

    // MARK: - Live Preview

    private var previewSection: some View {
        Section {
            ModernAppearancePreviewCard(
                flavour: activeFlavour,
                accentHex: activeAccentHex,
                fontFamily: modern.resolvedFont
            )
            .clipShape(ConcentricRectangle())
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    // MARK: - Theme Family, Scheme & Flavour

    private var themeSection: some View {
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(ModernThemeFamily.allCases) { family in
                        ThemeFamilyCard(
                            family: family,
                            isSelected: modern.family == family,
                            accent: theme.accent
                        ) {
                            selectFamily(family)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets())

            Picker(
                "Appearance",
                selection: Binding(
                    get: { modern.family.supportsLightMode ? modern.scheme : .dark },
                    set: { newScheme in
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.updateModern { $0.scheme = newScheme }
                        }
                    }
                )
            ) {
                Text("Automatic").tag(ModernColorScheme.automatic)
                Text("Light").tag(ModernColorScheme.light)
                Text("Dark").tag(ModernColorScheme.dark)
            }
            .pickerStyle(.segmented)
            .disabled(!modern.family.supportsLightMode)
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

            flavourControls
        } header: {
            Text("Theme")
        } footer: {
            if !modern.family.supportsLightMode {
                Text("Monokai is a dark-only theme.")
            }
        }
    }

    @ViewBuilder
    private var flavourControls: some View {
        if modern.scheme == .automatic, modern.family.supportsLightMode {
            let lightFlavours = modern.family.flavours.filter { !$0.isDark }
            let darkFlavours = modern.family.flavours.filter(\.isDark)

            Picker(
                "Light",
                selection: Binding(
                    get: {
                        modern.lightFlavour.family == modern.family && !modern.lightFlavour.isDark
                            ? modern.lightFlavour : modern.family.defaultLightFlavour
                    },
                    set: { flavour in
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.updateModern { $0.lightFlavour = flavour }
                        }
                    }
                )
            ) {
                ForEach(lightFlavours) { flavour in
                    Text(verbatim: flavour.name).tag(flavour)
                }
            }
            .font(DiguesTypography.listRowTitle)

            Picker(
                "Dark",
                selection: Binding(
                    get: {
                        modern.darkFlavour.family == modern.family && modern.darkFlavour.isDark
                            ? modern.darkFlavour : modern.family.defaultDarkFlavour
                    },
                    set: { flavour in
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.updateModern { $0.darkFlavour = flavour }
                        }
                    }
                )
            ) {
                ForEach(darkFlavours) { flavour in
                    Text(verbatim: flavour.name).tag(flavour)
                }
            }
            .font(DiguesTypography.listRowTitle)
        } else {
            let showDark = !modern.family.supportsLightMode || modern.scheme == .dark
            let choices = modern.family.flavours.filter { $0.isDark == showDark }
            let selected = showDark ? activeFlavour : modern.resolvedFlavour(systemIsDark: false)

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(choices) { flavour in
                        FlavourChip(
                            flavour: flavour,
                            isSelected: selected == flavour,
                            accent: theme.accent
                        ) {
                            withAnimation(DiguesMotion.themeSwitch) {
                                appearance.updateModern {
                                    if showDark {
                                        $0.darkFlavour = flavour
                                    } else {
                                        $0.lightFlavour = flavour
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets())
        }
    }

    // MARK: - Accent

    private var accentSection: some View {
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(modern.family.accents.enumerated()), id: \.element) { index, hex in
                        let resolvedHex = activeFlavour.resolvedAccentHex(accentRGB: hex)
                        let isSelected = selectedAccentIndex == index
                        Button {
                            withAnimation(DiguesMotion.themeSwitch) {
                                appearance.updateModern { $0.accentIndex = index }
                            }
                            DiguesHaptics.tap()
                        } label: {
                            AccentCircle(color: Color(hex: resolvedHex), isSelected: isSelected)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.pressDim)
                        .accessibilityLabel(String(localized: "Accent \(index + 1)"))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("Accent")
        }
    }

    // MARK: - Text

    private func textSection(messages: MessageAppearanceStore) -> some View {
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(ModernFontFamily.allCases) { fontFamily in
                        FontFamilyChip(
                            fontFamily: fontFamily,
                            isSelected: modern.resolvedFont == fontFamily,
                            accent: theme.accent
                        ) {
                            appearance.updateModern { $0.font = fontFamily }
                            DiguesHaptics.tap()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets())

            TabNavigationLink {
                MessageAppearanceEditor(kind: .textSize)
            } label: {
                SettingsValueRow(title: "Text Size", value: messages.textSizeLabel)
            }
        } header: {
            Text("Text")
        }
    }

    // MARK: - Actions

    private func selectFamily(_ family: ModernThemeFamily) {
        guard family != modern.family else { return }
        withAnimation(DiguesMotion.themeSwitch) {
            appearance.updateModern { state in
                state.family = family
                state.lightFlavour = family.defaultLightFlavour
                state.darkFlavour = family.defaultDarkFlavour
                state.accentIndex = nil
                if !family.supportsLightMode {
                    state.scheme = .dark
                }
            }
        }
        DiguesHaptics.tap()
    }
}

// MARK: - Combined Live Preview Card

private struct ModernAppearancePreviewCard: View {
    let flavour: ModernThemeFlavour
    let accentHex: UInt32
    let fontFamily: ModernFontFamily

    private static let height: CGFloat = 220

    var body: some View {
        let palette = flavour.palette
        let accent = Color(hex: accentHex)
        let accentOnText = accentContrastInk(for: accentHex)
        let outgoingHex = flavour.outgoingBubbleHex(accentRGB: accentHex)
        let outgoingTextColor = Color(hex: flavour.outgoingTextHex(accentRGB: accentHex))
        let outgoingBorderHex = ModernThemeCatalog.mixRGB(
            palette.border, with: accentHex, amount: flavour.isMonospacedBordered ? 0.45 : 0.28)
        let authorColor = Color(hex: flavour.family.groupAuthorPalette.first ?? accentHex)
        let incomingBorder = (flavour.isMonospacedBordered || flavour.isOLED) ? Color(hex: palette.border) : nil

        VStack(spacing: 0) {
            // 2 mini chat list rows
            VStack(spacing: 5) {
                miniChatRow(
                    initials: "DT",
                    avatarTint: authorColor,
                    title: String(localized: "Design Team"),
                    preview: String(localized: "Are we ready for the launch?"),
                    time: "19:20",
                    unreadCount: 2,
                    palette: palette,
                    accent: accent,
                    accentOnText: accentOnText
                )
                miniChatRow(
                    initials: "MA",
                    avatarTint: accent,
                    title: String(localized: "Marta"),
                    preview: String(localized: "See you at six!"),
                    time: "18:45",
                    unreadCount: 0,
                    palette: palette,
                    accent: accent,
                    accentOnText: accentOnText
                )
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Rectangle()
                .fill(Color(hex: palette.border))
                .frame(height: 0.5)

            // Mini conversation: incoming group bubble + tonal flat outgoing bubble + mini composer bar
            VStack(spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "Alex")
                            .font(previewFont(size: 10.5, weight: .semibold))
                            .foregroundStyle(authorColor)
                        HStack(alignment: .lastTextBaseline, spacing: 6) {
                            Text("Are we ready for the launch?")
                                .font(previewFont(size: 12, weight: .regular))
                                .foregroundStyle(Color(hex: palette.primaryText))
                                .lineLimit(1)
                            Text(verbatim: "19:20")
                                .font(previewFont(size: 9.5, weight: .regular))
                                .foregroundStyle(Color(hex: palette.secondaryText))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color(hex: palette.incomingBubble))
                    )
                    .overlay {
                        if let incomingBorder {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(incomingBorder, lineWidth: 0.75)
                        }
                    }
                    Spacer(minLength: 24)
                }

                HStack {
                    Spacer(minLength: 24)
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text("Looks great, shipping now!")
                            .font(previewFont(size: 12, weight: .regular))
                            .foregroundStyle(outgoingTextColor)
                            .lineLimit(1)
                        HStack(spacing: 2) {
                            Text(verbatim: "19:21")
                                .font(previewFont(size: 9.5, weight: .regular))
                                .foregroundStyle(outgoingTextColor.opacity(0.75))
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(outgoingTextColor.opacity(0.9))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color(hex: outgoingHex))
                    )
                    .overlay {
                        if flavour.isMonospacedBordered {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color(hex: outgoingBorderHex), lineWidth: 0.75)
                        }
                    }
                }

                Spacer(minLength: 0)

                // Mini composer bar
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.secondaryText))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color(hex: palette.surface)))
                        .overlay { Circle().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }

                    HStack {
                        Text("Message")
                            .font(previewFont(size: 11.5, weight: .regular))
                            .foregroundStyle(Color(hex: palette.tertiaryText))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(Color(hex: palette.surface)))
                    .overlay { Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }

                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accentOnText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(accent))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(Color(hex: palette.canvas))
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Theme preview")
    }

    private func miniChatRow(
        initials: String,
        avatarTint: Color,
        title: String,
        preview: String,
        time: String,
        unreadCount: Int,
        palette: ModernFlavourPalette,
        accent: Color,
        accentOnText: Color
    ) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(avatarTint.opacity(0.22))
                .frame(width: 28, height: 28)
                .overlay {
                    Text(verbatim: initials)
                        .font(previewFont(size: 10.5, weight: .bold))
                        .foregroundStyle(avatarTint)
                }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(previewFont(size: 12, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.primaryText))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: time)
                        .font(previewFont(size: 10, weight: .regular))
                        .foregroundStyle(Color(hex: palette.secondaryText))
                }
                HStack(spacing: 4) {
                    Text(preview)
                        .font(previewFont(size: 11, weight: .regular))
                        .foregroundStyle(Color(hex: palette.secondaryText))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if unreadCount > 0 {
                        Text(verbatim: "\(unreadCount)")
                            .font(previewFont(size: 9.5, weight: .semibold))
                            .foregroundStyle(accentOnText)
                            .padding(.horizontal, 5)
                            .frame(height: 15)
                            .background(Capsule().fill(accent))
                    }
                }
            }
        }
    }

    private func previewFont(size: CGFloat, weight: Font.Weight) -> Font {
        modernSwiftUIFont(family: fontFamily, size: size, weight: weight)
    }
}

// MARK: - Theme Family Card

private struct ThemeFamilyCard: View {
    let family: ModernThemeFamily
    let isSelected: Bool
    let accent: Color
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    private static let swatchWidth: CGFloat = 86
    private static let swatchHeight: CGFloat = 68

    var body: some View {
        let leftPalette = family.supportsLightMode ? family.defaultLightFlavour.palette : family.defaultDarkFlavour.palette
        let rightPalette =
            family.supportsLightMode
            ? family.defaultDarkFlavour.palette
            : (family.flavours.last?.palette ?? family.defaultDarkFlavour.palette)
        let barAccents = Array(family.accents.prefix(4))

        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            halfSwatch(palette: leftPalette, accentHex: leftPalette.defaultAccent)
                            halfSwatch(palette: rightPalette, accentHex: rightPalette.defaultAccent)
                        }
                        HStack(spacing: 0) {
                            ForEach(barAccents, id: \.self) { hex in
                                Color(hex: hex)
                            }
                        }
                        .frame(height: 8)
                    }
                    .frame(width: Self.swatchWidth, height: Self.swatchHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
                    }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, accent)
                            .padding(5)
                    }
                }
                .padding(DiguesMetrics.Appearance.ringGap)
                .overlay {
                    RoundedRectangle(cornerRadius: 12 + DiguesMetrics.Appearance.ringGap, style: .continuous)
                        .strokeBorder(accent, lineWidth: DiguesMetrics.Appearance.ringWidth)
                        .opacity(isSelected ? 1 : 0)
                }

                Text(verbatim: family.displayName)
                    .font(DiguesTypography.themeThumbnailLabel)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? accent : theme.list.primaryText)
                    .lineLimit(1)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(Text(verbatim: family.displayName))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func halfSwatch(palette: ModernFlavourPalette, accentHex: UInt32) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color(hex: palette.canvas)
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color(hex: palette.incomingBubble))
                    .frame(width: 24, height: 8)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color(hex: accentHex).opacity(0.35))
                    .frame(width: 28, height: 8)
            }
            .padding(6)
        }
    }
}

// MARK: - Flavour Chip

private struct FlavourChip: View {
    let flavour: ModernThemeFlavour
    let isSelected: Bool
    let accent: Color
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color(hex: flavour.palette.canvas))
                    .frame(width: 16, height: 16)
                    .overlay {
                        Circle()
                            .strokeBorder(Color(hex: flavour.palette.border), lineWidth: 1)
                    }
                Text(verbatim: flavour.name)
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(isSelected ? accent : theme.list.primaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.14) : theme.list.highlightedBackground)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? accent : theme.list.separator, lineWidth: isSelected ? 1.5 : 0.75)
            }
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(Text(verbatim: flavour.name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Font Family Chip

private struct FontFamilyChip: View {
    let fontFamily: ModernFontFamily
    let isSelected: Bool
    let accent: Color
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(verbatim: "Aa")
                    .font(modernSwiftUIFont(family: fontFamily, size: 22, weight: .semibold))
                    .foregroundStyle(isSelected ? accent : theme.list.primaryText)
                labelView
                    .font(DiguesTypography.themeThumbnailLabel)
                    .foregroundStyle(isSelected ? accent : theme.list.secondaryText)
                    .lineLimit(1)
            }
            .frame(minWidth: 74, minHeight: 58)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.14) : theme.list.highlightedBackground)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? accent : theme.list.separator, lineWidth: isSelected ? 1.5 : 0.75)
            }
        }
        .buttonStyle(.pressDim)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var labelView: some View {
        switch fontFamily {
        case .inter: Text(verbatim: "Inter")
        case .system: Text("System")
        case .rounded: Text("Rounded")
        case .monospaced: Text("Monospaced")
        }
    }
}

// MARK: - Helpers

private func modernSwiftUIFont(family: ModernFontFamily, size: CGFloat, weight: Font.Weight) -> Font {
    switch family {
    case .inter:
        let postScript: String =
            switch weight {
            case .bold, .heavy, .black: "Inter-Regular_Bold"
            case .semibold: "Inter-Regular_SemiBold"
            case .medium: "Inter-Regular_Medium"
            default: "Inter-Regular"
            }
        return .custom(postScript, size: size)
    case .system:
        return .system(size: size, weight: weight, design: .default)
    case .rounded:
        return .system(size: size, weight: weight, design: .rounded)
    case .monospaced:
        return .system(size: size, weight: weight, design: .monospaced)
    }
}

private func accentContrastInk(for hex: UInt32) -> Color {
    ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, hex) >= ModernThemeCatalog.wcagContrastRatio(0x000000, hex)
        ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)
}
