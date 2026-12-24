import PhotosUI
import SwiftUI

struct AppearanceSettingsView: View {
    let profile: SettingsProfile
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @State private var photoItem: PhotosPickerItem?
    @State private var photoTask: Task<Void, Never>?
    @State private var resetRevision = 0

    private var config: AppearanceSettings {
        appearance.settings
    }

    private var activeFlavour: NewDesignThemeFlavour {
        config.resolvedFlavour(systemIsDark: colorScheme == .dark)
    }

    private var activeAccentPair: NewDesignAccentPair {
        config.resolvedAccentPair()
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
                                appearance.update { $0.mode = newMode }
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
                                    appearance.update { $0.pureBlack = enabled }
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
                NewDesignAccentRow(
                    isAutoSelected: !config.hasExplicitAccent,
                    autoAccentPair: config.globalAutoAccentPair(),
                    selectedAccentId: config.customAccentHex == nil ? config.accentId : nil,
                    customHex: config.customAccentHex,
                    pickerSeedHex: activeAccentPair.deep,
                    ringColor: theme.list.primaryText,
                    resetRevision: resetRevision,
                    onSelectAuto: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.update {
                                $0.accentId = nil
                                $0.customAccentHex = nil
                            }
                        }
                        DiguesHaptics.tap()
                    },
                    onSelectOption: { option in
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.update {
                                $0.accentId = option.id
                                $0.customAccentHex = nil
                            }
                        }
                        DiguesHaptics.tap()
                    },
                    onCommitCustomHex: { hex in
                        appearance.update {
                            $0.accentId = nil
                            $0.customAccentHex = hex
                        }
                    }
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Accent Color")
            }

            NewDesignWallpaperSection(
                wallpaper: config.wallpaper,
                flavour: activeFlavour,
                accentDeep: activeAccentPair.deep,
                selectionBorder: theme.accent,
                switchTint: theme.list.switchOn,
                photoItem: $photoItem
            ) { choice in
                photoTask?.cancel()
                photoTask = nil
                withAnimation(.easeInOut(duration: 0.22)) {
                    appearance.update { $0.wallpaper = choice }
                }
                DiguesHaptics.tap()
            }

            Section {
                Button("Reset to Default", role: .destructive) {
                    photoTask?.cancel()
                    photoTask = nil
                    resetRevision += 1
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.update {
                            $0.accentId = nil
                            $0.customAccentHex = nil
                            $0.wallpaper = nil
                        }
                    }
                    DiguesHaptics.tap()
                }
                .font(DiguesTypography.listRowTitle)
                .disabled(!config.isCustomized)
            }

            Section {
                TabNavigationLink {
                    MessageAppearanceEditor()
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
        .modifier(
            NewDesignPhotoImportModifier(photoItem: $photoItem, photoTask: $photoTask, alertTitle: "Appearance") { file in
                appearance.update {
                    let current =
                        if case .photo(_, let blurred, let dimmed) = $0.wallpaper { (blurred, dimmed) } else { (false, false) }
                    $0.wallpaper = .photo(file: file, blurred: current.0, dimmed: current.1)
                }
                DiguesHaptics.tap()
            }
        )
    }
}

struct ChatThemeView: View {
    let chat: String
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @State private var photoItem: PhotosPickerItem?
    @State private var photoTask: Task<Void, Never>?
    @State private var resetRevision = 0

    private var globalConfig: AppearanceSettings {
        appearance.settings
    }

    private var chatStyle: NewDesignChatStyle? {
        appearance.settings.chatStyles[chat]
    }

    private var effectiveWallpaper: NewDesignWallpaperChoice? {
        chatStyle?.wallpaper ?? globalConfig.wallpaper
    }

    private var activeFlavour: NewDesignThemeFlavour {
        globalConfig.resolvedFlavour(systemIsDark: colorScheme == .dark)
    }

    private var autoAccentPair: NewDesignAccentPair {
        globalConfig.chatAutoAccentPair(for: chatStyle)
    }

    private var activeAccentPair: NewDesignAccentPair {
        globalConfig.resolvedChatAccentPair(for: chatStyle)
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
                NewDesignAccentRow(
                    isAutoSelected: !(chatStyle?.hasExplicitAccent ?? false),
                    autoAccentPair: autoAccentPair,
                    selectedAccentId: chatStyle?.customAccentHex == nil ? chatStyle?.accentId : nil,
                    customHex: chatStyle?.customAccentHex,
                    pickerSeedHex: activeAccentPair.deep,
                    ringColor: theme.list.primaryText,
                    resetRevision: resetRevision,
                    onSelectAuto: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.updateChat(chat) {
                                $0.accentId = nil
                                $0.customAccentHex = nil
                            }
                        }
                        DiguesHaptics.tap()
                    },
                    onSelectOption: { option in
                        withAnimation(.easeInOut(duration: 0.22)) {
                            appearance.updateChat(chat) {
                                $0.accentId = option.id
                                $0.customAccentHex = nil
                            }
                        }
                        DiguesHaptics.tap()
                    },
                    onCommitCustomHex: { hex in
                        appearance.updateChat(chat) {
                            $0.accentId = nil
                            $0.customAccentHex = hex
                        }
                    }
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Accent Color")
            }

            NewDesignWallpaperSection(
                wallpaper: effectiveWallpaper,
                flavour: activeFlavour,
                accentDeep: activeAccentPair.deep,
                selectionBorder: theme.accent,
                switchTint: theme.list.switchOn,
                photoItem: $photoItem
            ) { choice in
                photoTask?.cancel()
                photoTask = nil
                withAnimation(.easeInOut(duration: 0.22)) {
                    appearance.updateChat(chat) { $0.wallpaper = choice }
                }
                DiguesHaptics.tap()
            }

            Section {
                Button("Reset to Default", role: .destructive) {
                    photoTask?.cancel()
                    photoTask = nil
                    resetRevision += 1
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateChat(chat) {
                            $0.accentId = nil
                            $0.customAccentHex = nil
                            $0.wallpaper = nil
                        }
                    }
                    DiguesHaptics.tap()
                }
                .font(DiguesTypography.listRowTitle)
                .disabled(appearance.settings.chatStyles[chat] == nil)
            }
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Chat Theme")
        .modifier(
            NewDesignPhotoImportModifier(photoItem: $photoItem, photoTask: $photoTask, alertTitle: "Chat Theme") { file in
                appearance.updateChat(chat) {
                    let effectiveWallpaper = $0.wallpaper ?? appearance.settings.wallpaper
                    let current =
                        if case .photo(_, let blurred, let dimmed) = effectiveWallpaper {
                            (blurred, dimmed)
                        } else {
                            (false, false)
                        }
                    $0.wallpaper = .photo(file: file, blurred: current.0, dimmed: current.1)
                }
                DiguesHaptics.tap()
            }
        )
    }
}

extension View {
    func appearanceList(topInset: CGFloat? = nil) -> some View {
        modifier(AppearanceListStyle(topInset: topInset))
    }
}

private struct AppearanceListStyle: ViewModifier {
    let topInset: CGFloat?
    @Environment(\.diguesTheme) private var theme

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .contentMargins(.top, topInset, for: .scrollContent)
            .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
            .environment(\.defaultMinListRowHeight, 53.5)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .tint(theme.accent)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// The sample sizes itself from its messages, so a change of text size never clips the reply.
struct AppearancePreviewCard: View {
    var author = String(localized: "Bob Harris")

    var body: some View {
        VStack(spacing: 6) {
            SampleBubble(
                text: String(localized: "Do you know what time it is?"), direction: .incoming, time: Self.time,
                quoteAuthor: author.isEmpty ? String(localized: "You") : author)
            SampleBubble(
                text: String(localized: "It's morning in Valls 😎"), direction: .outgoing, time: Self.time, status: .read)
        }
        .messageAppearance(MessageAppearanceStore.shared.appearance)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Appearance.previewHeight, maxHeight: .infinity)
        .background { ChatWallpaperView() }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chat preview")
    }

    static let time = (Calendar.current.date(bySettingHour: 19, minute: 20, second: 0, of: .now) ?? .now)
        .formatted(date: .omitted, time: .shortened)
}

struct SampleBubble: View {
    let text: String
    let direction: BubbleDirection
    let time: String
    var status: MessageDeliveryStatus?
    var quoteAuthor: String?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let font = DiguesTypography.messageBody().pointSize(for: dynamicTypeSize)
        BubbleColumnLayout(spacing: 4) {
            if let quoteAuthor {
                let ink = direction == .outgoing ? Color.white : theme.bubbles.incomingAccentText
                let fill =
                    direction == .outgoing
                    ? Color.black.opacity(0.20)
                    : (theme.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06))
                let authorColor = direction == .incoming ? theme.bubbles.incomingText : ink
                VStack(alignment: .leading, spacing: 0) {
                    Text(quoteAuthor).font(DiguesTypography.replyAuthor).foregroundStyle(authorColor)
                        .lineLimit(1)
                    Text("Good morning! 👋").font(DiguesTypography.replySnippet)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    shape.fill(fill)
                        .overlay(alignment: .leading) { ink.frame(width: 4) }
                        .clipShape(shape)
                }
                .fillsBubbleColumn()
            }
            BubbleTimestampLayout(
                measure: BubbleTextMeasure(
                    last: NSAttributedString(
                        string: text,
                        attributes: [.font: DiguesTypography.messageBody().uiFont(for: dynamicTypeSize)]),
                    blocksAbove: false),
                fontSize: font,
                baselineOffset: 1 - hairline
            ) {
                Text(text)
                    .font(DiguesTypography.messageBody())
                    .lineSpacing(DiguesTypography.messageLineSpacing(size: font))
                BubbleTimestampView(timeText: time, isOutgoing: direction == .outgoing, status: status)
            }
        }
        .foregroundStyle(direction == .outgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
        .padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
        .frame(minHeight: DiguesMetrics.Bubble.minHeight)
        .background(BubbleBackground(direction: direction))
        .frame(maxWidth: .infinity, alignment: direction == .outgoing ? .trailing : .leading)
    }
}

private struct NewDesignPhotoImportModifier: ViewModifier {
    @Binding var photoItem: PhotosPickerItem?
    @Binding var photoTask: Task<Void, Never>?
    let alertTitle: LocalizedStringKey
    let onImported: (String) -> Void

    @Environment(AppearanceStore.self) private var appearance
    @State private var photoError: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                photoItem = nil
                photoTask?.cancel()
                photoTask = Task { await importPhoto(item) }
            }
            .onDisappear {
                photoTask?.cancel()
                photoTask = nil
            }
            .alert(
                alertTitle,
                isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
            ) {
                Button("OK", role: .cancel) { photoError = nil }
            } message: {
                Text(photoError ?? "")
            }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let file = try await appearance.importPhoto(data)
            do {
                try await appearance.persistPhoto(file: file)
            } catch {
                appearance.discardPhotos([file])
                throw error
            }
            guard !Task.isCancelled else {
                appearance.discardPhotos([file])
                return
            }
            onImported(file)
        } catch is CancellationError {
            // Cancelled when leaving the screen or replacing the pick.
        } catch {
            photoError = error.localizedDescription
        }
    }
}

private struct NewDesignAccentRow: View {
    let isAutoSelected: Bool
    let autoAccentPair: NewDesignAccentPair
    let selectedAccentId: String?
    let customHex: UInt32?
    let pickerSeedHex: UInt32
    let ringColor: Color
    let resetRevision: Int
    let onSelectAuto: () -> Void
    let onSelectOption: (NewDesignAccentOption) -> Void
    let onCommitCustomHex: (UInt32) -> Void

    @State private var draftCustomColor: Color = .clear
    @State private var hasLoadedSeed = false
    @State private var commitTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        autoSwatchButton
                        ForEach(NewDesignThemeCatalog.solidAccents) { option in
                            swatchButton(for: option)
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
                    if !isAutoSelected && customHex != nil {
                        Circle()
                            .strokeBorder(ringColor, lineWidth: 2)
                            .frame(width: 38, height: 38)
                            .allowsHitTesting(false)
                    }
                }
            }

            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(NewDesignThemeCatalog.gradientAccents) { option in
                        swatchButton(for: option)
                    }
                }
            }
            .scrollIndicators(.hidden)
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
        .onChange(of: resetRevision) {
            commitTask?.cancel()
            commitTask = nil
            draftCustomColor = Color(hex: pickerSeedHex)
        }
        .onDisappear {
            commitTask?.cancel()
            commitTask = nil
        }
    }

    private var autoSwatchButton: some View {
        Button {
            commitTask?.cancel()
            commitTask = nil
            draftCustomColor = Color(hex: autoAccentPair.deep)
            onSelectAuto()
        } label: {
            Text("Automatic")
                .font(DiguesTypography.listSectionHeaderBold)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background {
                    if let gradientBottom = autoAccentPair.gradientBottom {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: autoAccentPair.deep), Color(hex: gradientBottom)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    } else {
                        Capsule()
                            .fill(Color(hex: autoAccentPair.deep))
                    }
                }
                .padding(4)
                .overlay {
                    if isAutoSelected {
                        Capsule().strokeBorder(ringColor, lineWidth: 2)
                    }
                }
                .padding(.horizontal, 3)
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Automatic"))
        .accessibilityAddTraits(isAutoSelected ? [.isSelected] : [])
    }

    private func swatchButton(for option: NewDesignAccentOption) -> some View {
        let isSelected = !isAutoSelected && customHex == nil && option.id == selectedAccentId
        return Button {
            commitTask?.cancel()
            commitTask = nil
            draftCustomColor = Color(hex: option.deep)
            onSelectOption(option)
        } label: {
            Group {
                if let gradientBottom = option.gradientBottom {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: option.deep), Color(hex: gradientBottom)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                } else {
                    Circle()
                        .fill(Color(hex: option.deep))
                }
            }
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
        .accessibilityValue(option.gradientBottom == nil ? Text("") : Text("Gradient"))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct NewDesignWallpaperSection: View {
    let wallpaper: NewDesignWallpaperChoice?
    let flavour: NewDesignThemeFlavour
    let accentDeep: UInt32
    let selectionBorder: Color
    let switchTint: Color
    @Binding var photoItem: PhotosPickerItem?
    let onUpdate: (NewDesignWallpaperChoice) -> Void

    @Environment(AppearanceStore.self) private var appearance

    private var selectedWallpaperId: String? {
        switch wallpaper {
        case nil: NewDesignWallpaperCatalog.defaultWallpaperId(for: flavour)
        case .plain: NewDesignWallpaperCatalog.noneId
        case .preset(let id): NewDesignWallpaperCatalog.canonicalId(id)
        case .photo: nil
        }
    }

    private var activePhoto: (file: String, blurred: Bool, dimmed: Bool)? {
        if case .photo(let file, let blurred, let dimmed) = wallpaper {
            return (file, blurred, dimmed)
        }
        return nil
    }

    var body: some View {
        Section {
            NewDesignWallpaperStrip(
                selectedId: selectedWallpaperId,
                selectedPhoto: activePhoto.flatMap { appearance.photo(named: $0.file) },
                flavour: flavour,
                accentDeep: accentDeep,
                selectionBorder: selectionBorder
            ) { presetId in
                onUpdate(presetId == NewDesignWallpaperCatalog.noneId ? .plain : .preset(presetId))
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))

            PhotosPicker("Choose from Photos", selection: $photoItem, matching: .images)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(selectionBorder)

            if let activePhoto {
                Toggle(
                    "Blur",
                    isOn: Binding(
                        get: { activePhoto.blurred },
                        set: { blurred in
                            onUpdate(.photo(file: activePhoto.file, blurred: blurred, dimmed: activePhoto.dimmed))
                        }
                    )
                )
                .font(DiguesTypography.listRowTitle)
                .tint(switchTint)

                Toggle(
                    "Dim",
                    isOn: Binding(
                        get: { activePhoto.dimmed },
                        set: { dimmed in
                            onUpdate(.photo(file: activePhoto.file, blurred: activePhoto.blurred, dimmed: dimmed))
                        }
                    )
                )
                .font(DiguesTypography.listRowTitle)
                .tint(switchTint)
            }
        } header: {
            Text("Chat Wallpaper")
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
