import SwiftUI

/// Modern-mode Home & Navigation customization screen: live miniature preview, layout presets, bars, and folder bar.
struct HomeNavigationView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var systemColorScheme

    private var layout: ModernLayout { appearance.settings.resolvedLayout }
    private var modern: ModernAppearance { appearance.settings.resolvedModern }
    private var activeFlavour: ModernThemeFlavour { modern.resolvedFlavour(systemIsDark: systemColorScheme == .dark) }
    private var activeAccentHex: UInt32 { modern.activeAccentHex(for: activeFlavour) }
    private var canCustomizeLeading: Bool { layout.bottom == .tabs && layout.tabs.contains(.settings) }

    var body: some View {
        List {
            previewSection
            presetsSection
            if canCustomizeLeading { topBarSection }
            bottomBarSection
            folderBarSection
            resetSection
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Home & Navigation")
    }

    private var previewSection: some View {
        Section {
            HomeLayoutPreviewCard(layout: layout, flavour: activeFlavour, accentHex: activeAccentHex)
                .clipShape(ConcentricRectangle())
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        }
    }

    private var presetsSection: some View {
        Section {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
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
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .listRowInsets(EdgeInsets())
        } header: {
            Text("Layout Presets")
        }
    }

    private var topBarSection: some View {
        Section {
            Picker(
                "Left Button",
                selection: layoutBinding(\.leading)
            ) {
                Text("Profile").tag(ModernLayout.TopLeadingButton.profile)
                Text("Edit").tag(ModernLayout.TopLeadingButton.edit)
                Text("None").tag(ModernLayout.TopLeadingButton.none)
            }
            .font(DiguesTypography.listRowTitle)
        } header: {
            Text("Top Bar")
        }
    }

    private var bottomBarSection: some View {
        Section {
            Picker("Bottom Bar", selection: layoutBinding(\.bottom)) {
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
        }
    }

    private var folderBarSection: some View {
        Section {
            Picker("Folder Bar", selection: layoutBinding(\.folders)) {
                Text("Pills").tag(ModernLayout.FolderBarStyle.pills)
                Text("Hidden").tag(ModernLayout.FolderBarStyle.hidden)
            }
            .font(DiguesTypography.listRowTitle)
        } header: {
            Text("Folder Bar")
        }
    }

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

    private func layoutBinding<Value>(_ keyPath: WritableKeyPath<ModernLayout, Value>) -> Binding<Value> {
        Binding(
            get: { layout[keyPath: keyPath] },
            set: { value in
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearance.updateLayout { $0[keyPath: keyPath] = value }
                }
            }
        )
    }

    private func applyPreset(_ preset: ModernLayout.Preset) {
        let target = ModernLayout.preset(preset)
        withAnimation(.easeInOut(duration: 0.2)) {
            appearance.updateLayout { state in
                state.leading = target.leading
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
                            if !state.tabs.contains(tab) { state.tabs.append(tab) }
                        } else {
                            state.tabs.removeAll { $0 == tab }
                        }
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

    var body: some View {
        let palette = flavour.resolvedPalette(accentRGB: accentHex)
        let accent = Color(hex: accentHex)
        let accentOnText: Color =
            ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accentHex)
                >= ModernThemeCatalog.wcagContrastRatio(0x000000, accentHex)
            ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)

        VStack(spacing: 6) {
            topBar(palette: palette, accent: accent)

            if layout.bottom == .none {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .medium))
                    Text("Search").font(.system(size: 10.5))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color(hex: palette.secondaryText))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: palette.surface)))
            }

            if layout.folders != .hidden {
                HStack(spacing: 6) {
                    let folders: [(String, Bool)] = [
                        (String(localized: "All"), true),
                        (String(localized: "Work"), false),
                        (String(localized: "Friends"), false),
                    ]
                    ForEach(folders, id: \.0) { title, selected in
                        Text(title)
                            .font(.system(size: 10, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? accentOnText : Color(hex: palette.secondaryText))
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background { Capsule().fill(selected ? accent : Color(hex: palette.surface)) }
                    }
                    Spacer(minLength: 0)
                }
            }

            VStack(spacing: 7) {
                sampleRow(
                    initials: "DT", title: String(localized: "Design Team"),
                    preview: String(localized: "New mockups are ready"), time: "19:20", unread: 3,
                    palette: palette,
                    avatarColor: Color(hex: flavour.family.groupAuthorPalette.first ?? accentHex),
                    accent: accent, accentOnText: accentOnText)
                sampleRow(
                    initials: "MA", title: String(localized: "Marta"),
                    preview: String(localized: "See you tomorrow!"), time: "18:10", unread: 0,
                    palette: palette, avatarColor: accent, accent: accent, accentOnText: accentOnText)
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
                    Circle().fill(accent.opacity(0.22)).frame(width: 22, height: 22)
                        .overlay {
                            Image(systemName: "person.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(accent)
                        }
                case .edit:
                    Text("Edit").font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                case .none:
                    Color.clear.frame(width: 22, height: 22)
                }
            }
            .frame(width: 36, alignment: .leading)

            Spacer(minLength: 0)
            Text("Chats").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: palette.primaryText))
            Spacer(minLength: 0)

            Group {
                switch layout.trailing {
                case .compose:
                    Image(systemName: "square.and.pencil").font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
                case .edit:
                    Text("Edit").font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                }
            }
            .frame(width: 36, alignment: .trailing)
        }
        .frame(height: 22)
    }

    private func sampleRow(
        initials: String, title: String, preview: String, time: String, unread: Int,
        palette: ModernFlavourPalette, avatarColor: Color, accent: Color, accentOnText: Color
    ) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(avatarColor.opacity(0.22))
                .frame(width: 28, height: 28)
                .overlay { Text(verbatim: initials).font(.system(size: 10, weight: .bold)).foregroundStyle(avatarColor) }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: palette.primaryText))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: time).font(.system(size: 9.5)).foregroundStyle(Color(hex: palette.secondaryText))
                }
                HStack(spacing: 4) {
                    Text(preview).font(.system(size: 10.5)).foregroundStyle(Color(hex: palette.secondaryText)).lineLimit(1)
                    Spacer(minLength: 4)
                    if unread > 0 {
                        Text(verbatim: "\(unread)").font(.system(size: 9, weight: .semibold)).foregroundStyle(accentOnText)
                            .padding(.horizontal, 5).frame(height: 14).background(Capsule().fill(accent))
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
                Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .medium))
                Text("Search").font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Color(hex: palette.secondaryText))
            .padding(.horizontal, 14)
            .frame(height: 24)
            .background(Capsule().fill(Color(hex: palette.surface)))
            .overlay { Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }

        case .searchAndCompose:
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .medium))
                    Text("Search").font(.system(size: 10.5, weight: .medium))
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
                        Image(systemName: tabSymbol(tab)).font(.system(size: 10.5, weight: .semibold))
                        Text(tabTitle(tab)).font(.system(size: 8.5, weight: .medium))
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
