import SwiftUI

/// Split light/dark theme family swatch card with 4-color accent bar, selection ring, and title.
struct ModernThemeFamilyCard: View {
    let family: ModernThemeFamily
    let title: String
    let isSelected: Bool
    let accent: Color
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    private static let swatchHeight: CGFloat = 58
    private static let swatchRadius: CGFloat = 12

    init(
        family: ModernThemeFamily,
        title: String? = nil,
        isSelected: Bool,
        accent: Color,
        action: @escaping () -> Void
    ) {
        self.family = family
        self.title = title ?? family.localizedName
        self.isSelected = isSelected
        self.accent = accent
        self.action = action
    }

    var body: some View {
        let leftPalette = family.lightFlavour.palette
        let rightPalette = family.darkFlavour.palette
        let barAccents = Array(family.accents.prefix(4))

        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            halfSwatch(palette: leftPalette, accentHex: leftPalette.defaultAccent)
                            halfSwatch(palette: rightPalette, accentHex: rightPalette.defaultAccent)
                        }
                        HStack(spacing: 0) {
                            ForEach(barAccents, id: \.self) { hex in
                                Color(hex: hex)
                            }
                        }
                        .frame(height: 7)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.swatchHeight)
                    .clipShape(RoundedRectangle(cornerRadius: Self.swatchRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Self.swatchRadius, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
                    }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(DiguesTheme.textColor(over: [accent]), accent)
                            .padding(4)
                    }
                }
                .padding(DiguesMetrics.Appearance.ringGap)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: Self.swatchRadius + DiguesMetrics.Appearance.ringGap,
                        style: .continuous
                    )
                    .strokeBorder(accent, lineWidth: DiguesMetrics.Appearance.ringWidth)
                    .opacity(isSelected ? 1 : 0)
                }

                Text(title)
                    .font(DiguesTypography.themeThumbnailLabel)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? accent : theme.list.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func halfSwatch(palette: ModernFlavourPalette, accentHex: UInt32) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color(hex: palette.canvas)
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color(hex: palette.incomingBubble))
                    .frame(width: 18, height: 7)
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color(hex: accentHex).opacity(0.35))
                    .frame(width: 22, height: 7)
            }
            .padding(5)
        }
    }
}

/// Multi-palette accent picker with localized swatch names and a native custom `ColorPicker` circle.
struct ModernAccentPickerView: View {
    let family: ModernThemeFamily
    let flavour: ModernThemeFlavour
    let selectedThemeIndex: Int
    let customAccentHex: UInt32?
    let rawSelectedRGB: UInt32
    let onSelectThemeIndex: (Int) -> Void
    let onSelectCustomHex: (UInt32) -> Void

    @State private var selectedPalette: ModernAccentPalette

    init(
        family: ModernThemeFamily,
        flavour: ModernThemeFlavour,
        selectedThemeIndex: Int,
        customAccentHex: UInt32?,
        rawSelectedRGB: UInt32,
        onSelectThemeIndex: @escaping (Int) -> Void,
        onSelectCustomHex: @escaping (UInt32) -> Void
    ) {
        self.family = family
        self.flavour = flavour
        self.selectedThemeIndex = selectedThemeIndex
        self.customAccentHex = customAccentHex
        self.rawSelectedRGB = rawSelectedRGB
        self.onSelectThemeIndex = onSelectThemeIndex
        self.onSelectCustomHex = onSelectCustomHex

        _selectedPalette = State(initialValue: Self.preferredPalette(for: customAccentHex, family: family))
    }

    private static func preferredPalette(
        for customHex: UInt32?,
        family: ModernThemeFamily
    ) -> ModernAccentPalette {
        guard let customHex else { return .theme }
        return ModernAccentPalette.allCases.first { palette in
            palette != .theme && palette.options(for: family).contains { $0.rgb == customHex }
        } ?? .theme
    }

    private var currentOptions: [AccentOption] {
        selectedPalette.options(for: family)
    }

    private var isCustomOutsideAllPalettes: Bool {
        guard let customAccentHex else { return false }
        return !ModernAccentPalette.allCases.contains { palette in
            palette.options(for: family).contains { $0.rgb == customAccentHex }
        }
    }

    private var customColorBinding: Binding<Color> {
        let currentHex = rawSelectedRGB
        return Binding(
            get: { Color(hex: currentHex) },
            set: { newColor in
                let hex = newColor.rgbHex
                guard hex != currentHex else { return }
                onSelectCustomHex(hex)
            }
        )
    }

    var body: some View {
        let activeAccent = Color(hex: flavour.resolvedAccentHex(accentRGB: rawSelectedRGB))
        let activePalette = flavour.resolvedPalette(accentRGB: rawSelectedRGB)
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(ModernAccentPalette.allCases) { palette in
                        let isSelected = selectedPalette == palette
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                selectedPalette = palette
                            }
                            DiguesHaptics.tap()
                        } label: {
                            Text(palette.localizedName)
                                .font(DiguesTypography.themeThumbnailLabel)
                                .fontWeight(isSelected ? .semibold : .medium)
                                .foregroundStyle(
                                    isSelected
                                        ? activeAccent
                                        : Color(hex: activePalette.secondaryText)
                                )
                                .padding(.horizontal, 12)
                                .frame(minHeight: 30)
                                .background {
                                    Capsule()
                                        .fill(
                                            isSelected
                                                ? activeAccent.opacity(flavour.isDark ? 0.22 : 0.14)
                                                : Color(hex: activePalette.elevatedSurface).opacity(0.6)
                                        )
                                }
                                .overlay {
                                    Capsule()
                                        .strokeBorder(
                                            isSelected ? activeAccent.opacity(0.6) : .clear,
                                            lineWidth: 1
                                        )
                                }
                        }
                        .buttonStyle(.pressDim)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
            }
            .scrollIndicators(.hidden)

            HStack(spacing: 2) {
                ForEach(Array(currentOptions.enumerated()), id: \.element.rgb) { index, option in
                    let resolvedHex = flavour.resolvedAccentHex(accentRGB: option.rgb)
                    let isSelected =
                        if selectedPalette == .theme {
                            (customAccentHex == nil && selectedThemeIndex == index)
                                || customAccentHex == option.rgb
                        } else {
                            customAccentHex == option.rgb
                                || (customAccentHex == nil && selectedThemeIndex < 0 && rawSelectedRGB == option.rgb)
                        }
                    Button {
                        if selectedPalette == .theme {
                            onSelectThemeIndex(index)
                        } else {
                            onSelectCustomHex(option.rgb)
                        }
                    } label: {
                        AccentCircle(color: Color(hex: resolvedHex), isSelected: isSelected)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                    .accessibilityLabel(Text(option.name))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                customColorButton
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .onChange(of: family) { _, newFamily in
            selectedPalette = Self.preferredPalette(for: customAccentHex, family: newFamily)
        }
        .onChange(of: customAccentHex) { _, newHex in
            if newHex == nil, selectedThemeIndex >= 0 {
                selectedPalette = .theme
            }
        }
    }

    private var customColorButton: some View {
        let isCustomActive = isCustomOutsideAllPalettes
        let swatchColor = Color(hex: flavour.resolvedAccentHex(accentRGB: rawSelectedRGB))
        let wheelGradient = AngularGradient(
            colors: [
                Color(hex: 0xFF3B30),
                Color(hex: 0xFF9500),
                Color(hex: 0xFFCC00),
                Color(hex: 0x34C759),
                Color(hex: 0x00C7BE),
                Color(hex: 0x007AFF),
                Color(hex: 0x5856D6),
                Color(hex: 0xAF52DE),
                Color(hex: 0xFF2D55),
                Color(hex: 0xFF3B30),
            ],
            center: .center
        )
        return ZStack {
            if isCustomActive {
                ZStack {
                    Circle()
                        .strokeBorder(wheelGradient, lineWidth: DiguesMetrics.Appearance.ringWidth)
                    Circle()
                        .fill(swatchColor)
                        .frame(
                            width: DiguesMetrics.Appearance.accentInnerSize,
                            height: DiguesMetrics.Appearance.accentInnerSize
                        )
                }
                .frame(
                    width: DiguesMetrics.Appearance.accentCircleSize,
                    height: DiguesMetrics.Appearance.accentCircleSize
                )
            } else {
                Circle()
                    .fill(wheelGradient)
                    .overlay {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [.white.opacity(0.65), .white.opacity(0.0)],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: DiguesMetrics.Appearance.accentCircleSize * 0.48
                                )
                            )
                    }
                    .overlay {
                        Circle()
                            .strokeBorder(.primary.opacity(0.14), lineWidth: 0.75)
                    }
                    .frame(
                        width: DiguesMetrics.Appearance.accentCircleSize,
                        height: DiguesMetrics.Appearance.accentCircleSize
                    )
            }

            ColorPicker("", selection: customColorBinding, supportsOpacity: false)
                .labelsHidden()
                .opacity(0.02)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .accessibilityLabel(Text("Custom color"))
                .accessibilityAddTraits(isCustomActive ? .isSelected : [])
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

/// Rounded wallpaper preview tile with selection checkmark, ring, and localized label.
struct ModernWallpaperTile<Content: View>: View {
    let title: String
    let isSelected: Bool
    let accent: Color
    @ViewBuilder let content: Content
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    private let tileHeight: CGFloat = 92
    private let tileRadius: CGFloat = 12

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    content
                        .frame(maxWidth: .infinity)
                        .frame(height: tileHeight)
                        .clipShape(RoundedRectangle(cornerRadius: tileRadius, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                                .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
                        }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(DiguesTheme.textColor(over: [accent]), accent)
                            .padding(5)
                    }
                }
                .padding(DiguesMetrics.Appearance.ringGap)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: tileRadius + DiguesMetrics.Appearance.ringGap,
                        style: .continuous
                    )
                    .strokeBorder(accent, lineWidth: DiguesMetrics.Appearance.ringWidth)
                    .opacity(isSelected ? 1 : 0)
                }

                Text(title)
                    .font(DiguesTypography.themeThumbnailLabel)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? accent : theme.list.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Live-updating SwiftUI segmented control so mode, theme and font changes update immediately
/// without mutating global `UISegmentedControl.appearance()`.
struct ModernSegmentedPicker<Option: Hashable>: View {
    let options: [Option]
    let selected: Option
    let palette: ModernFlavourPalette
    let title: (Option) -> String
    let onSelect: (Option) -> Void

    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = selected == option
                Button {
                    guard option != selected else { return }
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(DiguesFont(size: 13, weight: isSelected ? .semibold : .medium, scalesWithDynamicType: false))
                        .foregroundStyle(Color(hex: isSelected ? palette.primaryText : palette.secondaryText))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color(hex: palette.elevatedSurface))
                                    .overlay {
                                        if palette.bordered {
                                            Capsule().strokeBorder(Color(hex: palette.border), lineWidth: 0.75)
                                        }
                                    }
                                    .matchedGeometryEffect(id: "modern-segment", in: selectionNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background {
            Capsule()
                .fill(Color(hex: palette.canvas).opacity(0.55))
                .overlay {
                    Capsule()
                        .strokeBorder(Color(hex: palette.border).opacity(0.65), lineWidth: 0.75)
                }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: selected)
    }
}

/// Live-updating SwiftUI segmented control for System / Light / Dark / OLED.
struct ModernModeSegmentedPicker: View {
    let selected: ModernThemeMode
    let palette: ModernFlavourPalette
    let onSelect: (ModernThemeMode) -> Void

    var body: some View {
        ModernSegmentedPicker(
            options: ModernThemeMode.allCases,
            selected: selected,
            palette: palette,
            title: \.localizedName,
            onSelect: onSelect
        )
    }
}

/// Four-up horizontal font family picker shared by Appearance and Theme Studio.
struct ModernFontFamilyPicker: View {
    let selected: ModernFontFamily
    let accent: Color
    let palette: ModernFlavourPalette
    let onSelect: (ModernFontFamily) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ModernFontFamily.allCases) { fontFamily in
                FontFamilyChip(
                    fontFamily: fontFamily,
                    isSelected: selected == fontFamily,
                    accent: accent,
                    palette: palette
                ) {
                    onSelect(fontFamily)
                }
            }
        }
    }
}

private struct FontFamilyChip: View {
    let fontFamily: ModernFontFamily
    let isSelected: Bool
    let accent: Color
    let palette: ModernFlavourPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(verbatim: "Aa")
                    .font(Font(ModernFont.uiFont(size: 22, weight: .semibold, family: fontFamily)))
                    .foregroundStyle(isSelected ? accent : Color(hex: palette.primaryText))
                labelView
                    .font(DiguesTypography.themeThumbnailLabel)
                    .foregroundStyle(isSelected ? accent : Color(hex: palette.secondaryText))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isSelected
                            ? accent.opacity(0.14)
                            : Color(hex: palette.surface).opacity(0.65)
                    )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? accent : Color(hex: palette.border).opacity(0.65),
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
            }
        }
        .buttonStyle(.pressDim)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var labelView: some View {
        switch fontFamily {
        case .inter: Text(verbatim: "Inter")
        case .system: Text("System")
        case .rounded: Text("Rounded")
        case .monospaced: Text("Monospaced")
        }
    }

    private var accessibilityTitle: String {
        switch fontFamily {
        case .inter: "Inter"
        case .system: String(localized: "System")
        case .rounded: String(localized: "Rounded")
        case .monospaced: String(localized: "Monospaced")
        }
    }
}
