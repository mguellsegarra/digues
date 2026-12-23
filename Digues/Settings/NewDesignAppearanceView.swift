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

    private var activeAccentPair: NewDesignAccentPair {
        config.resolvedAccentPair()
    }

    private var effectiveWallpaperId: String {
        config.wallpaperId ?? NewDesignWallpaperCatalog.defaultWallpaperId(for: activeFlavour)
    }

    var body: some View {
        let messages = MessageAppearanceStore.shared
        List {
            Section {
                AppearancePreviewCard(author: profile.name)
                    .chatPreviewTheme()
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

                if config.mode != .light {
                    Toggle(
                        "Pure Black",
                        isOn: Binding(
                            get: { config.pureBlack },
                            set: { enabled in
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    appearance.updateNewDesign { $0.pureBlack = enabled }
                                }
                                DiguesHaptics.tap()
                            }
                        )
                    )
                    .font(DiguesTypography.listRowTitle)
                    .tint(theme.list.switchOn)
                }
            }

            Section {
                NewDesignFamilyGrid(
                    selectedFamily: config.family,
                    mode: config.mode,
                    pureBlack: config.pureBlack,
                    systemIsDark: colorScheme == .dark,
                    fixedWallpaperId: NewDesignWallpaperCatalog.isFixedPreset(config.wallpaperId) ? config.wallpaperId : nil,
                    activeAccent: theme.accent
                ) { family in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesign {
                            $0.family = family
                            $0.accentId = nil
                            $0.customAccentHex = nil
                            if !NewDesignWallpaperCatalog.isFixedPreset($0.wallpaperId) {
                                $0.wallpaperId = nil
                            }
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
                    selectedAccentId: config.customAccentHex == nil
                        ? (config.accentId ?? config.family.defaultAccentOption.id) : nil,
                    customHex: config.customAccentHex,
                    pickerSeedHex: activeAccentPair.deep,
                    ringColor: theme.list.primaryText,
                    onSelectOption: { option in
                        let defaultId = config.family.defaultAccentOption.id
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.updateNewDesign {
                                $0.accentId = option.id == defaultId ? nil : option.id
                                $0.customAccentHex = nil
                            }
                        }
                        DiguesHaptics.tap()
                    },
                    onCommitCustomHex: { hex in
                        appearance.updateNewDesign {
                            $0.accentId = nil
                            $0.customAccentHex = hex
                        }
                    }
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Accent Color")
            }

            Section {
                NewDesignWallpaperStrip(
                    selectedId: effectiveWallpaperId,
                    selectedPhoto: nil,
                    flavour: activeFlavour,
                    accentDeep: activeAccentPair.deep,
                    selectionBorder: theme.accent
                ) { presetId in
                    let defaultId = NewDesignWallpaperCatalog.defaultWallpaperId(for: activeFlavour)
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesign { $0.wallpaperId = presetId == defaultId ? nil : presetId }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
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

            if config.isCustomized {
                Section {
                    Button("Reset to Default", role: .destructive) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.updateNewDesign {
                                $0.accentId = nil
                                $0.customAccentHex = nil
                                $0.wallpaperId = nil
                            }
                        }
                        DiguesHaptics.tap()
                    }
                    .font(DiguesTypography.listRowTitle)
                }
            }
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
        NewDesignAppearance(family: effectiveFamily, mode: globalConfig.mode, pureBlack: globalConfig.pureBlack)
            .resolvedFlavour(systemIsDark: colorScheme == .dark)
    }

    private var effectiveAccentPair: NewDesignAccentPair {
        if let customHex = chatOverride.customAccentHex {
            return NewDesignThemeCatalog.derivedAccentPair(from: customHex)
        }
        if let accentId = chatOverride.accentId, let option = effectiveFamily.accentOption(id: accentId) {
            return option.pair
        }
        if chatOverride.family == nil {
            return globalConfig.resolvedAccentPair(for: effectiveFamily)
        }
        return effectiveFamily.defaultAccentPair
    }

    private var selectedAccentId: String? {
        if chatOverride.customAccentHex != nil { return nil }
        if let accentId = chatOverride.accentId { return accentId }
        if chatOverride.family == nil {
            if globalConfig.customAccentHex != nil { return nil }
            return globalConfig.accentId ?? effectiveFamily.defaultAccentOption.id
        }
        return effectiveFamily.defaultAccentOption.id
    }

    private var customAccentHex: UInt32? {
        if let hex = chatOverride.customAccentHex { return hex }
        if chatOverride.accentId == nil, chatOverride.family == nil {
            return globalConfig.customAccentHex
        }
        return nil
    }

    private var selectedWallpaperId: String? {
        switch chatOverride.wallpaper {
        case nil:
            if chatOverride.family == nil, let globalWallpaperId = globalConfig.wallpaperId {
                return globalWallpaperId
            }
            return NewDesignWallpaperCatalog.defaultWallpaperId(for: activeFlavour)
        case .plain:
            return NewDesignWallpaperCatalog.noneId
        case .preset(let id):
            return id
        case .photo:
            return nil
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
                    .chatPreviewTheme(chat: chat)
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }

            Section {
                NewDesignFamilyGrid(
                    selectedFamily: effectiveFamily,
                    mode: globalConfig.mode,
                    pureBlack: globalConfig.pureBlack,
                    systemIsDark: colorScheme == .dark,
                    fixedWallpaperId: NewDesignWallpaperCatalog.isFixedPreset(selectedWallpaperId) ? selectedWallpaperId : nil,
                    activeAccent: theme.accent
                ) { family in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateNewDesignChat(chat) {
                            $0.family = family == globalConfig.family ? nil : family
                            $0.accentId = nil
                            $0.customAccentHex = nil
                            if case .photo = $0.wallpaper { return }
                            if case .preset(let id) = $0.wallpaper, NewDesignWallpaperCatalog.isFixedPreset(id) { return }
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
                    selectedAccentId: selectedAccentId,
                    customHex: customAccentHex,
                    pickerSeedHex: effectiveAccentPair.deep,
                    ringColor: theme.list.primaryText,
                    onSelectOption: { option in
                        let inheritedId = chatOverride.family == nil ? globalConfig.accentId : nil
                        let inheritedCustom = chatOverride.family == nil ? globalConfig.customAccentHex : nil
                        let matchesInherited =
                            inheritedCustom == nil && option.id == (inheritedId ?? effectiveFamily.defaultAccentOption.id)
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.updateNewDesignChat(chat) {
                                $0.accentId = matchesInherited ? nil : option.id
                                $0.customAccentHex = nil
                            }
                        }
                        DiguesHaptics.tap()
                    },
                    onCommitCustomHex: { hex in
                        appearance.updateNewDesignChat(chat) {
                            $0.accentId = nil
                            $0.customAccentHex = hex
                        }
                    }
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Accent Color")
            }

            Section {
                NewDesignWallpaperStrip(
                    selectedId: selectedWallpaperId,
                    selectedPhoto: activePhoto.flatMap { appearance.photo(named: $0.file) },
                    flavour: activeFlavour,
                    accentDeep: effectiveAccentPair.deep,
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
                                $0.accentId = nil
                                $0.customAccentHex = nil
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
    let pureBlack: Bool
    let systemIsDark: Bool
    let fixedWallpaperId: String?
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
                let flavour = NewDesignAppearance(family: family, mode: mode, pureBlack: pureBlack)
                    .resolvedFlavour(systemIsDark: systemIsDark)
                let pair = family.defaultAccentPair
                let wallpaper = NewDesignWallpaperCatalog.palette(
                    forId: fixedWallpaperId, flavour: flavour, accentDeep: pair.deep)
                let previewTheme = flavour.theme(accentPair: pair, wallpaper: wallpaper)
                let isSelected = family == selectedFamily
                Button {
                    onSelect(family)
                } label: {
                    VStack(spacing: 8) {
                        ZStack {
                            ChatWallpaperView(wallpaper: wallpaper)
                            VStack(spacing: 6) {
                                Capsule()
                                    .fill(previewTheme.bubbles.incomingFill)
                                    .overlay {
                                        if let stroke = previewTheme.bubbles.incomingStroke {
                                            Capsule().strokeBorder(stroke, lineWidth: 0.75)
                                        }
                                    }
                                    .frame(width: 44, height: 12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Capsule()
                                    .fill(previewTheme.bubbles.outgoingFill)
                                    .frame(width: 44, height: 12)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            .padding(8)
                        }
                        .frame(height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isSelected ? activeAccent : Color(hex: flavour.palette.border),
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
    let selectedAccentId: String?
    let customHex: UInt32?
    let pickerSeedHex: UInt32
    let ringColor: Color
    let onSelectOption: (NewDesignAccentOption) -> Void
    let onCommitCustomHex: (UInt32) -> Void

    @State private var draftCustomColor: Color = .clear
    @State private var hasLoadedSeed = false
    @State private var commitTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(options) { option in
                        let isSelected = customHex == nil && option.id == selectedAccentId
                        Button {
                            commitTask?.cancel()
                            commitTask = nil
                            draftCustomColor = Color(hex: option.deep)
                            onSelectOption(option)
                        } label: {
                            swatchCircle(for: option)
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
                    get: { hasLoadedSeed ? draftCustomColor : Color(hex: customHex ?? pickerSeedHex) },
                    set: { newColor in
                        hasLoadedSeed = true
                        draftCustomColor = newColor
                        let hex = newColor.rgbHex
                        commitTask?.cancel()
                        commitTask = Task {
                            do {
                                try await Task.sleep(for: .milliseconds(150))
                            } catch {
                                return
                            }
                            onCommitCustomHex(hex)
                        }
                    }
                ),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: 44, height: 44)
            .overlay {
                if customHex != nil {
                    Circle()
                        .strokeBorder(ringColor, lineWidth: 2)
                        .frame(width: 38, height: 38)
                        .allowsHitTesting(false)
                }
            }
        }
        .onAppear {
            if !hasLoadedSeed {
                draftCustomColor = Color(hex: customHex ?? pickerSeedHex)
                hasLoadedSeed = true
            }
        }
        .onChange(of: pickerSeedHex) { _, newSeed in
            if customHex == nil {
                draftCustomColor = Color(hex: newSeed)
            }
        }
        .onDisappear {
            commitTask?.cancel()
            commitTask = nil
        }
    }

    @ViewBuilder private func swatchCircle(for option: NewDesignAccentOption) -> some View {
        if option.isDualTone {
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                var topHalf = Path()
                topHalf.move(to: CGPoint(x: 0, y: 0))
                topHalf.addLine(to: CGPoint(x: size.width, y: 0))
                topHalf.addLine(to: CGPoint(x: 0, y: size.height))
                topHalf.closeSubpath()

                var bottomHalf = Path()
                bottomHalf.move(to: CGPoint(x: size.width, y: 0))
                bottomHalf.addLine(to: CGPoint(x: size.width, y: size.height))
                bottomHalf.addLine(to: CGPoint(x: 0, y: size.height))
                bottomHalf.closeSubpath()

                ctx.fill(topHalf, with: .color(Color(hex: option.deep)))
                ctx.fill(bottomHalf, with: .color(Color(hex: option.bright)))
                let _ = rect
            }
            .clipShape(Circle())
        } else {
            Circle().fill(Color(hex: option.deep))
        }
    }
}

private struct NewDesignWallpaperStrip: View {
    let selectedId: String?
    let selectedPhoto: WallpaperImage?
    let flavour: NewDesignThemeFlavour
    let accentDeep: UInt32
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
                    let palette = NewDesignWallpaperCatalog.palette(for: preset, flavour: flavour, accentDeep: accentDeep)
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
