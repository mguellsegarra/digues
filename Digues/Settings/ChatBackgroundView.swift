import PhotosUI
import SwiftUI

/// Settings → Appearance → Chat Wallpaper: choose the wallpaper of the theme on screen. Light and dark
/// themes keep their own choice. Tapping a tile opens a preview to adjust it before applying.
/// With `chat` set it styles that one conversation instead: its accent and one wallpaper for both appearances.
struct ChatBackgroundView: View {
    var chat: String?
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private struct Draft: Identifiable {
        let id = UUID()
        let background: ChatBackground
        let preset: DiguesThemePreset
        let styleID: String
    }

    @State private var previewing: Draft?
    @State private var photoItem: PhotosPickerItem?
    @State private var photoError: String?
    @State private var imported: String?
    @State private var editing = false
    @State private var marked: Set<ChatBackground> = []
    @State private var confirmingReset = false

    private var preset: DiguesThemePreset { appearance.settings.preset(isDark: colorScheme == .dark) }

    var body: some View {
        let gallery = Self.gallery(appearance.settings, preset, chat: chat)
        return List {
            if let chat { accentSection(chat: chat) }
            Section {
                // Open the preview on a starting point; its colour wells do the rest.
                Button {
                    preview(Self.solids(preset)[0])
                } label: {
                    Text("Set a Color").font(DiguesTypography.listRowTitle).foregroundStyle(theme.accent)
                }
                PhotosPicker("Choose from Photos", selection: $photoItem, matching: .images)
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.accent)
            } footer: {
                Text(
                    chat == nil
                        ? "To change just one chat, open its profile and tap Wallpaper"
                        : "This wallpaper applies only to this chat on this device"
                )
                .font(DiguesTypography.listSectionFooter)
            }
            gallerySection(gallery)
            resetSection(hasCustom: !gallery.custom.isEmpty || !appearance.settings.savedWallpapers(preset, chat: chat).isEmpty)
        }
        .appearanceList(topInset: 30)
        .navigationTitle("Chat Wallpaper")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if editing || !gallery.custom.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(DiguesMotion.standardSpring) { setEditing(!editing) }
                    } label: {
                        Text(editing ? "Done" : "Edit")
                    }
                }
            }
        }
        .safeAreaBar(edge: .bottom) {
            if editing {
                Button("Delete", role: .destructive) {
                    // Read before the settings are borrowed for writing.
                    let preset = preset
                    withAnimation(DiguesMotion.themeSwitch) {
                        Self.remove(marked, from: &appearance.settings, preset, chat: chat)
                        setEditing(false)
                    }
                }
                .buttonStyle(.glass)
                .controlSize(.extraLarge)
                .disabled(marked.isDisjoint(with: gallery.custom))
                .padding(.bottom, 8)
            }
        }
        // A change of appearance or style shows another gallery: the marks and the question belong to the old one.
        .onChange(of: appearance.settings.themeKey(preset)) {
            setEditing(false)
            confirmingReset = false
        }
        .diguesAlert(
            "Reset Wallpaper?",
            message: "The custom wallpapers saved here will be removed.",
            isPresented: $confirmingReset
        ) {
            [
                .cancel(),
                DiguesAlertAction("Reset", style: .defaultDestructive) { reset() },
            ]
        }
        .sheet(item: $previewing, onDismiss: discardDraft) { draft in
            ChatBackgroundPreview(preset: draft.preset, chat: chat, draft: draft.background) { applied in
                if chat != nil || appearance.settings.currentStyleID == draft.styleID {
                    try await appearance.persistPhoto(in: applied)
                    try Task.checkCancellation()
                    guard previewing?.id == draft.id else { return }
                    Self.apply(applied, to: &appearance.settings, draft.preset, chat: chat)
                }
                previewing = nil
            }
        }
        // A newer pick, or leaving the screen, cancels the load in flight.
        .task(id: photoItem) {
            guard let item = photoItem else { return }
            let sourcePreset = preset
            let sourceStyle = appearance.settings.currentStyleID
            defer { if photoItem == item { photoItem = nil } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
                try Task.checkCancellation()
                let file = try await appearance.importPhoto(data)
                guard !Task.isCancelled, photoItem == item, previewing == nil, sourcePreset == preset,
                    sourceStyle == appearance.settings.currentStyleID
                else {
                    appearance.discardPhotos([file])
                    return
                }
                imported = file
                preview(.photo(file: file, blurred: false, dimmed: sourcePreset.isDark))
            } catch {
                guard !Task.isCancelled, photoItem == item else { return }
                photoError = error.localizedDescription
            }
        }
        .onDisappear { if previewing == nil { discardDraft() } }
        .alert("Couldn't Open Photo", isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })) {
            Button("OK") {}
        } message: {
            Text(photoError ?? "")
        }
    }

    private func discardDraft() {
        guard let imported else { return }
        appearance.discardPhotos([imported])
        self.imported = nil
    }

    private func preview(_ background: ChatBackground) {
        photoItem = nil
        previewing = Draft(background: background, preset: preset, styleID: appearance.settings.currentStyleID)
    }

    private func gallerySection(_ gallery: Gallery) -> some View {
        let spacing = DiguesMetrics.Appearance.gallerySpacing
        return Section {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: 3), spacing: spacing
            ) {
                ForEach(gallery.tiles, id: \.self) { background in
                    let removable = gallery.custom.contains(background)
                    let isSelected = editing ? marked.contains(background) : background == gallery.selected
                    Button {
                        if editing {
                            marked.formSymmetricDifference([background])
                        } else {
                            preview(background)
                        }
                    } label: {
                        WallpaperTile(
                            wallpaper: appearance.previewTheme(preset, chat: chat, background: background).wallpaper,
                            isSelected: !editing && isSelected, isMarked: editing && removable ? isSelected : nil)
                    }
                    .buttonStyle(.plain)
                    .disabled(editing && !removable)
                    .opacity(editing && !removable ? 0.4 : 1)
                    .accessibilityLabel(Self.label(for: background))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        }
    }

    private func resetSection(hasCustom: Bool) -> some View {
        let isDefault = !hasCustom && appearance.settings.background(preset, chat: chat) == nil
        return Section {
            Button {
                if hasCustom { confirmingReset = true } else { reset() }
            } label: {
                Text("Reset to Default")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(isDefault ? theme.list.secondaryText : theme.accent)
            }
            .disabled(isDefault)
        }
    }

    private func setEditing(_ on: Bool) {
        editing = on
        marked = []
    }

    private func reset() {
        let preset = preset
        withAnimation(DiguesMotion.themeSwitch) {
            Self.reset(&appearance.settings, preset, chat: chat)
            setEditing(false)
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
            Text("Color").diguesSectionHeaderStyle()
        }
    }

    /// `custom` are the tiles Edit can remove: this theme's or chat's own, never a built-in or an inherited one.
    typealias Gallery = (tiles: [ChatBackground], selected: ChatBackground, custom: [ChatBackground])

    /// The wallpapers on offer and the one in use. Custom ones lead the gallery, so they can be picked again.
    static func gallery(_ settings: AppearanceSettings, _ preset: DiguesThemePreset, chat: String?) -> Gallery {
        let (own, presets) = builtIns(settings, preset, chat: chat)
        let stored = settings.background(preset, chat: chat)
        // A chat without its own follows the theme's, which may be a photo (only the stored value says which).
        let selected = stored ?? settings.background(preset, chat: nil) ?? own

        var custom = settings.savedWallpapers(preset, chat: chat)
        // One applied before the gallery existed isn't saved yet.
        if let stored, !custom.contains(stored) { custom.insert(stored, at: 0) }
        custom.removeAll { $0 == own || presets.contains($0) }
        let tiles = custom + presets
        return (tiles.contains(selected) ? tiles : [selected] + tiles, selected, custom)
    }

    /// Applies `background` and keeps it, and the custom one it replaces, in the gallery.
    static func apply(
        _ background: ChatBackground, to settings: inout AppearanceSettings, _ preset: DiguesThemePreset, chat: String?
    ) {
        let (own, presets) = builtIns(settings, preset, chat: chat)
        var saved = settings.savedWallpapers(preset, chat: chat)
        for wallpaper in [settings.background(preset, chat: chat), background].compactMap(\.self)
        where wallpaper != own && !presets.contains(wallpaper) && !saved.contains(wallpaper) {
            saved.insert(wallpaper, at: 0)
        }
        settings.setSavedWallpapers(saved, preset, chat: chat)
        settings.setBackground(background, preset, chat: chat)
    }

    static func remove(
        _ wallpapers: Set<ChatBackground>, from settings: inout AppearanceSettings, _ preset: DiguesThemePreset,
        chat: String?
    ) {
        let kept = settings.savedWallpapers(preset, chat: chat).filter { !wallpapers.contains($0) }
        settings.setSavedWallpapers(kept, preset, chat: chat)
        if let used = settings.background(preset, chat: chat), wallpapers.contains(used) {
            settings.setBackground(nil, preset, chat: chat)
        }
    }

    static func reset(_ settings: inout AppearanceSettings, _ preset: DiguesThemePreset, chat: String?) {
        settings.setSavedWallpapers([], preset, chat: chat)
        settings.setBackground(nil, preset, chat: chat)
    }

    /// The theme's own wallpaper and the presets every gallery offers.
    private static func builtIns(
        _ settings: AppearanceSettings, _ preset: DiguesThemePreset, chat: String?
    ) -> (own: ChatBackground, presets: [ChatBackground]) {
        // The theme's own wallpaper with the accent applied, ignoring any custom background.
        var plain = settings
        plain.setBackground(nil, preset, chat: chat)
        plain.setBackground(nil, preset, chat: nil)
        let own = ChatBackground(plain.theme(preset, chat: chat).wallpaper)

        let palettes = preset.isDark ? Array(darkGradients.suffix(8)) : lightGradients
        let patterns = WallpaperPattern.available.enumerated().compactMap { index, id -> ChatBackground? in
            if case .pattern(let current, _, _) = own, current == id { return nil }
            return .pattern(id: id, colors: palettes[index % palettes.count], intensity: preset.isDark ? -0.50 : 0.50)
        }
        let gradients = (preset.isDark ? darkGradients : lightGradients).map { ChatBackground.gradient(colors: $0) }
        let photos = ChatBackground.Scenery.allCases.map { ChatBackground.scenery($0, blurred: false, dimmed: preset.isDark) }
        return (own, [own] + (patterns + photos + gradients + solids(preset)).filter { $0 != own })
    }

    private static func solids(_ preset: DiguesThemePreset) -> [ChatBackground] {
        (preset.isDark ? darkSolids : lightSolids).map { .solid($0) }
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
        case .pattern(let id, _, _): WallpaperPattern.label(for: id)
        case .gradient: String(localized: "Gradient")
        case .solid: String(localized: "Solid Color")
        case .photo: String(localized: "Photo")
        case .scenery(let scene, _, _): String(localized: scene.name)
        }
    }
}

extension ChatBackground: Identifiable {
    var id: Self { self }
}

/// A wallpaper alone, with the same pattern scale as the preview.
private struct WallpaperTile: View {
    let wallpaper: DiguesTheme.WallpaperPalette
    let isSelected: Bool
    /// Non-nil while editing, on the tiles that can be removed.
    let isMarked: Bool?

    var body: some View {
        // Concentric with the card around the grid.
        let shape = RoundedRectangle(
            cornerRadius: DiguesMetrics.List.insetGroupedCardRadius - DiguesMetrics.Appearance.gallerySpacing,
            style: .continuous)
        Color.clear
            .aspectRatio(DiguesMetrics.Appearance.galleryTileAspect, contentMode: .fit)
            .overlay { ChatWallpaperView(wallpaper: wallpaper) }
            .overlay {
                if isSelected {
                    // The disc keeps the white mark readable on pale wallpapers.
                    Image(systemName: "checkmark")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.35), in: Circle())
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let isMarked {
                    Image(systemName: isMarked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 24))
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.35), in: Circle())
                        .padding(8)
                }
            }
            .clipShape(shape)
            // Keeps a white or black tile visible on a card of the same colour.
            .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
            .contentShape(shape)
    }
}

/// Full preview of one background with sample messages and its controls. Nothing changes until Apply.
struct ChatBackgroundPreview: View {
    let preset: DiguesThemePreset
    let chat: String?
    @State private var draft: ChatBackground
    let onFinish: (ChatBackground) async throws -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var applying = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppearanceStore.self) private var appearance

    init(
        preset: DiguesThemePreset, chat: String?, draft: ChatBackground, onFinish: @escaping (ChatBackground) async throws -> Void
    ) {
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
                .navigationTitle("Wallpaper Preview")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if dynamicTypeSize > .large {
                            Button("Cancel", systemImage: "xmark") { dismiss() }
                        } else {
                            Button("Cancel") { dismiss() }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if dynamicTypeSize > .large {
                            Button("Apply", systemImage: "checkmark") { applying = true }
                        } else {
                            Button("Apply") { applying = true }.fontWeight(.semibold)
                        }
                    }
                }
        }
        .environment(\.diguesTheme, theme)
        .tint(theme.accent)
        .disabled(applying)
        .interactiveDismissDisabled(applying)
        .task(id: applying) {
            guard applying else { return }
            do { try await onFinish(draft) } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
                applying = false
            }
        }
        .alert("Couldn't Save Wallpaper", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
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
                let slider = Slider(
                    value: Binding {
                        intensity
                    } set: {
                        draft = .pattern(id: id, colors: colors, intensity: $0)
                    },
                    in: -1...1
                )
                .accessibilityLabel("Intensity")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Text("Intensity").fixedSize()
                        slider.frame(minWidth: 160)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Intensity")
                        slider
                    }
                }
            case .gradient(let colors):
                colorSlots(colors) { draft = .gradient(colors: $0) }
            case .solid(let hex):
                colorSlots([hex], adjustable: false) { draft = .solid($0[0]) }
            case .photo(let file, let blurred, let dimmed):
                photoControls(blurred: blurred, dimmed: dimmed) { .photo(file: file, blurred: $0, dimmed: $1) }
            case .scenery(let scene, let blurred, let dimmed):
                photoControls(blurred: blurred, dimmed: dimmed) { .scenery(scene, blurred: $0, dimmed: $1) }
            }
        }
        .font(DiguesTypography.listRowTitle)
        .tint(theme.accent)
        .padding(16)
        .diguesGlassCard(cornerRadius: DiguesMetrics.Appearance.controlsRadius)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    @ViewBuilder private func photoControls(
        blurred: Bool, dimmed: Bool, background: @escaping (Bool, Bool) -> ChatBackground
    ) -> some View {
        Toggle("Blur", isOn: Binding(get: { blurred }, set: { draft = background($0, dimmed) }))
        Toggle("Dim", isOn: Binding(get: { dimmed }, set: { draft = background(blurred, $0) }))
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
        let title = Text(colors.count == 1 ? "Color" : "Colors")
        let slots = Group {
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
        // Four colours don't fit beside the title on narrow screens or at large text sizes.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title.fixedSize()
                Spacer(minLength: 0)
                slots
            }
            VStack(alignment: .leading, spacing: 12) {
                title
                HStack(spacing: 12) { slots }
            }
        }
        .labelStyle(.iconOnly)
        .imageScale(.large)
    }
}
