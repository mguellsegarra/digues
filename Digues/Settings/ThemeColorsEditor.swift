import SwiftUI

struct ThemePaint: Codable, Equatable {
    var accent: UInt32?
    var background: ChatBackground?
    var messages: [UInt32]?

    init(_ settings: AppearanceSettings, preset: DiguesThemePreset) {
        let key = settings.themeKey(preset)
        accent = settings.accents[key]
        background = settings.backgrounds[key]
        messages = settings.messageColors?[key]
    }

    func apply(changesFrom original: Self, to settings: inout AppearanceSettings, preset: DiguesThemePreset) {
        let key = settings.themeKey(preset)
        if accent != original.accent { settings.accents[key] = accent }
        if background != original.background { settings.backgrounds[key] = background }
        if messages != original.messages {
            var colors = settings.messageColors ?? [:]
            colors[key] = messages
            settings.messageColors = colors.isEmpty ? nil : colors
        }
    }

    @MainActor func preview(_ settings: AppearanceSettings, preset: DiguesThemePreset, store: AppearanceStore) -> DiguesTheme {
        var settings = settings
        apply(changesFrom: Self(settings, preset: preset), to: &settings, preset: preset)
        return settings.theme(preset, photo: store.photo(named:))
    }
}

struct ThemeColorsEditor: View {
    private enum Part: CaseIterable {
        case background, accent, messages

        var title: LocalizedStringKey {
            switch self {
            case .background: "Background"
            case .accent: "Accent"
            case .messages: "Messages"
            }
        }
    }

    let preset: DiguesThemePreset
    let base: AppearanceSettings
    let onSave: (ThemePaint) -> Void
    @State private var draft: ThemePaint
    @State private var part = Part.background
    @State private var slot = 0
    @State private var choosingPattern = false
    @State private var hexText = ""
    @FocusState private var editingHex: Bool
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.dismiss) private var dismiss

    init(preset: DiguesThemePreset, base: AppearanceSettings, initial: ThemePaint, onSave: @escaping (ThemePaint) -> Void) {
        self.preset = preset
        self.base = base
        self.onSave = onSave
        _draft = State(initialValue: initial)
    }

    private var theme: DiguesTheme { draft.preview(base, preset: preset, store: appearance) }

    var body: some View {
        let palette = theme
        VStack(spacing: 0) {
            Picker("Edit Color", selection: $part) {
                ForEach(Part.allCases, id: \.self) { part in Text(part.title).tag(part) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 350)
            .padding(.horizontal, 16)
            .padding(.top, 12)

            AppearanceConversation()
                .messageAppearance(MessageAppearanceStore.shared.appearance)
                .frame(maxHeight: .infinity)
                .environment(\.diguesTheme, palette)

            Button("Pattern", systemImage: "circle.grid.3x3.fill") { choosingPattern = true }
                .buttonStyle(.glass)
                .padding(.vertical, 6)
                .opacity(part == .background ? 1 : 0)
                .disabled(part != .background)
                .accessibilityHidden(part != .background)
            colorControls(palette)
        }
        .background { ChatWallpaperView(wallpaper: palette.wallpaper) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 24) {
                Button("Cancel") { dismiss() }
                    .frame(maxWidth: .infinity)
                Button("Set") {
                    onSave(draft)
                    dismiss()
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(ThemeEditorButtonStyle())
            .padding(.horizontal, 28)
            .padding(.vertical, 8)
        }
        .tint(palette.accent)
        .onChange(of: part) {
            slot = 0
            editingHex = false
        }
        .sheet(isPresented: $choosingPattern) {
            patternPicker(palette)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func colorControls(_ palette: DiguesTheme) -> some View {
        let stops = colors(palette)
        let index = min(slot, stops.count - 1)
        let hex = stops[index]
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                if part != .accent {
                    HStack(spacing: 2) {
                        ForEach(stops.indices, id: \.self) { i in
                            Button {
                                slot = i
                                editingHex = false
                            } label: {
                                Circle().fill(Color(hex: stops[i]))
                                    .overlay { Circle().strokeBorder(.primary.opacity(i == index ? 1 : 0.2), lineWidth: 2) }
                                    .frame(width: 26, height: 26)
                            }
                            .accessibilityLabel("Color \(i + 1)")
                            .accessibilityAddTraits(i == index ? .isSelected : [])
                        }
                    }
                    .padding(6)
                    .glassEffect(in: .capsule)
                }
                TextField("Hex Color", text: $hexText)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($editingHex)
                    .onSubmit { editingHex = false }
                    .onChange(of: hexText) {
                        guard editingHex, let value = Self.hexValue(hexText) else { return }
                        set(value, palette: palette)
                    }
                    .onChange(of: hex, initial: true) {
                        if !editingHex { hexText = String(format: "#%06X", hex) }
                    }
                    .onChange(of: editingHex) { if !editingHex { hexText = String(format: "#%06X", hex) } }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .glassEffect(in: .capsule)
                if part != .accent, stops.count < 4 {
                    Button("Add Color", systemImage: "plus") {
                        setStops(stops + [hex], wallpaper: palette.wallpaper)
                        slot = stops.count
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                }
                if part != .accent, stops.count > 1 {
                    Button("Remove Color", systemImage: "minus") {
                        var remaining = stops
                        remaining.remove(at: index)
                        slot = min(index, remaining.count - 1)
                        setStops(remaining, wallpaper: palette.wallpaper)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 8)
            ThemeColorField(hex: hex) { value in
                editingHex = false
                set(value, palette: palette)
            }
            .id(part)
        }
    }

    private static func hexValue(_ text: String) -> UInt32? {
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(digits, radix: 16)
    }

    private func colors(_ palette: DiguesTheme) -> [UInt32] {
        switch part {
        case .accent: return [palette.accent.rgbHex]
        case .messages:
            return palette.bubbles.outgoingFillColors.isEmpty
                ? [palette.bubbles.outgoingFill.rgbHex] : palette.bubbles.outgoingFillColors.map(\.rgbHex)
        case .background:
            switch palette.wallpaper.kind {
            case .solid, .photo: return [palette.wallpaper.baseBackground.rgbHex]
            case .gradient, .meshWithPattern:
                let colors = Array(palette.wallpaper.meshColors.prefix(4)).map(\.rgbHex)
                return colors.isEmpty ? [palette.wallpaper.baseBackground.rgbHex] : colors
            }
        }
    }

    private func set(_ hex: UInt32, palette: DiguesTheme) {
        switch part {
        case .accent: draft.accent = hex
        case .messages, .background:
            var stops = colors(palette)
            stops[min(slot, stops.count - 1)] = hex
            setStops(stops, wallpaper: palette.wallpaper)
        }
    }

    private func setStops(_ values: [UInt32], wallpaper: DiguesTheme.WallpaperPalette) {
        guard let first = values.first else { return }
        if part == .messages {
            draft.messages = values
        } else if wallpaper.kind == .meshWithPattern {
            draft.background = .pattern(id: wallpaper.patternId, colors: values, intensity: wallpaper.patternIntensity)
        } else {
            draft.background = values.count == 1 ? .solid(first) : .gradient(colors: values)
        }
    }

    private func patternPicker(_ palette: DiguesTheme) -> some View {
        let wallpaper = palette.wallpaper
        let colors = colors(palette)
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach([nil] + WallpaperPattern.available.map(Optional.some), id: \.self) { id in
                    let background: ChatBackground =
                        id.map {
                            .pattern(
                                id: $0, colors: colors,
                                intensity: wallpaper.kind == .meshWithPattern
                                    ? wallpaper.patternIntensity : (preset.isDark ? -0.5 : 0.5))
                        } ?? (colors.count == 1 ? .solid(colors[0]) : .gradient(colors: colors))
                    Button {
                        draft.background = background
                        choosingPattern = false
                    } label: {
                        ChatWallpaperView(wallpaper: background.palette(over: wallpaper) { _ in nil })
                            .aspectRatio(0.9, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 12))
                    }
                    .accessibilityLabel(id.map(WallpaperPattern.label(for:)) ?? String(localized: "No Pattern"))
                }
            }
            .padding(16)
        }
    }
}

struct ThemeEditorButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DiguesTypography.primaryButton)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .glassEffect(.regular.interactive(), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A hue/saturation plane above a brightness track. Retain the hue at white or black while dragging.
private struct ThemeColorField: View {
    let hex: UInt32
    let change: (UInt32) -> Void
    @State private var hue: CGFloat
    @State private var saturation: CGFloat
    @State private var brightness: CGFloat

    init(hex: UInt32, change: @escaping (UInt32) -> Void) {
        self.hex = hex
        self.change = change
        let hsb = Self.components(hex)
        _hue = State(initialValue: hsb.h)
        _saturation = State(initialValue: hsb.s)
        _brightness = State(initialValue: hsb.b)
    }

    private static func components(_ hex: UInt32) -> (h: CGFloat, s: CGFloat, b: CGFloat) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
        UIColor(Color(hex: hex)).getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        return (h, s, b)
    }

    private var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let spectrum = (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) }
                LinearGradient(colors: spectrum, startPoint: .leading, endPoint: .trailing)
                    .overlay { LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .bottom) }
                    .overlay {
                        Circle().fill(color).strokeBorder(.white, lineWidth: 3)
                            .shadow(radius: 1).frame(width: 28, height: 28)
                            .position(x: 14 + hue * (geo.size.width - 28), y: 14 + (1 - saturation) * (geo.size.height - 28))
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged {
                            hue = min(1, max(0, ($0.location.x - 14) / max(1, geo.size.width - 28)))
                            saturation = 1 - min(1, max(0, ($0.location.y - 14) / max(1, geo.size.height - 28)))
                            change(color.rgbHex)
                        })
            }
            .frame(minHeight: 68, idealHeight: 142, maxHeight: 154)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Color")
            .accessibilityValue(String(format: "#%06X", hex))
            .accessibilityAdjustableAction { direction in
                hue = (hue + (direction == .increment ? 1.0 / 24 : 23.0 / 24)).truncatingRemainder(dividingBy: 1)
                change(color.rgbHex)
            }
            GeometryReader { geo in
                let inset: CGFloat = 16
                let width = max(1, geo.size.width - 2 * inset)
                let x = inset + width * (1 - brightness)
                ZStack {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color(hue: hue, saturation: saturation, brightness: 1), .black],
                                startPoint: .leading, endPoint: .trailing)
                        )
                        .frame(width: width, height: 34)
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 7))
                        .position(x: x, y: 4)
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.system(size: 7))
                        .position(x: x, y: geo.size.height - 4)
                }
                .foregroundStyle(.black)
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged {
                        brightness = 1 - min(1, max(0, ($0.location.x - inset) / width))
                        change(color.rgbHex)
                    })
            }
            .background(.white)
            .frame(height: 52)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Brightness")
            .accessibilityValue(Double(brightness).formatted(.percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                brightness = min(1, max(0, brightness + (direction == .increment ? 0.05 : -0.05)))
                change(color.rgbHex)
            }
        }
        .clipShape(.rect(cornerRadius: 20))
        .onChange(of: hex) {
            guard hex != color.rgbHex else { return }
            let hsb = Self.components(hex)
            if hsb.s > 0 && hsb.b > 0 { hue = hsb.h }
            if hsb.b > 0 { saturation = hsb.s }
            brightness = hsb.b
        }
    }
}
