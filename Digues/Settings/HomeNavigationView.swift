import SwiftUI

/// Modern-mode Home & Navigation customization screen: live miniature preview, layout presets, bars, and list styling.
struct HomeNavigationView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var systemColorScheme

    private var layout: ModernLayout {
        appearance.settings.resolvedLayout
    }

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

    private var canCustomizeLeading: Bool {
        layout.bottom == .tabs && layout.tabs.contains(.settings)
    }

    var body: some View {
        List {
            previewSection
            presetsSection
            topBarSection
            bottomBarSection
            foldersAndListSection
            resetSection
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Home & Navigation")
    }

    // MARK: - Live Preview

    private var previewSection: some View {
        Section {
            HomeLayoutPreviewCard(
                layout: layout,
                flavour: activeFlavour,
                accentHex: activeAccentHex
            )
            .clipShape(ConcentricRectangle())
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }

    // MARK: - Layout Presets

    private var presetsSection: some View {
        Section {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(ModernLayout.Preset.allCases) { preset in
                    LayoutPresetCard(
                        preset: preset,
                        isSelected: layout.matchingPreset == preset,
                        accent: theme.accent
                    ) {
                        applyPreset(preset)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("Layout Presets")
        }
    }

    // MARK: - Top Bar

    private var topBarSection: some View {
        Section {
            Picker(
                "Left Button",
                selection: Binding(
                    get: { layout.leading },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.leading = value }
                        }
                    }
                )
            ) {
                Text("Profile").tag(ModernLayout.TopLeadingButton.profile)
                Text("Edit").tag(ModernLayout.TopLeadingButton.edit)
                Text("None").tag(ModernLayout.TopLeadingButton.none)
            }
            .font(DiguesTypography.listRowTitle)
            .disabled(!canCustomizeLeading)

            Picker(
                "Right Button",
                selection: Binding(
                    get: { layout.trailing },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.trailing = value }
                        }
                    }
                )
            ) {
                Text("Compose").tag(ModernLayout.TopTrailingButton.compose)
                Text("Edit").tag(ModernLayout.TopTrailingButton.edit)
            }
            .font(DiguesTypography.listRowTitle)
            .disabled(true)
        } header: {
            Text("Top Bar")
        } footer: {
            Text("Top bar buttons adjust automatically so Settings and Compose always stay reachable.")
        }
    }

    // MARK: - Bottom Bar

    private var bottomBarSection: some View {
        Section {
            Picker(
                "Bottom Bar",
                selection: Binding(
                    get: { layout.bottom },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.bottom = value }
                        }
                    }
                )
            ) {
                Text("Search Pill").tag(ModernLayout.BottomBarStyle.searchPill)
                Text("Search & Compose").tag(ModernLayout.BottomBarStyle.searchAndCompose)
                Text("Tab Bar").tag(ModernLayout.BottomBarStyle.tabs)
                Text("None").tag(ModernLayout.BottomBarStyle.none)
            }
            .font(DiguesTypography.listRowTitle)

            if layout.bottom == .tabs {
                Toggle(isOn: tabBinding(.contacts)) {
                    Text("Contacts").font(DiguesTypography.listRowTitle)
                }
                .tint(theme.list.switchOn)

                Toggle(isOn: tabBinding(.settings)) {
                    Text("Settings").font(DiguesTypography.listRowTitle)
                }
                .tint(theme.list.switchOn)
            }
        } header: {
            Text("Bottom Bar")
        } footer: {
            if layout.bottom == .tabs {
                Text("Chats is always shown. Compose, Search, and Settings stay reachable automatically.")
            }
        }
    }

    // MARK: - Folders & List

    private var foldersAndListSection: some View {
        Section {
            Picker(
                "Folder Bar",
                selection: Binding(
                    get: { layout.folders },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.folders = value }
                        }
                    }
                )
            ) {
                Text("Pills").tag(ModernLayout.FolderBarStyle.pills)
                Text("Capsule").tag(ModernLayout.FolderBarStyle.capsule)
                Text("Hidden").tag(ModernLayout.FolderBarStyle.hidden)
            }
            .font(DiguesTypography.listRowTitle)

            Picker(
                "Row Density",
                selection: Binding(
                    get: { layout.density },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.density = value }
                        }
                    }
                )
            ) {
                Text("Compact").tag(ModernLayout.RowDensity.compact)
                Text("Comfortable").tag(ModernLayout.RowDensity.comfortable)
                Text("Spacious").tag(ModernLayout.RowDensity.spacious)
            }
            .font(DiguesTypography.listRowTitle)

            Picker(
                "Avatar Shape",
                selection: Binding(
                    get: { layout.avatarShape },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.avatarShape = value }
                        }
                    }
                )
            ) {
                Text("Circle").tag(ModernLayout.AvatarShape.circle)
                Text("Squircle").tag(ModernLayout.AvatarShape.squircle)
            }
            .font(DiguesTypography.listRowTitle)

            Picker(
                "Unread Badge",
                selection: Binding(
                    get: { layout.badgeStyle },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.badgeStyle = value }
                        }
                    }
                )
            ) {
                Text("Accent").tag(ModernLayout.UnreadBadgeStyle.accent)
                Text("Monochrome").tag(ModernLayout.UnreadBadgeStyle.monochrome)
            }
            .font(DiguesTypography.listRowTitle)

            Toggle(
                isOn: Binding(
                    get: { layout.showFolderDots },
                    set: { value in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appearance.updateLayout { $0.showFolderDots = value }
                        }
                    }
                )
            ) {
                Text("Folder Dots").font(DiguesTypography.listRowTitle)
            }
            .tint(theme.list.switchOn)
        } header: {
            Text("Folders & List")
        }
    }

    // MARK: - Reset

    private var resetSection: some View {
        Section {
            Button(role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearance.updateLayout { $0 = ModernLayout() }
                }
                DiguesHaptics.tap()
            } label: {
                Text("Reset to Defaults")
                    .font(DiguesTypography.listRowTitle)
                    .frame(maxWidth: .infinity)
            }
            .disabled(layout == ModernLayout().normalized())
        }
    }

    // MARK: - Helpers

    private func applyPreset(_ preset: ModernLayout.Preset) {
        let target = ModernLayout.preset(preset)
        withAnimation(.easeInOut(duration: 0.2)) {
            appearance.updateLayout { state in
                state.leading = target.leading
                state.trailing = target.trailing
                state.bottom = target.bottom
                state.tabs = target.tabs
            }
        }
        DiguesHaptics.tap()
    }

    private func tabBinding(_ tab: ModernLayout.HomeTab) -> Binding<Bool> {
        Binding(
            get: { layout.tabs.contains(tab) },
            set: { enabled in
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearance.updateLayout { state in
                        if enabled {
                            if !state.tabs.contains(tab) {
                                state.tabs.append(tab)
                            }
                        } else {
                            state.tabs.removeAll { $0 == tab }
                        }
                        // Keep canonical order: Chats, Contacts, Settings.
                        let order: [ModernLayout.HomeTab] = [.chats, .contacts, .settings]
                        state.tabs = order.filter { state.tabs.contains($0) }
                    }
                }
            }
        )
    }
}

// MARK: - Miniature Home Preview Card

private struct HomeLayoutPreviewCard: View {
    let layout: ModernLayout
    let flavour: ModernThemeFlavour
    let accentHex: UInt32

    private static let height: CGFloat = 200

    private var avatarSize: CGFloat {
        switch layout.density {
        case .compact: 24
        case .comfortable: 28
        case .spacious: 32
        }
    }

    private var rowSpacing: CGFloat {
        switch layout.density {
        case .compact: 4
        case .comfortable: 7
        case .spacious: 10
        }
    }

    var body: some View {
        let palette = flavour.palette
        let accent = Color(hex: accentHex)
        let accentOnText: Color =
            ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accentHex)
                >= ModernThemeCatalog.wcagContrastRatio(0x000000, accentHex)
            ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)
        let badgeBackground = layout.badgeStyle == .accent ? accent : Color(hex: palette.elevatedSurface)
        let badgeForeground = layout.badgeStyle == .accent ? accentOnText : Color(hex: palette.primaryText)

        VStack(spacing: 6) {
            topBar(palette: palette, accent: accent)

            if layout.bottom == .none {
                topSearchBar(palette: palette)
            }

            if layout.folders != .hidden {
                folderBar(palette: palette, accent: accent, accentOnText: accentOnText)
            }

            VStack(spacing: rowSpacing) {
                sampleRow(
                    initials: "DT",
                    title: String(localized: "Design Team"),
                    preview: String(localized: "New mockups are ready"),
                    time: "19:20",
                    unread: 3,
                    palette: palette,
                    avatarColor: Color(hex: flavour.family.groupAuthorPalette.first ?? accentHex),
                    badgeBackground: badgeBackground,
                    badgeForeground: badgeForeground
                )
                sampleRow(
                    initials: "MA",
                    title: String(localized: "Marta"),
                    preview: String(localized: "See you tomorrow!"),
                    time: "18:10",
                    unread: 0,
                    palette: palette,
                    avatarColor: accent,
                    badgeBackground: badgeBackground,
                    badgeForeground: badgeForeground
                )
            }
            .padding(.top, 2)

            Spacer(minLength: 0)

            bottomBar(palette: palette, accent: accent, accentOnText: accentOnText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(Color(hex: palette.canvas))
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Home layout preview")
    }

    private func topBar(palette: ModernFlavourPalette, accent: Color) -> some View {
        HStack {
            Group {
                switch layout.leading {
                case .profile:
                    Circle()
                        .fill(accent.opacity(0.22))
                        .frame(width: 22, height: 22)
                        .overlay {
                            Image(systemName: "person.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                case .edit:
                    Text("Edit")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accent)
                case .none:
                    Color.clear.frame(width: 22, height: 22)
                }
            }
            .frame(width: 36, alignment: .leading)

            Spacer(minLength: 0)

            Text("Chats")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(hex: palette.primaryText))

            Spacer(minLength: 0)

            Group {
                switch layout.trailing {
                case .compose:
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                case .edit:
                    Text("Edit")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accent)
                }
            }
            .frame(width: 36, alignment: .trailing)
        }
        .frame(height: 22)
    }

    private func topSearchBar(palette: ModernFlavourPalette) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color(hex: palette.secondaryText))
            Text("Search")
                .font(.system(size: 10.5))
                .foregroundStyle(Color(hex: palette.secondaryText))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: palette.surface)))
    }

    private func folderBar(palette: ModernFlavourPalette, accent: Color, accentOnText: Color) -> some View {
        HStack(spacing: 6) {
            folderChip(
                title: String(localized: "All"),
                selected: true,
                showDot: false,
                palette: palette,
                accent: accent,
                accentOnText: accentOnText
            )
            folderChip(
                title: String(localized: "Work"),
                selected: false,
                showDot: layout.showFolderDots,
                palette: palette,
                accent: accent,
                accentOnText: accentOnText
            )
            folderChip(
                title: String(localized: "Friends"),
                selected: false,
                showDot: false,
                palette: palette,
                accent: accent,
                accentOnText: accentOnText
            )
            Spacer(minLength: 0)
        }
        .padding(layout.folders == .capsule ? 3 : 0)
        .background {
            if layout.folders == .capsule {
                Capsule().fill(Color(hex: palette.surface))
            }
        }
    }

    private func folderChip(
        title: String,
        selected: Bool,
        showDot: Bool,
        palette: ModernFlavourPalette,
        accent: Color,
        accentOnText: Color
    ) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? accentOnText : Color(hex: palette.secondaryText))
            if showDot {
                Circle()
                    .fill(accent)
                    .frame(width: 5, height: 5)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background {
            if selected {
                Capsule().fill(accent)
            } else if layout.folders == .pills {
                Capsule().fill(Color(hex: palette.surface))
            }
        }
    }

    private func sampleRow(
        initials: String,
        title: String,
        preview: String,
        time: String,
        unread: Int,
        palette: ModernFlavourPalette,
        avatarColor: Color,
        badgeBackground: Color,
        badgeForeground: Color
    ) -> some View {
        HStack(spacing: 8) {
            Group {
                if layout.avatarShape == .circle {
                    Circle()
                        .fill(avatarColor.opacity(0.22))
                } else {
                    RoundedRectangle(cornerRadius: avatarSize * 0.28, style: .continuous)
                        .fill(avatarColor.opacity(0.22))
                }
            }
            .frame(width: avatarSize, height: avatarSize)
            .overlay {
                Text(verbatim: initials)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(avatarColor)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.primaryText))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: time)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color(hex: palette.secondaryText))
                }
                HStack(spacing: 4) {
                    Text(preview)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(hex: palette.secondaryText))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if unread > 0 {
                        Text(verbatim: "\(unread)")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(badgeForeground)
                            .padding(.horizontal, 5)
                            .frame(height: 14)
                            .background(Capsule().fill(badgeBackground))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func bottomBar(palette: ModernFlavourPalette, accent: Color, accentOnText: Color) -> some View {
        switch layout.bottom {
        case .searchPill:
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                Text("Search")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Color(hex: palette.secondaryText))
            .padding(.horizontal, 14)
            .frame(height: 24)
            .background(Capsule().fill(Color(hex: palette.surface)))
            .overlay { Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }

        case .searchAndCompose:
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .medium))
                    Text("Search")
                        .font(.system(size: 10.5, weight: .medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color(hex: palette.secondaryText))
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(Capsule().fill(Color(hex: palette.surface)))
                .overlay { Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }

                Image(systemName: "square.and.pencil")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accentOnText)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(accent))
            }

        case .tabs:
            HStack(spacing: 0) {
                ForEach(layout.tabs) { tab in
                    let isChats = tab == .chats
                    VStack(spacing: 1) {
                        Image(systemName: tabSymbol(tab))
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(tabTitle(tab))
                            .font(.system(size: 8.5, weight: .medium))
                    }
                    .foregroundStyle(isChats ? accent : Color(hex: palette.secondaryText))
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Capsule().fill(Color(hex: palette.surface)))
            .overlay { Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }

        case .none:
            EmptyView()
        }
    }

    private func tabSymbol(_ tab: ModernLayout.HomeTab) -> String {
        switch tab {
        case .chats: "bubble.left.and.bubble.right.fill"
        case .contacts: "person.2"
        case .settings: "gearshape"
        }
    }

    private func tabTitle(_ tab: ModernLayout.HomeTab) -> LocalizedStringKey {
        switch tab {
        case .chats: "Chats"
        case .contacts: "Contacts"
        case .settings: "Settings"
        }
    }
}

// MARK: - Layout Preset Card

private struct LayoutPresetCard: View {
    let preset: ModernLayout.Preset
    let isSelected: Bool
    let accent: Color
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbolName)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isSelected ? accent : theme.list.secondaryText)
                    .frame(height: 22)
                Text(title)
                    .font(DiguesTypography.listRowTitle)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? accent : theme.list.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 68)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.14) : theme.list.highlightedBackground)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? accent : theme.list.separator, lineWidth: isSelected ? 1.5 : 0.75)
            }
        }
        .buttonStyle(.pressDim)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var title: LocalizedStringKey {
        switch preset {
        case .minimal: "Minimal"
        case .oneHanded: "One-Handed"
        case .tabs: "Tabs"
        case .topSearch: "Top Search"
        }
    }

    private var symbolName: String {
        switch preset {
        case .minimal: "rectangle.bottomthird.inset.filled"
        case .oneHanded: "hand.point.up.left"
        case .tabs: "dock.rectangle"
        case .topSearch: "magnifyingglass"
        }
    }
}
