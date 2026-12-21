import SwiftUI

/// Modern-mode Home & Navigation customization screen: live miniature preview, layout presets,
/// reorderable/toggleable Tab Bar (minimum 2, Chats required), floating buttons, Top Bar controls,
/// Swipe to Open Settings gesture, and Folder Bar style.
struct HomeNavigationView: View {
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.layoutDirection) private var layoutDirection

    private var layout: ModernLayout { appearance.settings.resolvedLayout }
    private var modern: ModernAppearance { appearance.settings.resolvedModern }
    private var activeFlavour: ModernThemeFlavour { modern.resolvedFlavour(systemIsDark: systemColorScheme == .dark) }
    private var activeAccentHex: UInt32 { modern.activeAccentHex(for: activeFlavour) }
    private var canCustomizeLeading: Bool { layout.bottom == .tabs && layout.tabs.contains(.settings) }
    private var orderedAllTabs: [ModernLayout.HomeTab] { layout.tabs + layout.hiddenTabs }

    var body: some View {
        List {
            previewSection
            presetsSection
            bottomBarSection
            if layout.bottom == .tabs { tabBarSection }
            topBarSection
            gesturesSection
            folderBarSection
            resetSection
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Home & Navigation")
        .environment(\.editMode, .constant(.active))
    }

    private var previewSection: some View {
        Section {
            HomeLayoutPreviewCard(layout: layout, flavour: activeFlavour, accentHex: activeAccentHex)
                .clipShape(ConcentricRectangle())
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .moveDisabled(true)
                .deleteDisabled(true)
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
            .moveDisabled(true)
            .deleteDisabled(true)
        } header: {
            Text("Layout Presets").diguesSectionHeaderStyle()
        }
    }

    private var bottomBarSection: some View {
        Section {
            SettingsMenuPickerRow(
                title: "Bottom Bar",
                value: bottomBarTitle(layout.bottom),
                selection: layoutBinding(\.bottom)
            ) {
                Text("Search Pill").tag(ModernLayout.BottomBarStyle.searchPill)
                Text("Search & Compose").tag(ModernLayout.BottomBarStyle.searchAndCompose)
                Text("Tab Bar").tag(ModernLayout.BottomBarStyle.tabs)
                Text("None").tag(ModernLayout.BottomBarStyle.none)
            }
            .moveDisabled(true)
            .deleteDisabled(true)

            if layout.bottom == .tabs {
                SettingsMenuPickerRow(
                    title: "Floating Button",
                    value: tabBarTrailingTitle(layout.tabBarTrailing),
                    selection: layoutBinding(\.tabBarTrailing)
                ) {
                    Text("Search").tag(ModernLayout.TabBarTrailingAction.search)
                    Text("New Message").tag(ModernLayout.TabBarTrailingAction.compose)
                    Text("Search & New Message").tag(ModernLayout.TabBarTrailingAction.searchAndCompose)
                    Text("None").tag(ModernLayout.TabBarTrailingAction.none)
                }
                .moveDisabled(true)
                .deleteDisabled(true)
            }
        } header: {
            Text("Bottom Bar").diguesSectionHeaderStyle()
        } footer: {
            if layout.showsTabBarSearch {
                Text("Bottom search floats on the right side of the tab bar and opens above the keyboard.")
                    .diguesSectionFooterStyle()
            }
        }
    }

    private var tabBarSection: some View {
        Section {
            ForEach(orderedAllTabs) { tab in
                tabRow(tab)
            }
            .onMove { source, destination in
                let visibleCount = layout.tabs.count
                let clampedSource = IndexSet(source.filter { $0 < visibleCount })
                guard !clampedSource.isEmpty else { return }
                let clampedDestination = min(destination, visibleCount)
                withAnimation(DiguesMotion.standardSpring) {
                    appearance.updateLayout { $0 = $0.movingTabs(fromOffsets: clampedSource, toOffset: clampedDestination) }
                }
            }
        } header: {
            Text("Tab Bar").diguesSectionHeaderStyle()
        } footer: {
            Text(tabFooterText).diguesSectionFooterStyle()
        }
    }

    @ViewBuilder
    private func tabRow(_ tab: ModernLayout.HomeTab) -> some View {
        let isVisible = layout.tabs.contains(tab)
        let visibleIndex = layout.tabs.firstIndex(of: tab)
        let canToggleOff = layout.canHide(tab)
        let toggleDisabled = tab == .chats || (isVisible && !canToggleOff)

        let rowContent = HStack(spacing: 12) {
            SettingsIconBadge(systemName: tab.symbolName, color: isVisible ? tab.badgeColor : .gray)
                .opacity(isVisible ? 1 : 0.45)
            Text(tab.title)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(isVisible ? theme.list.primaryText : theme.list.secondaryText)
            Spacer(minLength: 8)
            if tab == .chats {
                Text("Required")
                    .font(DiguesTypography.contactSubtitle)
                    .foregroundStyle(theme.list.secondaryText)
            } else {
                Image(systemName: isVisible ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(
                        isVisible
                            ? (toggleDisabled ? theme.list.secondaryText.opacity(0.45) : theme.accent)
                            : theme.list.secondaryText
                    )
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())

        Group {
            if toggleDisabled {
                rowContent
            } else {
                Button {
                    DiguesHaptics.tap()
                    withAnimation(DiguesMotion.standardSpring) {
                        appearance.updateLayout { $0 = $0.settingVisible(!isVisible, for: tab) }
                    }
                } label: {
                    rowContent
                }
                .buttonStyle(.plain)
            }
        }
        .deleteDisabled(true)
        .moveDisabled(!isVisible)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(tab.title))
        .accessibilityValue(
            tab == .chats ? Text("Always shown") : (isVisible ? Text("Shown") : Text("Hidden"))
        )
        .accessibilityHint(toggleDisabled && tab != .chats ? Text("At least two tabs are required.") : Text(""))
        .accessibilityAddTraits(isVisible && tab != .chats ? .isSelected : [])
        .modifier(
            TabReorderAccessibility(
                canMoveUp: visibleIndex.map { $0 > 0 } ?? false,
                canMoveDown: visibleIndex.map { $0 < layout.tabs.count - 1 } ?? false,
                onMoveUp: {
                    withAnimation(DiguesMotion.standardSpring) {
                        appearance.updateLayout { $0 = $0.movingTab(tab, by: -1) }
                    }
                },
                onMoveDown: {
                    withAnimation(DiguesMotion.standardSpring) {
                        appearance.updateLayout { $0 = $0.movingTab(tab, by: 1) }
                    }
                }
            )
        )
    }

    private var tabFooterText: LocalizedStringResource {
        let hasHidden = !layout.hiddenTabs.isEmpty
        if !layout.tabs.contains(.settings) {
            return
                "Drag visible tabs to reorder. Keep at least two tabs shown. When you leave this screen, Settings moves to the Chats menu."
        }
        if hasHidden {
            return "Drag visible tabs to reorder. Keep at least two tabs shown. Hidden tabs stay available in the Chats menu."
        }
        return "Drag visible tabs to reorder. Keep at least two tabs shown."
    }

    private var topBarSection: some View {
        Section {
            SettingsMenuPickerRow(
                title: "Left Button",
                value: leadingButtonTitle(layout.leading),
                selection: layoutBinding(\.leading)
            ) {
                Text("Profile").tag(ModernLayout.TopLeadingButton.profile)
                Text("Edit").tag(ModernLayout.TopLeadingButton.edit)
                Text("Search").tag(ModernLayout.TopLeadingButton.search)
                Text("New Message").tag(ModernLayout.TopLeadingButton.compose)
                Text("None").tag(ModernLayout.TopLeadingButton.none)
            }
            .disabled(!canCustomizeLeading)
            .moveDisabled(true)
            .deleteDisabled(true)

            SettingsMenuPickerRow(
                title: "Right Button",
                value: trailingButtonTitle(layout.trailingOverride),
                selection: trailingBinding
            ) {
                Text("Automatic").tag(ModernLayout.TopTrailingButton?.none)
                Text("New Message").tag(Optional(ModernLayout.TopTrailingButton.compose))
                Text("Search").tag(Optional(ModernLayout.TopTrailingButton.search))
                Text("Edit").tag(Optional(ModernLayout.TopTrailingButton.edit))
                Text("Settings").tag(Optional(ModernLayout.TopTrailingButton.settings))
                Text("Contacts").tag(Optional(ModernLayout.TopTrailingButton.contacts))
                Text("Archived Chats").tag(Optional(ModernLayout.TopTrailingButton.archive))
                Text("Offline Mode").tag(Optional(ModernLayout.TopTrailingButton.offlineMode))
                Text("None").tag(Optional(ModernLayout.TopTrailingButton.none))
            }
            .moveDisabled(true)
            .deleteDisabled(true)
        } header: {
            Text("Top Bar").diguesSectionHeaderStyle()
        } footer: {
            if !canCustomizeLeading {
                Text("Profile stays on the left so Settings is always one tap away.")
                    .diguesSectionFooterStyle()
            }
        }
    }

    private var gesturesSection: some View {
        Section {
            Toggle(isOn: layoutBinding(\.swipeToSettings)) {
                Text("Swipe to Open Settings").font(DiguesTypography.listRowTitle)
            }
            .tint(theme.list.switchOn)
            .moveDisabled(true)
            .deleteDisabled(true)
        } header: {
            Text("Gestures").diguesSectionHeaderStyle()
        } footer: {
            Text(
                layoutDirection == .rightToLeft
                    ? "Swipe inward from the left edge of Chats to open Settings. Chat rows still swipe for Mute, Delete and Archive."
                    : "Swipe inward from the right edge of Chats to open Settings. Chat rows still swipe for Mute, Delete and Archive."
            )
            .diguesSectionFooterStyle()
        }
    }

    private var folderBarSection: some View {
        Section {
            SettingsMenuPickerRow(
                title: "Folder Bar",
                value: folderBarTitle(layout.folders),
                selection: layoutBinding(\.folders)
            ) {
                Text("Pills").tag(ModernLayout.FolderBarStyle.pills)
                Text("Hidden").tag(ModernLayout.FolderBarStyle.hidden)
            }
            .moveDisabled(true)
            .deleteDisabled(true)
        } header: {
            Text("Folder Bar").diguesSectionHeaderStyle()
        }
    }

    private var resetSection: some View {
        Section {
            Button(role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearance.updateLayout { $0 = ModernLayout(chat: $0.chat) }
                }
                DiguesHaptics.tap()
            } label: {
                Text("Reset to Defaults")
                    .font(DiguesTypography.listRowTitle)
                    .frame(maxWidth: .infinity)
            }
            .disabled(layout == ModernLayout(chat: layout.chat).normalized())
            .moveDisabled(true)
            .deleteDisabled(true)
        }
    }

    private func leadingButtonTitle(_ style: ModernLayout.TopLeadingButton) -> String {
        switch style {
        case .profile: String(localized: "Profile")
        case .edit: String(localized: "Edit")
        case .search: String(localized: "Search")
        case .compose: String(localized: "New Message")
        case .none: String(localized: "None")
        }
    }

    private func trailingButtonTitle(_ style: ModernLayout.TopTrailingButton?) -> String {
        guard let style else { return String(localized: "Automatic") }
        return switch style {
        case .compose: String(localized: "New Message")
        case .search: String(localized: "Search")
        case .edit: String(localized: "Edit")
        case .settings: String(localized: "Settings")
        case .contacts: String(localized: "Contacts")
        case .archive: String(localized: "Archived Chats")
        case .offlineMode: String(localized: "Offline Mode")
        case .none: String(localized: "None")
        }
    }

    private func bottomBarTitle(_ style: ModernLayout.BottomBarStyle) -> String {
        switch style {
        case .searchPill: String(localized: "Search Pill")
        case .searchAndCompose: String(localized: "Search & Compose")
        case .tabs: String(localized: "Tab Bar")
        case .none: String(localized: "None")
        }
    }

    private func tabBarTrailingTitle(_ style: ModernLayout.TabBarTrailingAction) -> String {
        switch style {
        case .search: String(localized: "Search")
        case .compose: String(localized: "New Message")
        case .searchAndCompose: String(localized: "Search & New Message")
        case .none: String(localized: "None")
        }
    }

    private func folderBarTitle(_ style: ModernLayout.FolderBarStyle) -> String {
        switch style {
        case .pills: String(localized: "Pills")
        case .hidden: String(localized: "Hidden")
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

    private var trailingBinding: Binding<ModernLayout.TopTrailingButton?> {
        Binding(
            get: { layout.trailingOverride },
            set: { value in
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearance.updateLayout { $0.trailingOverride = value }
                }
            }
        )
    }

    private func applyPreset(_ preset: ModernLayout.Preset) {
        let target = ModernLayout.preset(preset)
        withAnimation(.easeInOut(duration: 0.2)) {
            appearance.updateLayout { state in
                state.leading = target.leading
                state.trailingOverride = target.trailingOverride
                state.bottom = target.bottom
                state.tabBarTrailing = target.tabBarTrailing
                state.tabs = target.tabs
                state.swipeToSettings = target.swipeToSettings
            }
        }
        DiguesHaptics.tap()
    }
}

private extension ModernLayout.HomeTab {
    var title: LocalizedStringKey {
        switch self {
        case .chats: "Chats"
        case .contacts: "Contacts"
        case .settings: "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .chats: "bubble.left.and.bubble.right.fill"
        case .contacts: "person.crop.circle.fill"
        case .settings: "gearshape.fill"
        }
    }

    var badgeColor: SettingsIconColor {
        switch self {
        case .chats: .blue
        case .contacts: .green
        case .settings: .gray
        }
    }
}

private struct TabReorderAccessibility: ViewModifier {
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: Text("Move Up")) {
                if canMoveUp { onMoveUp() }
            }
            .accessibilityAction(named: Text("Move Down")) {
                if canMoveDown { onMoveDown() }
            }
    }
}

// MARK: - Miniature Home Preview Card

private struct HomeLayoutPreviewCard: View {
    let layout: ModernLayout
    let flavour: ModernThemeFlavour
    let accentHex: UInt32

    private static let height: CGFloat = 200

    private var showsInlineSearch: Bool {
        layout.bottom == .none
            || (layout.bottom == .tabs && !layout.showsTabBarSearch && layout.leading != .search && layout.trailing != .search)
    }

    var body: some View {
        let palette = flavour.resolvedPalette(accentRGB: accentHex)
        let accent = Color(hex: accentHex)
        let accentOnText: Color =
            ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, accentHex)
                >= ModernThemeCatalog.wcagContrastRatio(0x000000, accentHex)
            ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)

        VStack(spacing: 6) {
            topBar(palette: palette, accent: accent)

            if showsInlineSearch {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .medium))
                    Text("Search").font(DiguesFont(size: 10.5, scalesWithDynamicType: false))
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
                            .font(DiguesFont(size: 10, weight: selected ? .semibold : .medium, scalesWithDynamicType: false))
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
        .overlay(alignment: .bottomTrailing) {
            if layout.showsTabBarCompose {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentOnText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(accent))
                    .padding(.trailing, layout.showsTabBarSearch ? 15 : 14)
                    .padding(.bottom, layout.showsTabBarSearch ? 44 : 42)
            }
        }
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
                    Text("Edit").font(DiguesFont(size: 11, weight: .medium, scalesWithDynamicType: false)).foregroundStyle(accent)
                case .search:
                    Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                case .compose:
                    Image(systemName: "square.and.pencil").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                case .none:
                    Color.clear.frame(width: 22, height: 22)
                }
            }
            .frame(width: 36, alignment: .leading)

            Spacer(minLength: 0)
            Text("Chats").font(DiguesFont(size: 13, weight: .semibold, scalesWithDynamicType: false)).foregroundStyle(
                Color(hex: palette.primaryText))
            Spacer(minLength: 0)

            Group {
                switch layout.trailing {
                case .compose:
                    Image(systemName: "square.and.pencil").font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
                case .edit:
                    Text("Edit").font(DiguesFont(size: 11, weight: .medium, scalesWithDynamicType: false)).foregroundStyle(accent)
                case .search:
                    Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                case .settings:
                    Image(systemName: "gearshape").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                case .contacts:
                    Image(systemName: "person.2").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                case .archive:
                    Image(systemName: "archivebox").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                case .offlineMode:
                    Image(systemName: "airplane").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                case .none:
                    Color.clear.frame(width: 22, height: 22)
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
                .overlay {
                    Text(verbatim: initials).font(DiguesFont(size: 10, weight: .bold, scalesWithDynamicType: false))
                        .foregroundStyle(avatarColor)
                }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title).font(DiguesFont(size: 11.5, weight: .semibold, scalesWithDynamicType: false)).foregroundStyle(
                        Color(hex: palette.primaryText)
                    )
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(verbatim: time).font(DiguesFont(size: 9.5, scalesWithDynamicType: false)).foregroundStyle(
                        Color(hex: palette.secondaryText))
                }
                HStack(spacing: 4) {
                    Text(preview).font(DiguesFont(size: 10.5, scalesWithDynamicType: false)).foregroundStyle(
                        Color(hex: palette.secondaryText)
                    ).lineLimit(1)
                    Spacer(minLength: 4)
                    if unread > 0 {
                        Text(verbatim: "\(unread)")
                            .font(DiguesFont(size: 9, weight: .bold, scalesWithDynamicType: false))
                            .foregroundStyle(accentOnText)
                            .padding(.horizontal, 4.5)
                            .frame(height: 14)
                            .background(Capsule().fill(accent))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func bottomBar(palette: ModernFlavourPalette, accent: Color, accentOnText: Color) -> some View {
        switch layout.bottom {
        case .searchPill:
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .medium))
                Text("Search").font(DiguesFont(size: 10.5, weight: .medium, scalesWithDynamicType: false))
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
                    Text("Search").font(DiguesFont(size: 10.5, weight: .medium, scalesWithDynamicType: false))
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
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(layout.tabs) { tab in
                        let isChats = tab == .chats
                        VStack(spacing: 1) {
                            Image(systemName: tabSymbol(tab)).font(.system(size: 10.5, weight: .semibold))
                            Text(tab.title).font(DiguesFont(size: 8.5, weight: .medium, scalesWithDynamicType: false))
                        }
                        .foregroundStyle(isChats ? accent : Color(hex: palette.secondaryText))
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(Capsule().fill(Color(hex: palette.surface)))
                .overlay { Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }

                if layout.showsTabBarSearch {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(hex: palette.primaryText))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color(hex: palette.surface)))
                        .overlay { Circle().strokeBorder(Color(hex: palette.border), lineWidth: 0.5) }
                }
            }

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
        case .photos: "Photos Style"
        case .focused: "Focused"
        case .tabs: "Tabs"
        case .topSearch: "Top Search"
        }
    }

    private var symbolName: String {
        switch preset {
        case .minimal: "rectangle.bottomthird.inset.filled"
        case .oneHanded: "hand.point.up.left"
        case .photos: "square.grid.2x2"
        case .focused: "sparkles"
        case .tabs: "dock.rectangle"
        case .topSearch: "magnifyingglass"
        }
    }
}
