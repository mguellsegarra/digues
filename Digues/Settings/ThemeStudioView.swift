import PhotosUI
import SwiftUI

/// Full-canvas Theme Studio with a draggable Liquid Glass drawer for global and per-chat customization.
struct ThemeStudioView: View {
    let chat: String?

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.hairline) private var hairline

    @State private var activeTab: ThemeStudioTab = .chat
    @State private var controlTab: StudioControlTab = .theme
    @State private var detent: DrawerDetent = .medium
    @State private var dragOffset: CGFloat = 0
    @State private var photoItem: PhotosPickerItem?
    @State private var showingPhotoPicker = false
    @State private var photoError: String?
    @State private var grainDraft: Double?
    @Namespace private var tabNamespace

    init(chat: String? = nil) {
        self.chat = chat
    }

    private var chatStyle: ChatStyle? {
        chat.flatMap { appearance.settings.chats[$0] }
    }

    private var globalModern: ModernAppearance {
        appearance.settings.resolvedModern
    }

    private var resolvedModern: ModernAppearance {
        appearance.settings.resolvedModern(forChat: chat)
    }

    private var activeFlavour: ModernThemeFlavour {
        resolvedModern.resolvedFlavour(systemIsDark: systemColorScheme == .dark)
    }

    private var activeAccentHex: UInt32 {
        resolvedModern.activeAccentHex(for: activeFlavour)
    }

    private var activePalette: ModernFlavourPalette {
        activeFlavour.resolvedPalette(accentRGB: resolvedModern.accentOverrideRGB)
    }

    private var accentColor: Color {
        Color(hex: activeAccentHex)
    }

    private var activeSecondaryAccentHex: UInt32? {
        resolvedModern.resolvedSecondaryAccentHex(for: activeFlavour)
    }

    private var secondaryAccentColor: Color {
        Color(hex: activeSecondaryAccentHex ?? ModernThemeCatalog.shiftHueRGB(activeAccentHex, degrees: 26))
    }

    private var activeGrain: Double {
        grainDraft ?? resolvedModern.resolvedGrain
    }

    private var activePreviewTheme: DiguesTheme {
        activeFlavour.theme(
            accentRGB: resolvedModern.accentOverrideRGB,
            secondaryAccentRGB: activeSecondaryAccentHex,
            bubbleFill: resolvedModern.resolvedBubbleFill
        )
    }

    private var accentOnColor: Color {
        let whiteContrast = ModernThemeCatalog.wcagContrastRatio(0xFFFFFF, activeAccentHex)
        let blackContrast = ModernThemeCatalog.wcagContrastRatio(0x000000, activeAccentHex)
        return whiteContrast >= blackContrast ? .white : .black
    }

    private var hasChatOverrides: Bool {
        guard let chat, let style = chatStyle else { return false }
        if style.modernFamily != nil || style.modernAccentIndex != nil || style.modernCustomAccentHex != nil {
            return true
        }
        if case .inherit = appearance.settings.modernWallpaperChoice(forChat: chat) { return false }
        return true
    }

    var body: some View {
        GeometryReader { proxy in
            let safeBottom = proxy.safeAreaInsets.bottom
            let availableHeight = proxy.size.height + safeBottom
            let screenHeight = availableHeight + proxy.safeAreaInsets.top
            let compactHeight = DrawerDetent.compact.height(
                availableHeight: availableHeight,
                screenHeight: screenHeight
            )
            let expandedHeight = DrawerDetent.expanded.height(
                availableHeight: availableHeight,
                screenHeight: screenHeight
            )
            let baseHeight = detent.height(
                availableHeight: availableHeight,
                screenHeight: screenHeight
            )
            let liveHeight = clampedHeight(
                base: baseHeight,
                dragOffset: dragOffset,
                minHeight: compactHeight,
                maxHeight: expandedHeight
            )

            ZStack(alignment: .bottom) {
                ThemeShowcaseCanvas(
                    tab: chat == nil ? activeTab : .chat,
                    flavour: activeFlavour,
                    accentHex: activeAccentHex,
                    fontFamily: resolvedModern.resolvedFont,
                    wallpaper: chat == nil && grainDraft != nil ? globalWallpaperPalette : theme.wallpaper,
                    bottomPadding: liveHeight + 16,
                    compact: false,
                    secondaryAccentHex: activeSecondaryAccentHex,
                    bubbleShape: resolvedModern.resolvedBubbleShape,
                    bubbleFill: resolvedModern.resolvedBubbleFill
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(edges: .bottom)
                .onDisappear { commitGrainDraft() }

                drawer(
                    height: liveHeight,
                    safeBottom: safeBottom,
                    availableHeight: availableHeight,
                    screenHeight: screenHeight
                )
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .tint(accentColor)
        .toolbar {
            if chat == nil {
                ToolbarItem(placement: .principal) {
                    ModernSegmentedPicker(
                        options: [ThemeStudioTab.chat, .home],
                        selected: activeTab,
                        palette: activePalette,
                        title: { tab in
                            switch tab {
                            case .chat: String(localized: "Chat")
                            case .home: String(localized: "Home")
                            }
                        },
                        onSelect: { newTab in
                            activeTab = newTab
                            DiguesHaptics.tap()
                        }
                    )
                    .frame(width: 160)
                    .accessibilityLabel("Preview")
                }
            }
        }
        .modifier(ChatThemeTitleModifier(isPerChat: chat != nil))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .onAppear { ModernFont.registerIfNeeded() }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $photoItem, matching: .images)
        .task(id: photoItem) {
            await importSelectedPhoto(photoItem)
        }
        .alert(
            "Couldn't Open Photo",
            isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(photoError ?? "")
        }
    }

    // MARK: - Liquid Glass Drawer

    private func drawer(
        height: CGFloat,
        safeBottom: CGFloat,
        availableHeight: CGFloat,
        screenHeight: CGFloat
    ) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 24,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 24,
            style: .continuous
        )

        return VStack(spacing: 0) {
            drawerHandle(availableHeight: availableHeight, screenHeight: screenHeight)

            if chat == nil {
                studioTabBar
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let chat {
                        perChatControls(chat: chat)
                    } else {
                        globalControls
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, max(24, safeBottom + 16))
            }
            .id(chat == nil ? controlTab.rawValue : "per-chat")
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .diguesGlass(.panel, in: shape)
        .overlay {
            shape.strokeBorder(
                Color(hex: activePalette.border).opacity(0.65),
                lineWidth: hairline
            )
        }
        .clipShape(shape)
    }

    private func drawerHandle(availableHeight: CGFloat, screenHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color(hex: activePalette.tertiaryText).opacity(0.65))
                .frame(width: 36, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            let next: DrawerDetent = detent == .compact ? .medium : .compact
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                detent = next
                dragOffset = 0
            }
            DiguesHaptics.tap()
        }
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { value in
                    dragOffset = value.translation.height
                }
                .onEnded { value in
                    let baseHeight = detent.height(
                        availableHeight: availableHeight,
                        screenHeight: screenHeight
                    )
                    let projected = baseHeight - value.predictedEndTranslation.height
                    let target = DrawerDetent.nearest(
                        to: projected,
                        availableHeight: availableHeight,
                        screenHeight: screenHeight
                    )
                    let didChange = target != detent
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        detent = target
                        dragOffset = 0
                    }
                    if didChange {
                        DiguesHaptics.tap()
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Theme")
        .accessibilityAddTraits(.isButton)
    }

    private var studioTabBar: some View {
        HStack(spacing: 4) {
            ForEach(StudioControlTab.allCases) { tab in
                let isSelected = controlTab == tab
                Button {
                    guard controlTab != tab else { return }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        controlTab = tab
                    }
                    DiguesHaptics.tap()
                } label: {
                    Text(tab.title)
                        .font(DiguesTypography.themeThumbnailLabel)
                        .fontWeight(isSelected ? .semibold : .medium)
                        .foregroundStyle(
                            isSelected ? accentColor : Color(hex: activePalette.secondaryText)
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(accentColor.opacity(activeFlavour.isDark ? 0.22 : 0.14))
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(accentColor.opacity(0.45), lineWidth: hairline)
                                    }
                                    .matchedGeometryEffect(id: "studioTab", in: tabNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressDim)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background {
            Capsule()
                .fill(Color(hex: activePalette.surface).opacity(0.65))
                .overlay {
                    Capsule()
                        .strokeBorder(Color(hex: activePalette.border).opacity(0.65), lineWidth: hairline)
                }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Global Controls

    @ViewBuilder
    private var globalControls: some View {
        switch controlTab {
        case .theme:
            globalThemeTab
        case .bubbles:
            globalBubblesTab
        case .wallpaper:
            globalWallpaperTab
        case .style:
            globalStyleTab
        }
    }

    @ViewBuilder
    private var globalThemeTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text("Theme")
                    .diguesSectionHeaderStyle()
                    .textCase(.uppercase)
                    .foregroundStyle(Color(hex: activePalette.secondaryText))

                Spacer(minLength: 8)

                if resolvedModern.isCustomized || appearance.settings.modernWallpaperId != nil {
                    Button {
                        applyFamilyDefaultKit(resolvedModern.family)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Reset")
                                .font(DiguesTypography.themeThumbnailLabel)
                                .fontWeight(.semibold)
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            Capsule()
                                .fill(accentColor.opacity(activeFlavour.isDark ? 0.18 : 0.12))
                        }
                        .overlay {
                            Capsule()
                                .strokeBorder(accentColor.opacity(0.35), lineWidth: hairline)
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.pressDim)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 12) {
                themeFamilyGrid(selectedFamily: resolvedModern.family) { family in
                    selectGlobalFamily(family)
                }

                ModernModeSegmentedPicker(
                    selected: resolvedModern.mode,
                    palette: activePalette
                ) { newMode in
                    withAnimation(DiguesMotion.themeSwitch) {
                        appearance.updateModern { $0.mode = newMode }
                    }
                    DiguesHaptics.tap()
                }
            }
        }

        section("Accent") {
            surfaceCard {
                ModernAccentPickerView(
                    family: resolvedModern.family,
                    flavour: activeFlavour,
                    selectedThemeIndex: resolvedModern.selectedAccentIndex(for: activeFlavour),
                    customAccentHex: resolvedModern.customAccentHex,
                    rawSelectedRGB: resolvedModern.rawSelectedAccentRGB(for: activeFlavour),
                    onSelectThemeIndex: { index in
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.updateModern {
                                $0.accentIndex = index
                                $0.customAccentHex = nil
                            }
                        }
                        DiguesHaptics.tap()
                    },
                    onSelectCustomHex: { hex in
                        appearance.updateModern {
                            $0.customAccentHex = hex
                            $0.accentIndex = nil
                        }
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var globalBubblesTab: some View {
        let shapeColumns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2)
        let fillColumns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)

        section("Shape") {
            LazyVGrid(columns: shapeColumns, spacing: 12) {
                ForEach(Self.bubbleShapeOptions, id: \.self) { shape in
                    bubbleShapeCard(shape)
                }
            }
        }

        section("Fill") {
            LazyVGrid(columns: fillColumns, spacing: 10) {
                ForEach(Self.bubbleFillOptions, id: \.self) { fill in
                    bubbleFillCard(fill)
                }
            }
        }

        if resolvedModern.resolvedBubbleFill == .gradient {
            section("Gradient") {
                gradientPresetRow
            }
        }

        if resolvedModern.resolvedBubbleFill != .solid {
            let defaultSecondary = activeFlavour.palette.defaultSecondaryAccent
            let rawSecondary = resolvedModern.secondaryAccentHex ?? defaultSecondary
            let secondaryThemeIndex = rawSecondary.flatMap { resolvedModern.family.accents.firstIndex(of: $0) } ?? -1
            let secondaryCustomHex: UInt32? =
                if let explicit = resolvedModern.secondaryAccentHex {
                    explicit
                } else if secondaryThemeIndex < 0 {
                    rawSecondary
                } else {
                    nil
                }

            section("Second Accent") {
                surfaceCard {
                    ModernAccentPickerView(
                        family: resolvedModern.family,
                        flavour: activeFlavour,
                        selectedThemeIndex: secondaryThemeIndex,
                        customAccentHex: secondaryCustomHex,
                        rawSelectedRGB: rawSecondary ?? ModernThemeCatalog.shiftHueRGB(activeAccentHex, degrees: 26),
                        onSelectThemeIndex: { index in
                            let hex = resolvedModern.family.accents[index]
                            withAnimation(DiguesMotion.themeSwitch) {
                                appearance.updateModern {
                                    $0.secondaryAccentHex = hex == defaultSecondary ? nil : hex
                                }
                            }
                            DiguesHaptics.tap()
                        },
                        onSelectCustomHex: { hex in
                            appearance.updateModern {
                                $0.secondaryAccentHex = hex
                            }
                        }
                    )
                }
            }
        }
    }

    private var gradientPresetRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(ModernBubbleGradientPreset.all) { preset in
                    let isSelected =
                        resolvedModern.rawSelectedAccentRGB(for: activeFlavour) == preset.primaryHex
                        && resolvedModern.secondaryAccentHex == preset.secondaryHex
                    Button {
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.updateModern {
                                if let matchIndex = $0.family.accents.firstIndex(of: preset.primaryHex) {
                                    $0.accentIndex = matchIndex
                                    $0.customAccentHex = nil
                                } else {
                                    $0.customAccentHex = preset.primaryHex
                                    $0.accentIndex = nil
                                }
                                $0.secondaryAccentHex = preset.secondaryHex
                            }
                        }
                        DiguesHaptics.tap()
                    } label: {
                        VStack(spacing: 5) {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: preset.primaryHex), Color(hex: preset.secondaryHex)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(width: 34, height: 34)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.24), lineWidth: hairline)
                                }
                                .overlay {
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(accentColor, lineWidth: 2)
                                            .padding(-4)
                                    }
                                }
                                .padding(4)

                            Text(preset.localizedName)
                                .font(DiguesTypography.themeThumbnailLabel)
                                .fontWeight(isSelected ? .semibold : .regular)
                                .foregroundStyle(
                                    isSelected
                                        ? accentColor
                                        : Color(hex: activePalette.secondaryText)
                                )
                                .lineLimit(1)
                        }
                        .frame(minWidth: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                    .accessibilityLabel(preset.localizedName)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(hex: activePalette.surface).opacity(0.75))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(hex: activePalette.border).opacity(0.65), lineWidth: hairline)
        }
    }

    @ViewBuilder
    private var globalWallpaperTab: some View {
        section("Wallpaper") {
            VStack(alignment: .leading, spacing: 10) {
                globalWallpaperGrid
                if let match = matchingWallpaperSuggestion(forChat: nil) {
                    matchingColorsChip(primaryHex: match.primary, secondaryHex: match.secondary) {
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.updateModern {
                                if let matchIndex = $0.family.accents.firstIndex(of: match.primary) {
                                    $0.accentIndex = matchIndex
                                    $0.customAccentHex = nil
                                } else {
                                    $0.customAccentHex = match.primary
                                    $0.accentIndex = nil
                                }
                                if let secondary = match.secondary {
                                    $0.secondaryAccentHex = secondary
                                }
                            }
                        }
                        DiguesHaptics.tap()
                    }
                }
            }
        }

        if globalWallpaperPalette.patternId == "modern-grain" {
            section("Grain") {
                surfaceCard {
                    VStack(spacing: 8) {
                        HStack {
                            Text("Intensity")
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(Color(hex: activePalette.primaryText))
                            Spacer()
                            Text(activeGrain, format: .percent.precision(.fractionLength(0)))
                                .font(DiguesTypography.listRowDetail)
                                .monospacedDigit()
                                .foregroundStyle(Color(hex: activePalette.secondaryText))
                        }

                        Slider(
                            value: Binding(
                                get: { activeGrain },
                                set: { grainDraft = $0 }
                            ),
                            in: 0...1,
                            onEditingChanged: { editing in
                                if !editing {
                                    commitGrainDraft()
                                }
                            }
                        )
                        .tint(accentColor)
                        .task(id: grainDraft) {
                            guard grainDraft != nil else { return }
                            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                            commitGrainDraft()
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    @ViewBuilder
    private var globalStyleTab: some View {
        let iconColumns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)

        section("Font") {
            ModernFontFamilyPicker(
                selected: resolvedModern.resolvedFont,
                accent: accentColor,
                palette: activePalette
            ) { fontFamily in
                appearance.updateModern { $0.font = fontFamily == $0.family.defaultFont ? nil : fontFamily }
                DiguesHaptics.tap()
            }
        }

        section("Icons") {
            LazyVGrid(columns: iconColumns, spacing: 10) {
                ForEach(Self.iconStyleOptions, id: \.self) { style in
                    iconStyleCard(style)
                }
            }
        }
    }

    private func bubbleShapeCard(_ shapeOption: ModernBubbleShape) -> some View {
        let isSelected = resolvedModern.resolvedBubbleShape == shapeOption
        let title = bubbleShapeTitle(shapeOption)
        let metrics = bubblePreviewMetrics(for: shapeOption)

        return studioPreviewCard(title: title, isSelected: isSelected, height: 68) {
            VStack(alignment: .trailing, spacing: 2) {
                miniBubble(
                    shape: BubbleShape(
                        direction: .outgoing,
                        position: .first,
                        mainRadius: metrics.main,
                        auxiliaryRadius: metrics.aux,
                        tailWidth: metrics.tail
                    ),
                    fill: resolvedModern.resolvedBubbleFill
                )
                .frame(width: 58, height: 22)

                miniBubble(
                    shape: BubbleShape(
                        direction: .outgoing,
                        position: .last,
                        mainRadius: metrics.main,
                        auxiliaryRadius: metrics.aux,
                        tailWidth: metrics.tail
                    ),
                    fill: resolvedModern.resolvedBubbleFill
                )
                .frame(width: 82, height: 25)
            }
        } action: {
            withAnimation(DiguesMotion.themeSwitch) {
                appearance.updateModern {
                    $0.bubbleShape = shapeOption == $0.family.defaultBubbleShape ? nil : shapeOption
                }
            }
            DiguesHaptics.tap()
        }
    }

    private func bubbleFillCard(_ fillOption: ModernBubbleFill) -> some View {
        let isSelected = resolvedModern.resolvedBubbleFill == fillOption
        let title = bubbleFillTitle(fillOption)
        let metrics = bubblePreviewMetrics(for: resolvedModern.resolvedBubbleShape)

        return studioPreviewCard(title: title, isSelected: isSelected, height: 60) {
            miniBubble(
                shape: BubbleShape(
                    direction: .outgoing,
                    position: .standalone,
                    mainRadius: metrics.main,
                    auxiliaryRadius: metrics.aux,
                    tailWidth: metrics.tail
                ),
                fill: fillOption
            )
            .frame(width: 74, height: 30)
        } action: {
            withAnimation(DiguesMotion.themeSwitch) {
                appearance.updateModern {
                    $0.bubbleFill = fillOption == $0.family.defaultBubbleFill ? nil : fillOption
                }
            }
            DiguesHaptics.tap()
        }
    }

    private func iconStyleCard(_ styleOption: ModernIconStyle) -> some View {
        let isSelected = resolvedModern.resolvedIconStyle == styleOption
        let title = iconStyleTitle(styleOption)
        let icons: [(symbol: String, color: UInt32)] = [
            ("bell.badge.fill", 0xFF453A),
            ("paintbrush.fill", 0x0A84FF),
            ("lock.fill", 0x34C759),
        ]

        return studioPreviewCard(title: title, isSelected: isSelected, height: 58) {
            HStack(spacing: 6) {
                ForEach(icons, id: \.symbol) { item in
                    SettingsIconBadge(
                        systemName: item.symbol,
                        background: Color(hex: item.color),
                        size: 24
                    )
                    .environment(\.modernIconStyle, styleOption)
                    .environment(\.diguesTheme, activePreviewTheme)
                }
            }
        } action: {
            withAnimation(DiguesMotion.themeSwitch) {
                appearance.updateModern {
                    $0.iconStyle = styleOption == $0.family.defaultIconStyle ? nil : styleOption
                }
            }
            DiguesHaptics.tap()
        }
    }

    @ViewBuilder
    private func miniBubble(shape: BubbleShape, fill: ModernBubbleFill) -> some View {
        let previewBubbles = activeFlavour.theme(
            accentRGB: resolvedModern.accentOverrideRGB,
            secondaryAccentRGB: activeSecondaryAccentHex,
            bubbleFill: fill
        ).bubbles

        switch fill {
        case .solid:
            shape.fill(previewBubbles.outgoingFillColors.first ?? accentColor)
        case .gradient:
            shape.fill(
                LinearGradient(
                    colors: previewBubbles.outgoingFillColors,
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        case .outline:
            shape
                .fill(previewBubbles.outgoingFillColors.first ?? accentColor.opacity(0.10))
                .overlay {
                    shape.stroke(previewBubbles.outgoingStroke ?? accentColor, lineWidth: 1.75)
                }
        }
    }

    private func matchingWallpaperSuggestion(forChat chat: String?) -> (primary: UInt32, secondary: UInt32?)? {
        guard resolvedModern.family != .terminal, resolvedModern.family != .cyberpunk else { return nil }
        guard case .preset(let id) = appearance.settings.modernWallpaperChoice(forChat: chat),
            let preset = ModernWallpaperCatalog.preset(id: id),
            !preset.isAdaptive,
            let primary = preset.suggestedAccent
        else { return nil }
        let currentRaw = resolvedModern.rawSelectedAccentRGB(for: activeFlavour)
        if currentRaw == primary {
            if chat != nil || preset.suggestedSecondary == nil
                || resolvedModern.secondaryAccentHex == preset.suggestedSecondary
            {
                return nil
            }
        }
        return (primary, preset.suggestedSecondary)
    }

    private func matchingColorsChip(
        primaryHex: UInt32,
        secondaryHex: UInt32?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: primaryHex), Color(hex: secondaryHex ?? primaryHex)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 18, height: 18)
                    .overlay {
                        Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: hairline)
                    }

                Text("Use matching colors")
                    .font(DiguesTypography.listRowDetail)
                    .fontWeight(.medium)
                    .foregroundStyle(Color(hex: activePalette.primaryText))

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(hex: activePalette.surface).opacity(0.75))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(hex: activePalette.border).opacity(0.65), lineWidth: hairline)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.pressDim)
    }

    private func studioPreviewCard<Content: View>(
        title: String,
        isSelected: Bool,
        height: CGFloat,
        @ViewBuilder content: () -> Content,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Color(hex: activePalette.surface).opacity(0.75)
                        content()
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(hex: activePalette.border).opacity(0.65), lineWidth: hairline)
                    }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, accentColor)
                            .padding(4)
                    }
                }
                .padding(DiguesMetrics.Appearance.ringGap)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: 12 + DiguesMetrics.Appearance.ringGap,
                        style: .continuous
                    )
                    .strokeBorder(accentColor, lineWidth: DiguesMetrics.Appearance.ringWidth)
                    .opacity(isSelected ? 1 : 0)
                }

                Text(title)
                    .font(DiguesTypography.themeThumbnailLabel)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? accentColor : Color(hex: activePalette.primaryText))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func bubblePreviewMetrics(for shape: ModernBubbleShape) -> (main: CGFloat, aux: CGFloat, tail: CGFloat) {
        switch shape {
        case .rounded: (10, 4, 0)
        case .pill: (16, 7, 0)
        case .square: (4, 3, 0)
        case .classic: (12, 5, 6)
        }
    }

    private func bubbleShapeTitle(_ shape: ModernBubbleShape) -> String {
        switch shape {
        case .rounded: String(localized: "Rounded")
        case .pill: String(localized: "Pill")
        case .square: String(localized: "Square")
        case .classic: String(localized: "Classic")
        }
    }

    private func bubbleFillTitle(_ fill: ModernBubbleFill) -> String {
        switch fill {
        case .solid: String(localized: "Solid")
        case .gradient: String(localized: "Gradient")
        case .outline: String(localized: "Outline")
        }
    }

    private func iconStyleTitle(_ style: ModernIconStyle) -> String {
        switch style {
        case .colorful: String(localized: "Colorful")
        case .tinted: String(localized: "Tinted")
        case .monochrome: String(localized: "Monochrome")
        }
    }

    private static let bubbleShapeOptions: [ModernBubbleShape] = [.rounded, .pill, .square, .classic]
    private static let bubbleFillOptions: [ModernBubbleFill] = [.solid, .gradient, .outline]
    private static let iconStyleOptions: [ModernIconStyle] = [.colorful, .tinted, .monochrome]

    private var globalWallpaperGrid: some View {
        let currentChoice = appearance.settings.modernWallpaperChoice(forChat: nil)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 4)

        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(ModernWallpaperCatalog.all) { preset in
                let isSelected: Bool =
                    switch currentChoice {
                    case .inherit: preset.id == resolvedModern.family.defaultWallpaperId
                    case .none: preset.id == ModernWallpaperCatalog.noneId
                    case .preset(let id): id == preset.id
                    case .photo: false
                    }
                ModernWallpaperTile(
                    title: preset.localizedName,
                    isSelected: isSelected,
                    accent: accentColor
                ) {
                    ChatWallpaperView(
                        wallpaper: ModernWallpaperCatalog.palette(
                            forId: preset.id,
                            flavour: activeFlavour,
                            accentRGB: resolvedModern.accentOverrideRGB,
                            grainScale: resolvedModern.resolvedGrain
                        )
                    )
                } action: {
                    let nextChoice: ModernWallpaperChoice =
                        preset.id == ModernWallpaperCatalog.noneId ? .none : .preset(preset.id)
                    withAnimation(DiguesMotion.themeSwitch) {
                        appearance.setModernWallpaperChoice(nextChoice, chat: nil)
                    }
                    DiguesHaptics.tap()
                }
            }
        }
    }

    // MARK: - Per-Chat Controls

    @ViewBuilder
    private func perChatControls(chat: String) -> some View {
        section("Theme") {
            VStack(spacing: 12) {
                sameAsAppThemeCard(chat: chat)
                themeFamilyGrid(selectedFamily: chatStyle?.modernFamily) { family in
                    guard chatStyle?.modernFamily != family else { return }
                    withAnimation(DiguesMotion.themeSwitch) {
                        appearance.setChatModernTheme(family: family, accentIndex: nil, chat: chat)
                    }
                    DiguesHaptics.tap()
                }
            }
        }

        section("Accent") {
            surfaceCard {
                ModernAccentPickerView(
                    family: resolvedModern.family,
                    flavour: activeFlavour,
                    selectedThemeIndex: resolvedModern.selectedAccentIndex(for: activeFlavour),
                    customAccentHex: resolvedModern.customAccentHex,
                    rawSelectedRGB: resolvedModern.rawSelectedAccentRGB(for: activeFlavour),
                    onSelectThemeIndex: { index in
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.setChatModernTheme(
                                family: chatStyle?.modernFamily,
                                accentIndex: index,
                                customAccentHex: nil,
                                chat: chat
                            )
                        }
                        DiguesHaptics.tap()
                    },
                    onSelectCustomHex: { hex in
                        appearance.setChatModernTheme(
                            family: chatStyle?.modernFamily,
                            accentIndex: nil,
                            customAccentHex: hex,
                            chat: chat
                        )
                    }
                )
            }
        }

        section("Wallpaper") {
            VStack(alignment: .leading, spacing: 10) {
                perChatWallpaperSection(chat: chat)
                if let match = matchingWallpaperSuggestion(forChat: chat) {
                    matchingColorsChip(primaryHex: match.primary, secondaryHex: nil) {
                        // shortcut: only primary chat accent is written, upgrade when ChatStyle stores per-chat secondaryAccentHex.
                        let targetFamily = chatStyle?.modernFamily ?? resolvedModern.family
                        let matchedIndex = targetFamily.accents.firstIndex(of: match.primary)
                        withAnimation(DiguesMotion.themeSwitch) {
                            appearance.setChatModernTheme(
                                family: chatStyle?.modernFamily,
                                accentIndex: matchedIndex,
                                customAccentHex: matchedIndex == nil ? match.primary : nil,
                                chat: chat
                            )
                        }
                        DiguesHaptics.tap()
                    }
                }
            }
        }

        if hasChatOverrides {
            Button(role: .destructive) {
                withAnimation(DiguesMotion.themeSwitch) {
                    appearance.setChatModernTheme(family: nil, accentIndex: nil, chat: chat)
                    appearance.setModernWallpaperChoice(.inherit, chat: chat)
                }
                DiguesHaptics.tap()
            } label: {
                Text("Reset to App Default")
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.list.destructive)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.pressDim)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(hex: activePalette.surface).opacity(0.65))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(hex: activePalette.border).opacity(0.65), lineWidth: hairline)
            }
        }
    }

    private func sameAsAppThemeCard(chat: String) -> some View {
        let isSelected =
            chatStyle?.modernFamily == nil
            && chatStyle?.modernAccentIndex == nil
            && chatStyle?.modernCustomAccentHex == nil
        let leftPalette = globalModern.family.lightFlavour.palette
        let rightPalette = globalModern.family.darkFlavour.palette

        return Button {
            guard !isSelected else { return }
            withAnimation(DiguesMotion.themeSwitch) {
                appearance.setChatModernTheme(family: nil, accentIndex: nil, customAccentHex: nil, chat: chat)
            }
            DiguesHaptics.tap()
        } label: {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    Color(hex: leftPalette.canvas)
                    Color(hex: rightPalette.canvas)
                }
                .frame(width: 38, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
                }

                Text(String(localized: "Same as app (\(globalModern.family.localizedName))"))
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(
                        isSelected ? accentColor : Color(hex: activePalette.primaryText)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(DiguesTheme.textColor(over: [accentColor]), accentColor)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        isSelected
                            ? accentColor.opacity(0.14)
                            : Color(hex: activePalette.surface).opacity(0.65)
                    )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isSelected ? accentColor : Color(hex: activePalette.border).opacity(0.65),
                        lineWidth: isSelected ? 1.5 : hairline
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func perChatWallpaperSection(chat: String) -> some View {
        let currentChoice = appearance.settings.modernWallpaperChoice(forChat: chat)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)
        let isInheritSelected: Bool =
            if case .inherit = currentChoice { true } else { false }
        let isPhotoSelected: Bool =
            if case .photo = currentChoice { true } else { false }

        VStack(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 12) {
                ModernWallpaperTile(
                    title: String(localized: "Same as app"),
                    isSelected: isInheritSelected,
                    accent: accentColor
                ) {
                    ChatWallpaperView(wallpaper: globalWallpaperPalette)
                } action: {
                    selectChatWallpaper(.inherit, chat: chat)
                }

                ForEach(ModernWallpaperCatalog.all) { preset in
                    let isSelected: Bool =
                        switch currentChoice {
                        case .none: preset.id == ModernWallpaperCatalog.noneId
                        case .preset(let id): id == preset.id
                        case .inherit, .photo: false
                        }
                    ModernWallpaperTile(
                        title: preset.localizedName,
                        isSelected: isSelected,
                        accent: accentColor
                    ) {
                        ChatWallpaperView(
                            wallpaper: ModernWallpaperCatalog.palette(
                                forId: preset.id,
                                flavour: activeFlavour,
                                accentRGB: resolvedModern.accentOverrideRGB,
                                grainScale: resolvedModern.resolvedGrain
                            )
                        )
                    } action: {
                        let nextChoice: ModernWallpaperChoice =
                            preset.id == ModernWallpaperCatalog.noneId ? .none : .preset(preset.id)
                        selectChatWallpaper(nextChoice, chat: chat)
                    }
                }

                ModernWallpaperTile(
                    title: String(localized: "Photo"),
                    isSelected: isPhotoSelected,
                    accent: accentColor
                ) {
                    if case .photo(let background) = currentChoice,
                        let palette = photoPalette(for: background)
                    {
                        ChatWallpaperView(wallpaper: palette)
                    } else {
                        ZStack {
                            Color(hex: activePalette.surface)
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                    }
                } action: {
                    showingPhotoPicker = true
                }
            }

            if case .photo(let background) = currentChoice,
                case .photo(let file, let blurred, let dimmed) = background
            {
                surfaceCard {
                    VStack(spacing: 0) {
                        Toggle(
                            "Blurred",
                            isOn: Binding(
                                get: { blurred },
                                set: { newValue in
                                    selectChatWallpaper(
                                        .photo(.photo(file: file, blurred: newValue, dimmed: dimmed)),
                                        chat: chat
                                    )
                                }
                            )
                        )
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(Color(hex: activePalette.primaryText))
                        .tint(accentColor)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)

                        DiguesHairline()

                        Toggle(
                            "Dimmed",
                            isOn: Binding(
                                get: { dimmed },
                                set: { newValue in
                                    selectChatWallpaper(
                                        .photo(.photo(file: file, blurred: blurred, dimmed: newValue)),
                                        chat: chat
                                    )
                                }
                            )
                        )
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(Color(hex: activePalette.primaryText))
                        .tint(accentColor)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                    }
                }
            }
        }
    }

    // MARK: - Shared Section Helpers

    private func section<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .diguesSectionHeaderStyle()
                .textCase(.uppercase)
                .foregroundStyle(Color(hex: activePalette.secondaryText))
                .padding(.horizontal, 4)

            content()
        }
    }

    private func surfaceCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(hex: activePalette.surface).opacity(0.65))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(hex: activePalette.border).opacity(0.65), lineWidth: hairline)
            }
    }

    private func themeFamilyGrid(
        selectedFamily: ModernThemeFamily?,
        onSelect: @escaping (ModernThemeFamily) -> Void
    ) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(ModernThemeFamily.allCases) { family in
                ModernThemeFamilyCard(
                    family: family,
                    isSelected: selectedFamily == family,
                    accent: accentColor
                ) {
                    onSelect(family)
                }
            }
        }
    }

    // MARK: - Actions & Photo Import

    private func commitGrainDraft() {
        guard let committed = grainDraft else { return }
        appearance.updateModern { $0.wallpaperGrain = committed }
        grainDraft = nil
    }

    private func selectGlobalFamily(_ family: ModernThemeFamily) {
        let isDefaultKit =
            family == resolvedModern.family
            && !resolvedModern.isCustomized
            && appearance.settings.modernWallpaperId == nil
        guard !isDefaultKit else { return }
        applyFamilyDefaultKit(family)
    }

    private func applyFamilyDefaultKit(_ family: ModernThemeFamily) {
        grainDraft = nil
        withAnimation(DiguesMotion.themeSwitch) {
            appearance.updateModern { state in
                state.family = family
                state.accentIndex = nil
                state.customAccentHex = nil
                state.secondaryAccentHex = nil
                state.bubbleShape = nil
                state.bubbleFill = nil
                state.iconStyle = nil
                state.font = nil
                state.wallpaperGrain = nil
            }
            appearance.setModernWallpaperChoice(.inherit, chat: nil)
        }
        DiguesHaptics.tap()
    }

    private func selectChatWallpaper(_ choice: ModernWallpaperChoice, chat: String) {
        withAnimation(DiguesMotion.themeSwitch) {
            appearance.setModernWallpaperChoice(choice, chat: chat)
        }
        DiguesHaptics.tap()
    }

    private var globalWallpaperPalette: DiguesTheme.WallpaperPalette {
        let accentRGB = resolvedModern.accentOverrideRGB
        let grainScale = activeGrain
        switch appearance.settings.modernWallpaperChoice(forChat: nil) {
        case .inherit:
            return ModernWallpaperCatalog.palette(
                forId: resolvedModern.family.defaultWallpaperId,
                flavour: activeFlavour,
                accentRGB: accentRGB,
                grainScale: grainScale
            )
        case .none:
            return ModernWallpaperCatalog.palette(
                forId: ModernWallpaperCatalog.noneId,
                flavour: activeFlavour,
                accentRGB: accentRGB,
                grainScale: grainScale
            )
        case .preset(let id):
            return ModernWallpaperCatalog.palette(
                forId: id,
                flavour: activeFlavour,
                accentRGB: accentRGB,
                grainScale: grainScale
            )
        case .photo(let background):
            return photoPalette(for: background)
                ?? ModernWallpaperCatalog.palette(
                    forId: nil,
                    flavour: activeFlavour,
                    accentRGB: accentRGB,
                    grainScale: grainScale
                )
        }
    }

    private func photoPalette(for background: ChatBackground) -> DiguesTheme.WallpaperPalette? {
        guard case .photo(let file, let blurred, let dimmed) = background,
            let image = appearance.photo(named: file)
        else { return nil }
        return DiguesTheme.WallpaperPalette(
            kind: .photo(image, blurred: blurred, dimmed: dimmed),
            baseBackground: Color(hex: activePalette.canvas),
            meshColors: [Color(hex: activePalette.canvas)],
            patternIntensity: 0
        )
    }

    private func importSelectedPhoto(_ item: PhotosPickerItem?) async {
        guard let chat, let item else { return }
        defer { if photoItem == item { photoItem = nil } }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw CocoaError(.fileReadUnknown)
            }
            try Task.checkCancellation()
            let file = try await appearance.importPhoto(data)
            guard !Task.isCancelled, photoItem == item else {
                appearance.discardPhotos([file])
                return
            }
            let background = ChatBackground.photo(file: file, blurred: false, dimmed: activeFlavour.isDark)
            do {
                try await appearance.persistPhoto(in: background)
            } catch {
                appearance.discardPhotos([file])
                throw error
            }
            guard !Task.isCancelled, photoItem == item else {
                appearance.discardPhotos([file])
                return
            }
            selectChatWallpaper(.photo(background), chat: chat)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, photoItem == item else { return }
            photoError = error.localizedDescription
        }
    }

    private func clampedHeight(
        base: CGFloat,
        dragOffset: CGFloat,
        minHeight: CGFloat,
        maxHeight: CGFloat
    ) -> CGFloat {
        let raw = base - dragOffset
        if raw < minHeight {
            return max(
                140,
                minHeight + DiguesMotion.rubberBandingOffset(raw - minHeight, range: 60, coefficient: 0.35)
            )
        }
        if raw > maxHeight {
            return maxHeight
                + DiguesMotion.rubberBandingOffset(raw - maxHeight, range: 60, coefficient: 0.35)
        }
        return raw
    }
}

// MARK: - Drawer Detents

private enum DrawerDetent: CaseIterable {
    case compact
    case medium
    case expanded

    func height(availableHeight: CGFloat, screenHeight: CGFloat) -> CGFloat {
        let maxExpanded = max(240, min(availableHeight - 12, screenHeight * 0.75))
        switch self {
        case .compact:
            return min(260, maxExpanded)
        case .medium:
            return min(430, maxExpanded)
        case .expanded:
            return max(min(430, maxExpanded), min(640, maxExpanded))
        }
    }

    static func nearest(to height: CGFloat, availableHeight: CGFloat, screenHeight: CGFloat) -> DrawerDetent {
        allCases.min {
            abs($0.height(availableHeight: availableHeight, screenHeight: screenHeight) - height)
                < abs($1.height(availableHeight: availableHeight, screenHeight: screenHeight) - height)
        } ?? .medium
    }
}

// MARK: - Studio Control Tabs

enum StudioControlTab: String, CaseIterable, Identifiable {
    case theme
    case bubbles
    case wallpaper
    case style

    var id: String { rawValue }

    var title: String {
        switch self {
        case .theme: String(localized: "Theme")
        case .bubbles: String(localized: "Bubbles")
        case .wallpaper: String(localized: "Wallpaper")
        case .style: String(localized: "Style")
        }
    }
}

// MARK: - Navigation Title Helper

private struct ChatThemeTitleModifier: ViewModifier {
    let isPerChat: Bool

    func body(content: Content) -> some View {
        if isPerChat {
            content.navigationTitle("Chat Theme")
        } else {
            content
        }
    }
}
