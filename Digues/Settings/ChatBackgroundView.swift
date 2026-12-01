import PhotosUI
import SwiftUI

/// Settings → Appearance → Chat Background: choose the background of the theme on screen. Light and dark
/// themes keep their own choice. Tapping a tile opens a preview to adjust it before applying.
/// With `chat` set it styles that one conversation instead: its accent and one background for both appearances.
struct ChatBackgroundView: View {
    var chat: String?
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var previewing: ChatBackground?
    @State private var photoItem: PhotosPickerItem?

    private var preset: DiguesThemePreset { appearance.settings.preset(isDark: colorScheme == .dark) }

    private var current: ChatBackground {
        appearance.settings.background(preset, chat: chat) ?? ChatBackground(defaultWallpaper)
    }

    /// The theme's own wallpaper with the accent applied, ignoring any custom background.
    private var defaultWallpaper: DiguesTheme.WallpaperPalette {
        var settings = appearance.settings
        settings.setBackground(nil, preset, chat: chat)
        return settings.theme(preset, chat: chat).wallpaper
    }

    var body: some View {
        List {
            if let chat { accentSection(chat: chat) }
            Section {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    SettingsRow(title: "Choose from Photos", icon: "photo.on.rectangle", color: .blue)
                }
                // Open the preview on a starting point; its colour wells do the rest.
                Button {
                    previewing = solids[0]
                } label: {
                    SettingsRow(title: "Set a Color", icon: "paintpalette.fill", color: .orange)
                }
                Button {
                    previewing = gradients[0]
                } label: {
                    SettingsRow(title: "Set a Gradient", icon: "circle.lefthalf.filled", color: .purple)
                }
                let isDefault = appearance.settings.background(preset, chat: chat) == nil
                Button {
                    withAnimation(DiguesMotion.themeSwitch) { appearance.settings.setBackground(nil, preset, chat: chat) }
                } label: {
                    Text("Reset to Default")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(isDefault ? theme.list.secondaryText : theme.list.destructive)
                }
                .disabled(isDefault)
            } header: {
                Text(chat == nil ? "\(preset.displayName) Theme" : "This Chat")
            }
            gallery("Patterns", patterns)
            gallery("Gradients", gradients)
            gallery("Solid Colors", solids)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Chat Background")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $previewing) { background in
            ChatBackgroundPreview(preset: preset, chat: chat, draft: background) { applied in
                if let applied {
                    withAnimation(DiguesMotion.themeSwitch) { appearance.settings.setBackground(applied, preset, chat: chat) }
                }
                previewing = nil
                appearance.pruneFiles()  // a photo picked and then cancelled
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                    let file = appearance.importPhoto(data)
                else { return }
                previewing = .photo(file: file, blurred: false, dimmed: preset.isDark)
            }
        }
    }

    private func gallery(_ title: LocalizedStringKey, _ tiles: [ChatBackground]) -> some View {
        Section {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: DiguesMetrics.Appearance.gallerySpacing),
                    count: 3),
                spacing: DiguesMetrics.Appearance.gallerySpacing
            ) {
                ForEach(tiles, id: \.self) { background in
                    Button {
                        previewing = background
                    } label: {
                        WallpaperThumbnail()
                            .aspectRatio(DiguesMetrics.Appearance.galleryTileAspect, contentMode: .fit)
                            .environment(\.diguesTheme, appearance.previewTheme(preset, chat: chat, background: background))
                            .selectionRing(background == current, color: theme.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.label(for: background))
                    .accessibilityAddTraits(background == current ? .isSelected : [])
                }
            }
            .padding(.vertical, 12)
        } header: {
            Text(title)
        }
    }

    /// The conversation's accent: its circle wins over the global accent ("Default" follows it).
    private func accentSection(chat: String) -> some View {
        let selected = appearance.settings.chats[chat]?.accent
        let choices: [AccentChoice?] = [nil] + AccentChoice.all
        return Section {
            HStack(spacing: 0) {
                ForEach(choices, id: \.?.id) { choice in
                    let color = choice.map { Color(hex: $0.hex(isDark: preset.isDark)) } ?? appearance.theme(preset).accent
                    Button {
                        withAnimation(DiguesMotion.themeSwitch) { appearance.settings.setChatAccent(choice?.id, chat: chat) }
                    } label: {
                        AccentCircle(color: color, isSelected: choice?.id == selected)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.map { String(localized: $0.name) } ?? String(localized: "Default"))
                    .accessibilityAddTraits(choice?.id == selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 12)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        } header: {
            Text("Color")
        }
    }

    /// Every pattern over this theme's own gradient.
    private var patterns: [ChatBackground] {
        var colors = preset.isDark ? Self.darkGradients[0] : Self.lightGradients[0]
        var intensity = preset.isDark ? -0.35 : 0.5
        if case .pattern(_, let own, let ownIntensity) = ChatBackground(defaultWallpaper) {
            colors = own
            intensity = ownIntensity
        }
        return WallpaperPattern.available.map { .pattern(id: $0, colors: colors, intensity: intensity) }
    }

    private var gradients: [ChatBackground] {
        (preset.isDark ? Self.darkGradients : Self.lightGradients).map { .gradient(colors: $0) }
    }

    private var solids: [ChatBackground] {
        (preset.isDark ? Self.darkSolids : Self.lightSolids).map { .solid($0) }
    }

    private static let lightGradients: [[UInt32]] = [
        [0xDBDDBB, 0x6BA587, 0xD5D88D, 0x88B884],
        [0xFFE6C9, 0xF7B5A5, 0xFFD8A8, 0xE8A0BF],
        [0xC6E2FF, 0xA3C9F9, 0xD8D2FF, 0x9DB8F0],
        [0xF3D9FA, 0xD3B8F5, 0xFBE2F0, 0xC1A5E8],
        [0xE3F4D7, 0xB8E0C8, 0xF6EFC4, 0xA9D6BF],
        [0xD4EDE5, 0xA8D0D5, 0xEDE6C9, 0xBEDDCB],
        [0xF5D6BF, 0xE9BBB2, 0xF6E7CE, 0xE5C9A9],
        [0xD4E2B6, 0xB8CDC4, 0xF4E9C8, 0xCBDAB2],
        [0xE4D9F3, 0xCFCCEA, 0xF0DDD6, 0xD9CCE9],
        [0xF4E9AC, 0xE2E6B8, 0xFAE7BB, 0xD5DCB2],
        [0xE2EAF2, 0xBFD8E3, 0xEDE8DF, 0xCFDBEE],
        [0xF5E2D7, 0xE8C6CA, 0xF4DFDE, 0xD7C4D3],
        [0xF4EBDD, 0xE5D6BC, 0xECE0CA, 0xD9CBBC],
    ]
    private static let darkGradients: [[UInt32]] = [
        [0x954A86, 0x7A5EEF, 0xD67CFF, 0xF38B58],
        [0x542B4E, 0x2B1929, 0x3E213A, 0x241522],
        [0x1D3557, 0x457B9D, 0x2A9D8F, 0x264653],
        [0x3C096C, 0x5A189A, 0x9D4EDD, 0x240046],
        [0x7F5539, 0x9C6644, 0xB08968, 0x582F0E],
        [0x8893EC, 0x866DA4, 0x5CA7BC, 0xA19BC6],
        [0xCF895E, 0xB86564, 0xD6A271, 0x996C75],
        [0x3A9CA8, 0x5988B0, 0x6DB5A6, 0x427A99],
        [0x8A9AAB, 0x849195, 0x9D9DAF, 0x718A98],
        [0xB66F60, 0xBC935C, 0xAF7157, 0x955877],
        [0x78986A, 0x8AAB94, 0x919B60, 0x597F74],
        [0x68AF9D, 0x8388CA, 0xA678BB, 0x6496C0],
        [0xA46880, 0xC28B93, 0xAB657C, 0x865677],
    ]
    private static let lightSolids: [UInt32] = [
        0xFFFFFF, 0xF2EFE9, 0xDCEBDD, 0xD6E6F5, 0xF5DDE6, 0xE8E0F5, 0xF7EBC9,
        0xF8F6EF, 0xEAE2D4, 0xD9EBE6, 0xDBE8F1, 0xF0DADC, 0xE5DDED,
    ]
    private static let darkSolids: [UInt32] = [
        0x000000, 0x1C1C1E, 0x1B2A1F, 0x14213D, 0x2A1626, 0x231B33, 0x2E2414,
        0x16191D, 0x121B30, 0x172921, 0x302321, 0x291E2C, 0x112A31,
    ]

    static func label(for background: ChatBackground) -> String {
        switch background {
        case .pattern(let id, _, _): String(localized: "Pattern \(id)")
        case .gradient: String(localized: "Gradient")
        case .solid: String(localized: "Solid Color")
        case .photo: String(localized: "Photo")
        }
    }
}

extension ChatBackground: Identifiable {
    var id: Self { self }
}

/// Full preview of one background with sample messages and its controls. Nothing changes until Apply.
struct ChatBackgroundPreview: View {
    let preset: DiguesThemePreset
    let chat: String?
    @State private var draft: ChatBackground
    /// The applied background, or nil on Cancel.
    let onFinish: (ChatBackground?) -> Void
    @Environment(AppearanceStore.self) private var appearance

    init(preset: DiguesThemePreset, chat: String?, draft: ChatBackground, onFinish: @escaping (ChatBackground?) -> Void) {
        self.preset = preset
        self.chat = chat
        _draft = State(initialValue: draft)
        self.onFinish = onFinish
    }

    var body: some View {
        let theme = appearance.previewTheme(preset, chat: chat, background: draft)

        return NavigationStack {
            AppearancePreviewCard()
                .frame(maxHeight: .infinity, alignment: .top)
                .safeAreaInset(edge: .bottom, spacing: 0) { controls(theme: theme) }
                .navigationTitle("Background Preview")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onFinish(nil) } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") { onFinish(draft) }.fontWeight(.semibold)
                    }
                }
        }
        .environment(\.diguesTheme, theme)
        .tint(theme.accent)
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private func controls(theme: DiguesTheme) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            switch draft {
            case .pattern(let id, let colors, let intensity):
                if WallpaperPattern.available.count > 1 {
                    patternChooser(selected: id, colors: colors, intensity: intensity)
                }
                colorSlots(colors) { draft = .pattern(id: id, colors: $0, intensity: intensity) }
                HStack(spacing: 12) {
                    Text("Intensity")
                    Slider(
                        value: Binding {
                            intensity
                        } set: {
                            draft = .pattern(id: id, colors: colors, intensity: $0)
                        },
                        in: -1...1)
                }
            case .gradient(let colors):
                colorSlots(colors) { draft = .gradient(colors: $0) }
            case .solid(let hex):
                colorSlots([hex], adjustable: false) { draft = .solid($0[0]) }
            case .photo(let file, let blurred, let dimmed):
                Toggle(
                    "Blur",
                    isOn: Binding {
                        blurred
                    } set: {
                        draft = .photo(file: file, blurred: $0, dimmed: dimmed)
                    })
                Toggle(
                    "Dim",
                    isOn: Binding {
                        dimmed
                    } set: {
                        draft = .photo(file: file, blurred: blurred, dimmed: $0)
                    })
            }
        }
        .font(DiguesTypography.listRowTitle)
        .tint(theme.accent)
        .padding(16)
        .diguesGlassCard(cornerRadius: DiguesMetrics.Appearance.controlsRadius)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func patternChooser(selected: String, colors: [UInt32], intensity: Double) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: DiguesMetrics.Appearance.gallerySpacing) {
                ForEach(WallpaperPattern.available, id: \.self) { id in
                    let background = ChatBackground.pattern(id: id, colors: colors, intensity: intensity)
                    Button {
                        draft = background
                    } label: {
                        WallpaperThumbnail()
                            .frame(width: 44, height: 64)
                            .environment(\.diguesTheme, appearance.previewTheme(preset, chat: chat, background: background))
                            .selectionRing(id == selected, color: appearanceAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ChatBackgroundView.label(for: background))
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private var appearanceAccent: Color { appearance.theme(preset, chat: chat).accent }

    /// One colour well per gradient colour, plus add / remove buttons (1–4 colours).
    private func colorSlots(
        _ colors: [UInt32], adjustable: Bool = true,
        set: @escaping ([UInt32]) -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Text(colors.count == 1 ? "Color" : "Colors")
            Spacer(minLength: 0)
            ForEach(colors.indices, id: \.self) { index in
                ColorPicker(
                    "Color \(index + 1)",
                    selection: Binding {
                        Color(hex: colors[index])
                    } set: { color in
                        var colors = colors
                        colors[index] = color.rgbHex
                        set(colors)
                    }, supportsOpacity: false
                )
                .labelsHidden()
                .frame(width: DiguesMetrics.Appearance.colorSlotSize, height: DiguesMetrics.Appearance.colorSlotSize)
            }
            if adjustable {
                Button("Remove Color", systemImage: "minus.circle.fill") { set(Array(colors.dropLast())) }
                    .disabled(colors.count <= 1)
                Button("Add Color", systemImage: "plus.circle.fill") { set(colors + [colors.last ?? 0xFFFFFF]) }
                    .disabled(colors.count >= 4)
            }
        }
        .labelStyle(.iconOnly)
        .imageScale(.large)
    }
}
