import PhotosUI
import SwiftUI

struct AppearanceSettingsView: View {
    let profile: SettingsProfile
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    private var config: AppearanceSettings {
        appearance.settings
    }

    private var activeFlavour: NewDesignThemeFlavour {
        config.resolvedFlavour(systemIsDark: colorScheme == .dark)
    }

    private var activeAccentPair: NewDesignAccentPair {
        config.resolvedAccentPair()
    }

    private var selectedAccentName: String {
        if config.customAccentHex != nil {
            return String(localized: "Custom")
        }
        return NewDesignThemeCatalog.accentOption(id: config.effectiveAccentId)
            .map { String(localized: $0.name) } ?? String(localized: NewDesignThemeCatalog.defaultAccentOption.name)
    }

    private var activeWallpaperPalette: DiguesTheme.WallpaperPalette {
        appearance.chatTheme(isDark: colorScheme == .dark).wallpaper
    }

    var body: some View {
        let messages = MessageAppearanceStore.shared
        List {
            Section {
                AppearancePreviewCard(author: profile.name)
                    .chatPreviewTheme()
                    .overlay {
                        ConcentricRectangle()
                            .stroke(theme.list.separator, lineWidth: hairline * 2)
                    }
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
                .listRowSeparator(.hidden)

                ThemeStrip(
                    selectedThemeId: config.selectedThemeId,
                    defaultBubble: NewDesignThemeCatalog.defaultAccentPair
                ) { themeId in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.update { $0.selectTheme(themeId) }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
            }

            Section {
                TabNavigationLink {
                    AccentColorPickerView(author: profile.name)
                } label: {
                    AccentValueRow(title: "Accent Color", value: selectedAccentName, pair: activeAccentPair)
                }

                TabNavigationLink {
                    WallpaperPickerView(author: profile.name)
                } label: {
                    WallpaperValueRow(
                        title: "Chat Wallpaper",
                        value: wallpaperDisplayName(for: config.wallpaper, flavour: activeFlavour),
                        palette: activeWallpaperPalette
                    )
                }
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
    }
}

struct ChatThemeView: View {
    let chat: String
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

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

    private var activeAccentPair: NewDesignAccentPair {
        globalConfig.resolvedChatAccentPair(for: chatStyle)
    }

    private var activeWallpaperPalette: DiguesTheme.WallpaperPalette {
        appearance.chatTheme(isDark: colorScheme == .dark, chat: chat).wallpaper
    }

    private var accentRowValue: String {
        if !(chatStyle?.hasExplicitAccent ?? false) {
            return NewDesignWallpaperCatalog.defaultAccentId(for: chatStyle?.wallpaper) != nil
                ? String(localized: "Same as Wallpaper")
                : String(localized: "Same as App")
        }
        if chatStyle?.customAccentHex != nil {
            return String(localized: "Custom")
        }
        return NewDesignThemeCatalog.accentOption(id: chatStyle?.accentId)
            .map { String(localized: $0.name) } ?? String(localized: "Same as App")
    }

    var body: some View {
        List {
            Section {
                AppearancePreviewCard()
                    .chatPreviewTheme(chat: chat)
                    .overlay {
                        ConcentricRectangle()
                            .stroke(theme.list.separator, lineWidth: hairline * 2)
                    }
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)

                ThemeStrip(
                    selectedThemeId: globalConfig.selectedChatThemeId(for: chatStyle),
                    defaultBubble: globalConfig.resolvedAccentPair()
                ) { themeId in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appearance.updateChat(chat) { $0.selectTheme(themeId) }
                    }
                    DiguesHaptics.tap()
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
            }

            Section {
                TabNavigationLink {
                    AccentColorPickerView(chat: chat)
                } label: {
                    AccentValueRow(title: "Accent Color", value: accentRowValue, pair: activeAccentPair)
                }

                TabNavigationLink {
                    WallpaperPickerView(chat: chat)
                } label: {
                    WallpaperValueRow(
                        title: "Chat Wallpaper",
                        value: wallpaperDisplayName(for: effectiveWallpaper, flavour: activeFlavour),
                        palette: activeWallpaperPalette
                    )
                }
            }
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Chat Theme")
    }
}

struct AccentColorPickerView: View {
    var author = String(localized: "Bob Harris")
    var chat: String?

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @State private var solidDraft: Color?
    @State private var topDraft: Color?
    @State private var bottomDraft: Color?
    @State private var commitTask: Task<Void, Never>?

    private var globalConfig: AppearanceSettings {
        appearance.settings
    }

    private var chatStyle: NewDesignChatStyle? {
        chat.flatMap { appearance.settings.chatStyles[$0] }
    }

    private var activeAccentPair: NewDesignAccentPair {
        chat != nil ? globalConfig.resolvedChatAccentPair(for: chatStyle) : globalConfig.resolvedAccentPair()
    }

    private var isInheritedSelected: Bool {
        chat != nil && !(chatStyle?.hasExplicitAccent ?? false)
    }

    private var inheritedAccent: InheritedAccent? {
        guard let chat else { return nil }
        let title =
            NewDesignWallpaperCatalog.defaultAccentId(for: chatStyle?.wallpaper) != nil
            ? String(localized: "Same as Wallpaper")
            : String(localized: "Same as App")
        return InheritedAccent(
            title: title,
            pair: globalConfig.chatAutoAccentPair(for: chatStyle),
            isSelected: isInheritedSelected,
            onSelect: {
                clearDrafts()
                withAnimation(.easeInOut(duration: 0.22)) {
                    appearance.updateChat(chat) {
                        $0.accentId = nil
                        $0.customAccentHex = nil
                        $0.customAccentGradientBottomHex = nil
                    }
                }
                DiguesHaptics.tap()
            }
        )
    }

    private var selectedAccentId: String? {
        if chat != nil {
            guard !isInheritedSelected else { return nil }
            return chatStyle?.customAccentHex == nil ? chatStyle?.accentId : nil
        }
        return globalConfig.effectiveAccentId
    }

    private var customTopHex: UInt32? {
        if chat != nil {
            return isInheritedSelected ? nil : chatStyle?.customAccentHex
        }
        return globalConfig.customAccentHex
    }

    private var customBottomHex: UInt32? {
        guard customTopHex != nil else { return nil }
        if chat != nil {
            return chatStyle?.customAccentGradientBottomHex
        }
        return globalConfig.customAccentGradientBottomHex
    }

    private var isCustomSolid: Bool {
        customTopHex != nil && customBottomHex == nil
    }

    private var isCustomGradient: Bool {
        customTopHex != nil && customBottomHex != nil
    }

    private var solidSelectionBinding: Binding<Color> {
        Binding(
            get: {
                if let solidDraft { return solidDraft }
                if let customTopHex, customBottomHex == nil { return Color(hex: customTopHex) }
                return Color(hex: activeAccentPair.deep)
            },
            set: { newColor in
                solidDraft = newColor
                topDraft = nil
                bottomDraft = nil
                let hex = newColor.rgbHex
                scheduleCommit(top: hex, bottom: nil)
            }
        )
    }

    private var topSelectionBinding: Binding<Color> {
        Binding(
            get: {
                if let topDraft { return topDraft }
                if let customTopHex, customBottomHex != nil { return Color(hex: customTopHex) }
                return Color(hex: activeAccentPair.deep)
            },
            set: { newColor in
                solidDraft = nil
                topDraft = newColor
                let topHex = newColor.rgbHex
                let bottomHex =
                    bottomDraft?.rgbHex
                    ?? customBottomHex
                    ?? activeAccentPair.gradientBottom
                    ?? activeAccentPair.deep
                scheduleCommit(top: topHex, bottom: bottomHex)
            }
        )
    }

    private var bottomSelectionBinding: Binding<Color> {
        Binding(
            get: {
                if let bottomDraft { return bottomDraft }
                if let customBottomHex { return Color(hex: customBottomHex) }
                return Color(hex: activeAccentPair.gradientBottom ?? activeAccentPair.deep)
            },
            set: { newColor in
                solidDraft = nil
                bottomDraft = newColor
                let topHex =
                    topDraft?.rgbHex
                    ?? customTopHex
                    ?? activeAccentPair.deep
                let bottomHex = newColor.rgbHex
                scheduleCommit(top: topHex, bottom: bottomHex)
            }
        )
    }

    var body: some View {
        List {
            Section {
                AppearancePreviewCard(author: author)
                    .chatPreviewTheme(chat: chat)
                    .overlay {
                        ConcentricRectangle()
                            .stroke(theme.list.separator, lineWidth: hairline * 2)
                    }
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }

            AccentSections(
                selectedAccentId: selectedAccentId,
                isCustomSolid: isCustomSolid,
                isCustomGradient: isCustomGradient,
                solidSelection: solidSelectionBinding,
                topSelection: topSelectionBinding,
                bottomSelection: bottomSelectionBinding,
                inherited: inheritedAccent,
                onSelectOption: { option in
                    clearDrafts()
                    withAnimation(.easeInOut(duration: 0.22)) {
                        if let chat {
                            appearance.updateChat(chat) { $0.selectAccent(option) }
                        } else {
                            appearance.update { $0.selectAccent(option) }
                        }
                    }
                    DiguesHaptics.tap()
                }
            )
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Accent Color")
        .onDisappear {
            commitTask?.cancel()
            commitTask = nil
        }
    }

    private func clearDrafts() {
        commitTask?.cancel()
        commitTask = nil
        solidDraft = nil
        topDraft = nil
        bottomDraft = nil
    }

    private func scheduleCommit(top: UInt32, bottom: UInt32?) {
        commitTask?.cancel()
        commitTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                return
            }
            if let chat {
                appearance.updateChat(chat) { $0.selectCustomAccent(top, gradientBottom: bottom) }
            } else {
                appearance.update { $0.selectCustomAccent(top, gradientBottom: bottom) }
            }
        }
    }
}

struct WallpaperPickerView: View {
    var author = String(localized: "Bob Harris")
    var chat: String?

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @State private var photoItem: PhotosPickerItem?
    @State private var photoTask: Task<Void, Never>?

    private var globalConfig: AppearanceSettings {
        appearance.settings
    }

    private var chatStyle: NewDesignChatStyle? {
        chat.flatMap { appearance.settings.chatStyles[$0] }
    }

    private var effectiveWallpaper: NewDesignWallpaperChoice? {
        chat != nil ? (chatStyle?.wallpaper ?? globalConfig.wallpaper) : globalConfig.wallpaper
    }

    private var activeFlavour: NewDesignThemeFlavour {
        globalConfig.resolvedFlavour(systemIsDark: colorScheme == .dark)
    }

    private var activeAccentPair: NewDesignAccentPair {
        chat != nil ? globalConfig.resolvedChatAccentPair(for: chatStyle) : globalConfig.resolvedAccentPair()
    }

    var body: some View {
        List {
            Section {
                AppearancePreviewCard(author: author)
                    .chatPreviewTheme(chat: chat)
                    .overlay {
                        ConcentricRectangle()
                            .stroke(theme.list.separator, lineWidth: hairline * 2)
                    }
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }

            WallpaperSections(
                wallpaper: effectiveWallpaper,
                flavour: activeFlavour,
                adaptiveAccentDeep: activeAccentPair.deep,
                photoItem: $photoItem
            ) { choice in
                photoTask?.cancel()
                photoTask = nil
                withAnimation(.easeInOut(duration: 0.22)) {
                    applyWallpaper(choice)
                }
                DiguesHaptics.tap()
            }
        }
        .appearanceList(topInset: 22)
        .navigationTitle("Chat Wallpaper")
        .modifier(
            NewDesignPhotoImportModifier(photoItem: $photoItem, photoTask: $photoTask, alertTitle: "Chat Wallpaper") { file in
                let current =
                    if case .photo(_, let blurred, let dimmed) = effectiveWallpaper {
                        (blurred, dimmed)
                    } else {
                        (false, false)
                    }
                applyWallpaper(.photo(file: file, blurred: current.0, dimmed: current.1))
                DiguesHaptics.tap()
            }
        )
    }

    private func applyWallpaper(_ choice: NewDesignWallpaperChoice) {
        if let chat {
            let fallbackId = globalConfig.effectiveAccentId
            let fallbackHex = globalConfig.customAccentHex
            let fallbackBottomHex = globalConfig.customAccentGradientBottomHex
            appearance.updateChat(chat) {
                $0.selectWallpaperOnly(
                    choice,
                    fallbackAccentId: fallbackId,
                    fallbackCustomHex: fallbackHex,
                    fallbackCustomBottomHex: fallbackBottomHex
                )
            }
        } else {
            appearance.update { $0.selectWallpaperOnly(choice) }
        }
    }
}

private func wallpaperDisplayName(for choice: NewDesignWallpaperChoice?, flavour: NewDesignThemeFlavour) -> String {
    switch choice {
    case nil:
        let id = NewDesignWallpaperCatalog.defaultWallpaperId(for: flavour)
        return NewDesignWallpaperCatalog.preset(id: id).map { String(localized: $0.name) } ?? String(localized: "Grain")
    case .plain:
        return String(localized: "None")
    case .preset(let id):
        return NewDesignWallpaperCatalog.preset(id: id).map { String(localized: $0.name) } ?? String(localized: "None")
    case .photo:
        return String(localized: "Photo")
    }
}

private struct AccentValueRow: View {
    let title: LocalizedStringKey
    let value: String
    let pair: NewDesignAccentPair
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.primaryText)
            Spacer(minLength: 8)
            AccentSwatchCircle(deep: pair.deep, gradientBottom: pair.gradientBottom, diameter: 20)
            Text(verbatim: value)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.secondaryText)
                .lineLimit(1)
        }
    }
}

private struct WallpaperValueRow: View {
    let title: LocalizedStringKey
    let value: String
    let palette: DiguesTheme.WallpaperPalette
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.primaryText)
            Spacer(minLength: 8)
            ChatWallpaperView(wallpaper: palette)
                .frame(width: 20, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(.primary.opacity(0.16), lineWidth: 1)
                }
                .accessibilityIgnoresInvertColors()
            Text(verbatim: value)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.secondaryText)
                .lineLimit(1)
        }
    }
}

private struct ThemeStrip: View {
    let selectedThemeId: String?
    let defaultBubble: NewDesignAccentPair
    let onSelect: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ThemePill(
                    name: "Default",
                    pair: defaultBubble,
                    isSelected: selectedThemeId == AppearanceSettings.defaultThemeId
                ) {
                    onSelect(nil)
                }

                ForEach(NewDesignWallpaperCatalog.themes) { preset in
                    if let pair = preset.defaultAccentId.flatMap(NewDesignThemeCatalog.accentOption(id:))?.pair {
                        ThemePill(
                            name: preset.name,
                            pair: pair,
                            isSelected: selectedThemeId == preset.id
                        ) {
                            onSelect(preset.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
    }
}

private struct ThemePill: View {
    let name: LocalizedStringResource
    let pair: NewDesignAccentPair
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: onSelect) {
            Text(name)
                .font(DiguesTypography.themePillLabel)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background {
                    if let gradientBottom = pair.gradientBottom {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: pair.deep), Color(hex: gradientBottom)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    } else {
                        Capsule()
                            .fill(Color(hex: pair.deep))
                    }
                }
                .overlay {
                    Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                }
                .accessibilityIgnoresInvertColors()
                .padding(4)
                .overlay {
                    Capsule()
                        .strokeBorder(theme.list.primaryText, lineWidth: 2)
                        .opacity(isSelected ? 1 : 0)
                }
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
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

    static let time = (Calendar.current.date(bySettingHour: 9, minute: 20, second: 0, of: .now) ?? .now)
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

private struct InheritedAccent {
    let title: String
    let pair: NewDesignAccentPair
    let isSelected: Bool
    let onSelect: () -> Void
}

private struct AccentSwatchCircle: View {
    let deep: UInt32
    let gradientBottom: UInt32?
    let diameter: CGFloat

    var body: some View {
        Group {
            if let gradientBottom {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: deep), Color(hex: gradientBottom)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else {
                Circle()
                    .fill(Color(hex: deep))
            }
        }
        .frame(width: diameter, height: diameter)
        .overlay {
            Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 1)
        }
        .accessibilityIgnoresInvertColors()
    }
}

private struct AccentSections: View {
    let selectedAccentId: String?
    let isCustomSolid: Bool
    let isCustomGradient: Bool
    let solidSelection: Binding<Color>
    let topSelection: Binding<Color>
    let bottomSelection: Binding<Color>
    let inherited: InheritedAccent?
    let onSelectOption: (NewDesignAccentOption) -> Void

    @Environment(\.diguesTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var selectedSolidName: String? {
        guard !isCustomSolid, !isCustomGradient else { return nil }
        return NewDesignThemeCatalog.solidAccents.first { $0.id == selectedAccentId }.map { String(localized: $0.name) }
    }

    private var selectedGradientName: String? {
        guard !isCustomSolid, !isCustomGradient else { return nil }
        return NewDesignThemeCatalog.gradientAccents.first { $0.id == selectedAccentId }.map { String(localized: $0.name) }
    }

    var body: some View {
        if let inherited {
            Section {
                inheritedRow(inherited)
            }
        }

        Section {
            swatchGrid(for: NewDesignThemeCatalog.solidAccents)
                .listRowInsets(EdgeInsets(top: 10, leading: 9, bottom: 10, trailing: 9))

            HStack(spacing: 12) {
                Text("Custom Color")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.list.primaryText)
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(DiguesTypography.listRowTitle)
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.accent)
                    .opacity(isCustomSolid ? 1 : 0)
                    .accessibilityHidden(true)
                ColorPicker("Custom Color", selection: solidSelection, supportsOpacity: false)
                    .labelsHidden()
                    .accessibilityAddTraits(isCustomSolid ? [.isSelected] : [])
            }
        } header: {
            sectionHeader("Solid", selectedName: selectedSolidName)
        }

        Section {
            swatchGrid(for: NewDesignThemeCatalog.gradientAccents)
                .listRowInsets(EdgeInsets(top: 10, leading: 9, bottom: 10, trailing: 9))

            HStack(spacing: 12) {
                Text("Custom Gradient")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.list.primaryText)
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(DiguesTypography.listRowTitle)
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.accent)
                    .opacity(isCustomGradient ? 1 : 0)
                    .accessibilityHidden(true)
                HStack(spacing: 16) {
                    ColorPicker("Top Color", selection: topSelection, supportsOpacity: false)
                        .labelsHidden()
                        .accessibilityLabel(Text("Top Color"))
                        .accessibilityAddTraits(isCustomGradient ? [.isSelected] : [])
                    ColorPicker("Bottom Color", selection: bottomSelection, supportsOpacity: false)
                        .labelsHidden()
                        .accessibilityLabel(Text("Bottom Color"))
                        .accessibilityAddTraits(isCustomGradient ? [.isSelected] : [])
                }
            }
        } header: {
            sectionHeader("Gradient", selectedName: selectedGradientName)
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey, selectedName: String?) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            if let selectedName {
                Text(verbatim: selectedName)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func inheritedRow(_ inherited: InheritedAccent) -> some View {
        Button {
            inherited.onSelect()
        } label: {
            HStack(spacing: 12) {
                AccentSwatchCircle(
                    deep: inherited.pair.deep,
                    gradientBottom: inherited.pair.gradientBottom,
                    diameter: 28
                )
                Text(verbatim: inherited.title)
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.list.primaryText)
                Spacer(minLength: 0)
                if inherited.isSelected {
                    Image(systemName: "checkmark")
                        .font(DiguesTypography.listRowTitle)
                        .fontWeight(.semibold)
                        .foregroundStyle(theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(inherited.isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private func swatchGrid(for options: [NewDesignAccentOption]) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            fourColumnGrid(for: options)
        } else {
            ViewThatFits(in: .horizontal) {
                eightColumnRow(for: options)
                fourColumnGrid(for: options)
            }
        }
    }

    private func eightColumnRow(for options: [NewDesignAccentOption]) -> some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                swatchButton(for: option, minWidth: 40)
            }
        }
    }

    private func fourColumnGrid(for options: [NewDesignAccentOption]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 4)
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(options) { option in
                swatchButton(for: option, minWidth: 44)
            }
        }
    }

    private func swatchButton(for option: NewDesignAccentOption, minWidth: CGFloat) -> some View {
        let isSelected = !isCustomSolid && !isCustomGradient && option.id == selectedAccentId
        return Button {
            onSelectOption(option)
        } label: {
            AccentSwatchCircle(deep: option.deep, gradientBottom: option.gradientBottom, diameter: 30)
                .padding(4)
                .overlay {
                    Circle()
                        .strokeBorder(theme.list.primaryText, lineWidth: 2)
                        .opacity(isSelected ? 1 : 0)
                }
                .frame(minWidth: minWidth, maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(option.name))
        .accessibilityValue(option.gradientBottom == nil ? Text("") : Text("Gradient"))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct WallpaperSections: View {
    let wallpaper: NewDesignWallpaperChoice?
    let flavour: NewDesignThemeFlavour
    let adaptiveAccentDeep: UInt32
    @Binding var photoItem: PhotosPickerItem?
    let onUpdate: (NewDesignWallpaperChoice) -> Void

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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

    private var gridColumns: [GridItem] {
        let count = dynamicTypeSize >= .xxLarge ? 3 : 5
        return Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: count)
    }

    var body: some View {
        Section {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(NewDesignWallpaperCatalog.adaptive) { preset in
                    let isSelected = selectedWallpaperId == preset.id
                    let palette = NewDesignWallpaperCatalog.palette(
                        for: preset, flavour: flavour, accentDeep: adaptiveAccentDeep)
                    WallpaperTile(
                        name: preset.name,
                        palette: palette,
                        isSelected: isSelected
                    ) {
                        onUpdate(preset.id == NewDesignWallpaperCatalog.noneId ? .plain : .preset(preset.id))
                    }
                }
                photoTile
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))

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
                .tint(theme.list.switchOn)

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
                .tint(theme.list.switchOn)
            }
        }

        Section {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(NewDesignWallpaperCatalog.themes) { preset in
                    let isSelected = selectedWallpaperId == preset.id
                    let palette = NewDesignWallpaperCatalog.palette(for: preset, flavour: flavour)
                    WallpaperTile(
                        name: preset.name,
                        palette: palette,
                        isSelected: isSelected
                    ) {
                        onUpdate(.preset(preset.id))
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        } header: {
            Text("Presets")
        }
    }

    private var photoTile: some View {
        let selectedPhoto = activePhoto.flatMap { appearance.photo(named: $0.file) }
        let isSelected = activePhoto != nil
        return PhotosPicker(selection: $photoItem, matching: .images) {
            PhotoTileLabel(selectedPhoto: selectedPhoto, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Choose from Photos"))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct PhotoTileLabel: View {
    let selectedPhoto: WallpaperImage?
    let isSelected: Bool
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let selectedPhoto {
                    Color.clear
                        .overlay {
                            Image(uiImage: selectedPhoto)
                                .resizable()
                                .scaledToFill()
                        }
                } else {
                    theme.list.blocksBackground
                        .overlay {
                            Image(systemName: "photo")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(theme.list.secondaryText)
                        }
                }
            }
            .aspectRatio(DiguesMetrics.Appearance.galleryTileAspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? theme.accent : Color.secondary.opacity(0.25),
                        lineWidth: isSelected ? 2.5 : 1)
            }
            .accessibilityIgnoresInvertColors()

            Text("Photo")
                .font(DiguesTypography.contactSubtitle)
                .foregroundStyle(isSelected ? theme.accent : theme.list.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WallpaperTile: View {
    let name: LocalizedStringResource
    let palette: DiguesTheme.WallpaperPalette
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 6) {
                ChatWallpaperView(wallpaper: palette)
                    .aspectRatio(DiguesMetrics.Appearance.galleryTileAspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isSelected ? theme.accent : Color.secondary.opacity(0.25),
                                lineWidth: isSelected ? 2.5 : 1)
                    }
                    .accessibilityIgnoresInvertColors()

                Text(name)
                    .font(DiguesTypography.contactSubtitle)
                    .foregroundStyle(isSelected ? theme.accent : theme.list.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
