import SwiftUI

struct ChatThemesView: View {
    var initialEditor: ThemeEditorRoute.Kind?
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @State private var editor: ThemeEditorRoute?
    @State private var remove: SavedChatTheme?
    @State private var openedInitialEditor = false

    private var preset: DiguesThemePreset { appearance.settings.preset(isDark: colorScheme == .dark) }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ChatThemeTiles()
                }
                .listRowInsets(.init(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("Themes").diguesSectionHeaderStyle()
            }
            if let saved = appearance.settings.savedStyles, !saved.isEmpty {
                Section {
                    ForEach(saved) { style in
                        Button {
                            appearance.settings.selectStyle(style.id)
                        } label: {
                            HStack {
                                Text(style.name).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                                Spacer()
                                if appearance.settings.currentStyleID == style.id { Image(systemName: "checkmark") }
                            }
                        }
                        .contextMenu {
                            ShareLink(
                                item: ChatThemeFile(style: style, settings: appearance.settings),
                                preview: SharePreview(style.name)
                            ) {
                                Label("Share Colors", systemImage: "square.and.arrow.up")
                            }
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) { remove = style }
                        }
                    }
                } header: {
                    Text("My Themes").diguesSectionHeaderStyle()
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    AppearancePreviewCard()
                    BaseThemePicker(
                        presets: DiguesThemePreset.allCases.filter { $0.isDark == preset.isDark },
                        selected: preset
                    ) { appearance.settings.select($0, currentlyDark: colorScheme == .dark) }
                    .padding(16)
                }
                .listRowInsets(EdgeInsets())
                accentStrip
                    .listRowInsets(EdgeInsets())
                Button("Edit Colors", systemImage: "paintbrush") { begin(.edit) }
                    .font(DiguesTypography.listRowTitle)
                Button("New Theme", systemImage: "plus") { begin(.create) }
                    .font(DiguesTypography.listRowTitle)
            } header: {
                Text("Custom Theme").diguesSectionHeaderStyle()
            }
        }
        .appearanceList(topInset: 14)
        .navigationTitle("Chat Themes")
        .onAppear {
            guard let initialEditor, !openedInitialEditor else { return }
            openedInitialEditor = true
            begin(initialEditor)
        }
        .sheet(item: $editor) { route in
            if route.kind == .create {
                CreateChatThemeView(route: route)
            } else {
                ThemeColorsEditor(preset: route.preset, base: route.settings, initial: route.paint) { paint in
                    guard appearance.settings.currentStyleID == route.settings.currentStyleID else { return }
                    paint.apply(changesFrom: route.paint, to: &appearance.settings, preset: route.preset)
                }
            }
        }
        .diguesAlert(item: $remove) { style in
            DiguesAlertModel(
                title: String(localized: "Delete Theme?"),
                message: nil,
                layout: .automatic,
                actions: [
                    .cancel(),
                    DiguesAlertAction("Delete", style: .defaultDestructive) { appearance.settings.removeStyle(style) },
                ]
            )
        }
    }

    private func begin(_ kind: ThemeEditorRoute.Kind) {
        editor = ThemeEditorRoute(kind: kind, preset: preset, settings: appearance.settings)
    }

    private var accentStrip: some View {
        let key = appearance.settings.themeKey(preset)
        let selected = appearance.settings.accents[key]
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button {
                    begin(.edit)
                } label: {
                    Image(systemName: "paintpalette.fill")
                        .foregroundStyle(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center))
                        .font(.title)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Custom Color")
                ForEach([nil] + AccentChoice.all.map(Optional.some), id: \.?.id) { choice in
                    let hex = choice?.hex(isDark: preset.isDark)
                    let ink = hex.map { Color(hex: $0) } ?? preset.theme.accent
                    Button {
                        appearance.settings.accents[key] = hex
                    } label: {
                        Circle()
                            .fill(ink)
                            .padding(2)
                            .overlay {
                                if hex == selected {
                                    Image(systemName: "ellipsis").foregroundStyle(.white)
                                } else {
                                    Circle().fill(ink.mix(with: .white, by: 0.65)).padding(12)
                                }
                            }
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(choice.map { String(localized: $0.name) } ?? String(localized: "Theme Color"))
                    .accessibilityAddTraits(hex == selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .buttonStyle(.plain)
        }
        .scrollIndicators(.hidden)
    }
}

struct ThemeEditorRoute: Identifiable {
    enum Kind { case edit, create }
    let id = UUID()
    let kind: Kind
    let preset: DiguesThemePreset
    let settings: AppearanceSettings
    var paint: ThemePaint { ThemePaint(settings, preset: preset) }
}

struct ChatThemeStrip: View {
    let selected: String
    @State private var scrollID: String?
    @State private var visibleIDs: [String] = []

    init(selected: String) {
        self.selected = selected
        _scrollID = State(initialValue: selected)
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) { ChatThemeTiles(fixedWidth: true) }
                .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $scrollID, anchor: .center)
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.90) { visibleIDs = $0 }
        .onChange(of: selected) { _, id in if !visibleIDs.contains(id) { scrollID = id } }
        .padding(.top, 16)
        .padding(.bottom, 8)
    }
}

private struct ChatThemeTiles: View {
    var fixedWidth = false
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ForEach(ChatThemeChoice.builtIns) { style in
            tile(id: style.id, name: String(localized: style.name), emoji: style.emoji).id(style.id)
        }
        ForEach(appearance.settings.savedStyles ?? []) { style in
            tile(id: style.id, name: style.name, emoji: "🎨").id(style.id)
        }
    }

    private func tile(id: String, name: String, emoji: String) -> some View {
        var settings = appearance.settings
        settings.selectStyle(id)
        let preset = settings.preset(isDark: colorScheme == .dark)
        let palette = settings.theme(preset, photo: appearance.photo(named:))
        let selected = id == appearance.settings.currentStyleID
        let size = DiguesMetrics.Appearance.themeThumbnailSize
        return Button {
            appearance.settings.selectStyle(id)
        } label: {
            WallpaperThumbnail(emoji: emoji)
                .environment(\.diguesTheme, palette)
                .aspectRatio(fixedWidth ? size.width / size.height : 0.72, contentMode: .fit)
                .frame(width: fixedWidth ? size.width : nil)
                .overlay {
                    RoundedRectangle(cornerRadius: DiguesMetrics.Appearance.thumbnailRadius)
                        .strokeBorder(theme.accent, lineWidth: 2)
                        .opacity(selected ? 1 : 0)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct BaseThemePicker: View {
    let presets: [DiguesThemePreset]
    let selected: DiguesThemePreset
    let onSelect: (DiguesThemePreset) -> Void
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 16) {
            ForEach(presets) { preset in
                Button {
                    onSelect(preset)
                } label: {
                    VStack(spacing: 8) {
                        WallpaperThumbnail()
                            .environment(\.diguesTheme, appearance.theme(preset))
                            .aspectRatio(1.55, contentMode: .fit)
                            .overlay {
                                RoundedRectangle(cornerRadius: DiguesMetrics.Appearance.thumbnailRadius)
                                    .strokeBorder(theme.accent, lineWidth: 2)
                                    .opacity(selected == preset ? 1 : 0)
                            }
                        Text(preset.displayName)
                            .font(DiguesTypography.listSectionHeader)
                            .foregroundStyle(theme.list.primaryText)
                    }
                    .frame(maxWidth: 98)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.displayName)
                .accessibilityAddTraits(selected == preset ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
