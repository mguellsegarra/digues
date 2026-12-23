import PhotosUI
import SwiftUI

struct NewDesignAppearanceView: View {
    let profile: SettingsProfile
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme

    private var config: NewDesignAppearance {
        appearance.settings.resolvedNewDesign
    }

    private var activeFlavour: NewDesignThemeFlavour {
        config.resolvedFlavour(systemIsDark: colorScheme == .dark)
    }

    var body: some View {
        let messages = MessageAppearanceStore.shared
        List {
            Section {
                AppearancePreviewCard(author: profile.name)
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
            }

            Section {
                NewDesignFamilyGrid(
                    selectedFamily: config.family,
                    mode: config.mode,
                    systemIsDark: colorScheme == .dark,
                    activeAccent: theme.accent
                ) { family in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesign {
                            $0.family = family
                            $0.accentHex = nil
                            $0.wallpaperId = nil
                        }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("Theme")
            }

            Section {
                NewDesignAccentRow(
                    options: config.family.accentOptions,
                    selectedHex: config.accentHex ?? activeFlavour.palette.defaultAccent,
                    ringColor: theme.list.primaryText
                ) { hex in
                    let defaultHex = activeFlavour.palette.defaultAccent
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesign { $0.accentHex = hex == defaultHex ? nil : hex }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Accent Color")
            }

            Section {
                NewDesignWallpaperStrip(
                    selectedId: config.wallpaperId ?? config.family.defaultWallpaperId,
                    selectedPhoto: nil,
                    flavour: activeFlavour,
                    accentRGB: config.accentHex,
                    selectionBorder: theme.accent
                ) { presetId in
                    let defaultId = config.family.defaultWallpaperId
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesign { $0.wallpaperId = presetId == defaultId ? nil : presetId }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))

                if config.isCustomized {
                    Button("Reset to Default", role: .destructive) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.updateNewDesign {
                                $0.accentHex = nil
                                $0.wallpaperId = nil
                            }
                        }
                        DiguesHaptics.tap()
                    }
                    .font(DiguesTypography.listRowTitle)
                }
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
    @State private var photoItem: PhotosPickerItem?
    @State private var photoTask: Task<Void, Never>?
    @State private var photoError: String?

    private var globalConfig: NewDesignAppearance {
        appearance.settings.resolvedNewDesign
    }

    private var chatOverride: NewDesignChatStyle {
        appearance.settings.newDesignChats?[chat] ?? NewDesignChatStyle()
    }

    private var effectiveFamily: NewDesignThemeFamily {
        chatOverride.family ?? globalConfig.family
    }

    private var activeFlavour: NewDesignThemeFlavour {
        NewDesignAppearance(family: effectiveFamily, mode: globalConfig.mode)
            .resolvedFlavour(systemIsDark: colorScheme == .dark)
    }

    private var effectiveAccent: UInt32? {
        chatOverride.accentHex ?? (chatOverride.family == nil ? globalConfig.accentHex : nil)
    }

    private var selectedWallpaperId: String? {
        switch chatOverride.wallpaper {
        case nil:
            chatOverride.family == nil
                ? (globalConfig.wallpaperId ?? effectiveFamily.defaultWallpaperId) : effectiveFamily.defaultWallpaperId
        case .plain:
            NewDesignWallpaperCatalog.noneId
        case .preset(let id):
            id
        case .photo:
            nil
        }
    }

    private var activePhoto: (file: String, blurred: Bool, dimmed: Bool)? {
        if case .photo(let file, let blurred, let dimmed) = chatOverride.wallpaper {
            return (file, blurred, dimmed)
        }
        return nil
    }

    var body: some View {
        List {
            Section {
                AppearancePreviewCard()
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }

            Section {
                NewDesignFamilyGrid(
                    selectedFamily: effectiveFamily,
                    mode: globalConfig.mode,
                    systemIsDark: colorScheme == .dark,
                    activeAccent: theme.accent
                ) { family in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesignChat(chat) {
                            $0.family = family == globalConfig.family ? nil : family
                            $0.accentHex = nil
                            if case .photo = $0.wallpaper { return }
                            $0.wallpaper = nil
                        }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text("Theme")
            }

            Section {
                NewDesignAccentRow(
                    options: effectiveFamily.accentOptions,
                    selectedHex: effectiveAccent ?? activeFlavour.palette.defaultAccent,
                    ringColor: theme.list.primaryText
                ) { hex in
                    let inherited = chatOverride.family == nil ? globalConfig.accentHex : nil
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesignChat(chat) {
                            $0.accentHex = (hex == (inherited ?? activeFlavour.palette.defaultAccent)) ? nil : hex
                        }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Accent Color")
            }

            Section {
                NewDesignWallpaperStrip(
                    selectedId: selectedWallpaperId,
                    selectedPhoto: activePhoto.flatMap { appearance.photo(named: $0.file) },
                    flavour: activeFlavour,
                    accentRGB: effectiveAccent,
                    selectionBorder: theme.accent
                ) { presetId in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesignChat(chat) {
                            if presetId == NewDesignWallpaperCatalog.noneId {
                                $0.wallpaper = .plain
                            } else {
                                $0.wallpaper = .preset(presetId)
                            }
                        }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))

                PhotosPicker("Choose from Photos", selection: $photoItem, matching: .images)
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.accent)

                if let activePhoto {
                    Toggle(
                        "Blur",
                        isOn: Binding(
                            get: { activePhoto.blurred },
                            set: { blurred in
                                appearance.updateNewDesignChat(chat) {
                                    $0.wallpaper = .photo(file: activePhoto.file, blurred: blurred, dimmed: activePhoto.dimmed)
                                }
                            }
                        )
                    )
                    .tint(theme.list.switchOn)

                    Toggle(
                        "Dim",
                        isOn: Binding(
                            get: { activePhoto.dimmed },
                            set: { dimmed in
                                appearance.updateNewDesignChat(chat) {
                                    $0.wallpaper = .photo(file: activePhoto.file, blurred: activePhoto.blurred, dimmed: dimmed)
                                }
                            }
                        )
                    )
                    .tint(theme.list.switchOn)
                }
            } header: {
                Text("Chat Wallpaper")
            }

            if appearance.settings.newDesignChats?[chat] != nil {
                Section {
                    Button("Reset to Default", role: .destructive) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.updateNewDesignChat(chat) {
                                $0.family = nil
                                $0.accentHex = nil
                                $0.wallpaper = nil
                            }
                        }
                        DiguesHaptics.tap()
                    }
                    .font(DiguesTypography.listRowTitle)
                }
            }
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Chat Theme")
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            photoTask?.cancel()
            photoTask = Task { await importChatPhoto(item) }
        }
        .onDisappear {
            photoTask?.cancel()
            photoTask = nil
        }
        .alert(
            "Chat Theme",
            isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
        ) {
            Button("OK", role: .cancel) { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
    }

    private func importChatPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let file = try await appearance.importPhoto(data)
            let choice = ChatBackground.photo(file: file, blurred: false, dimmed: false)
            do {
                try await appearance.persistPhoto(in: choice)
            } catch {
                appearance.discardPhotos([file])
                throw error
            }
            guard !Task.isCancelled else {
                appearance.discardPhotos([file])
                return
            }
            let blurred = activePhoto?.blurred ?? false
            let dimmed = activePhoto?.dimmed ?? false
            appearance.updateNewDesignChat(chat) {
                $0.wallpaper = .photo(file: file, blurred: blurred, dimmed: dimmed)
            }
            DiguesHaptics.tap()
        } catch is CancellationError {
            // Cancelled when leaving the screen or replacing the pick.
        } catch {
            photoError = error.localizedDescription
        }
    }
}

private struct NewDesignFamilyGrid: View {
    let selectedFamily: NewDesignThemeFamily
    let mode: NewDesignMode
    let systemIsDark: Bool
    let activeAccent: Color
    let onSelect: (NewDesignThemeFamily) -> Void

    private static let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        LazyVGrid(columns: Self.columns, spacing: 12) {
            ForEach(NewDesignThemeFamily.allCases) { family in
                let flavour = NewDesignAppearance(family: family, mode: mode).resolvedFlavour(systemIsDark: systemIsDark)
                let p = flavour.palette
                let isSelected = family == selectedFamily
                Button {
                    onSelect(family)
                } label: {
                    VStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(hex: p.canvas))
                            VStack(spacing: 6) {
                                Capsule()
                                    .fill(Color(hex: p.incomingBubble))
                                    .frame(width: 44, height: 12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Capsule()
                                    .fill(Color(hex: p.defaultAccent))
                                    .frame(width: 44, height: 12)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            .padding(8)
                        }
                        .frame(height: 56)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isSelected ? activeAccent : Color(hex: p.border),
                                    lineWidth: isSelected ? 2.5 : 1)
                        }
                        Text(family.localizedName)
                            .font(DiguesTypography.contactSubtitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(family.localizedName)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
    }
}

private struct NewDesignAccentRow: View {
    let options: [NewDesignAccentOption]
    let selectedHex: UInt32
    let ringColor: Color
    let onSelect: (UInt32) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(options, id: \.rgb) { option in
                        let isSelected = option.rgb == selectedHex
                        Button {
                            onSelect(option.rgb)
                        } label: {
                            Circle()
                                .fill(Color(hex: option.rgb))
                                .frame(width: 30, height: 30)
                                .padding(4)
                                .overlay {
                                    if isSelected {
                                        Circle().strokeBorder(ringColor, lineWidth: 2)
                                    }
                                }
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(option.name))
                        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    }
                }
            }
            .scrollIndicators(.hidden)

            Divider()
                .frame(height: 24)

            ColorPicker(
                "Custom Color",
                selection: Binding(
                    get: { Color(hex: selectedHex) },
                    set: { onSelect($0.rgbHex) }
                ),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: 44, height: 44)
        }
    }
}

private struct NewDesignWallpaperStrip: View {
    let selectedId: String?
    let selectedPhoto: WallpaperImage?
    let flavour: NewDesignThemeFlavour
    let accentRGB: UInt32?
    let selectionBorder: Color
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                if let selectedPhoto {
                    VStack(spacing: 6) {
                        Image(uiImage: selectedPhoto)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(selectionBorder, lineWidth: 2.5)
                            }
                        Text("Photo")
                            .font(DiguesTypography.contactSubtitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }

                ForEach(NewDesignWallpaperCatalog.all) { preset in
                    let isSelected = selectedId == preset.id
                    let palette = NewDesignWallpaperCatalog.palette(for: preset, flavour: flavour, accentRGB: accentRGB)
                    Button {
                        onSelect(preset.id)
                    } label: {
                        VStack(spacing: 6) {
                            ChatWallpaperView(wallpaper: palette)
                                .frame(width: 64, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? selectionBorder : Color.secondary.opacity(0.25),
                                            lineWidth: isSelected ? 2.5 : 1)
                                }
                            Text(preset.name)
                                .font(DiguesTypography.contactSubtitle)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(width: 64)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(preset.name))
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
}
