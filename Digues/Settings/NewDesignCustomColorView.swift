// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
import SwiftUI

struct NewDesignCustomColorView: View {
    let chat: String?
    let author: String
    let editing: NewDesignCustomChatColor?

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tabRouter) private var router

    private enum Mode: Int, CaseIterable, Identifiable {
        case solid = 0
        case gradient = 1

        var id: Int { rawValue }
    }

    private enum ActiveStop {
        case first
        case second
    }

    @State private var mode: Mode
    @State private var activeStop: ActiveStop = .second
    @State private var hue1: Double
    @State private var sat1: Double
    @State private var hue2: Double
    @State private var sat2: Double
    @State private var angleRadians: Double
    @State private var draggingStop: ActiveStop?

    init(chat: String?, author: String, editing: NewDesignCustomChatColor?) {
        self.chat = chat
        self.author = author
        self.editing = editing

        switch editing?.setting {
        case .solidColor(let hex):
            let hs = NewDesignColorSpectrum.hueAndSaturation(from: hex)
            _mode = State(initialValue: .solid)
            _hue1 = State(initialValue: 0.58)
            _sat1 = State(initialValue: 0.8)
            _hue2 = State(initialValue: hs.hueAlpha)
            _sat2 = State(initialValue: hs.saturationAlpha)
            _angleRadians = State(initialValue: 0)
        case .gradient(let c1, let c2, let angle):
            let hs1 = NewDesignColorSpectrum.hueAndSaturation(from: c1)
            let hs2 = NewDesignColorSpectrum.hueAndSaturation(from: c2)
            _mode = State(initialValue: .gradient)
            _hue1 = State(initialValue: hs1.hueAlpha)
            _sat1 = State(initialValue: hs1.saturationAlpha)
            _hue2 = State(initialValue: hs2.hueAlpha)
            _sat2 = State(initialValue: hs2.saturationAlpha)
            _angleRadians = State(initialValue: angle)
        case nil:
            _mode = State(initialValue: .solid)
            _hue1 = State(initialValue: 0.82)
            _sat1 = State(initialValue: 0.85)
            _hue2 = State(initialValue: 0.58)
            _sat2 = State(initialValue: 0.85)
            _angleRadians = State(initialValue: 0)
        }
    }

    private var color1Hex: UInt32 {
        NewDesignColorSpectrum.rgbHex(hueAlpha: hue1, saturationAlpha: sat1)
    }

    private var color2Hex: UInt32 {
        NewDesignColorSpectrum.rgbHex(hueAlpha: hue2, saturationAlpha: sat2)
    }

    private var draftSetting: ColorOrGradientSetting {
        switch mode {
        case .solid:
            .solidColor(color2Hex)
        case .gradient:
            .gradient(color1: color1Hex, color2: color2Hex, angleRadians: angleRadians)
        }
    }

    private var activeHueBinding: Binding<Double> {
        Binding(
            get: {
                (mode == .gradient && activeStop == .first) ? hue1 : hue2
            },
            set: { newValue in
                if mode == .gradient && activeStop == .first {
                    hue1 = newValue
                } else {
                    hue2 = newValue
                }
            }
        )
    }

    private var activeSaturationBinding: Binding<Double> {
        Binding(
            get: {
                (mode == .gradient && activeStop == .first) ? sat1 : sat2
            },
            set: { newValue in
                if mode == .gradient && activeStop == .first {
                    sat1 = newValue
                } else {
                    sat2 = newValue
                }
            }
        )
    }

    private var activeHueValue: Double {
        (mode == .gradient && activeStop == .first) ? hue1 : hue2
    }

    private var previewTheme: DiguesTheme {
        appearance.settings.previewNewDesignChatTheme(
            isDark: colorScheme == .dark,
            chat: chat,
            previewColor: draftSetting,
            photo: appearance.photo(named:))
    }

    var body: some View {
        List {
            Section {
                Picker("Custom Color", selection: $mode) {
                    Text("Solid Color").tag(Mode.solid)
                    Text("Gradient").tag(Mode.gradient)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }

            Section {
                previewWithOptionalKnobs
                    .clipShape(ConcentricRectangle())
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }

            Section {
                SpectrumSlider(value: activeHueBinding, colors: Self.hueGradientStops)
                    .padding(.vertical, 6)
            } header: {
                Text("Hue")
            }

            Section {
                SpectrumSlider(value: activeSaturationBinding, colors: saturationGradientStops(hue: activeHueValue))
                    .padding(.vertical, 6)
            } header: {
                Text("Saturation")
            }
        }
        .appearanceList(topInset: 12)
        .navigationTitle("Custom Color")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { close() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    save()
                }
                .fontWeight(.semibold)
            }
        }
    }

    private var previewWithOptionalKnobs: some View {
        NewDesignBubblesPreview(author: author, previewTheme: previewTheme)
            .padding(.vertical, mode == .gradient ? 18 : 0)
            .background { ChatWallpaperView(wallpaper: previewTheme.wallpaper) }
            .overlay {
                if mode == .gradient {
                    GeometryReader { geo in
                        let positions = Self.knobPositions(in: geo.size, angleRadians: angleRadians)
                        ZStack {
                            Path { path in
                                path.move(to: positions.p1)
                                path.addLine(to: positions.p2)
                            }
                            .stroke(Color.black.opacity(0.18), lineWidth: 3)

                            Path { path in
                                path.move(to: positions.p1)
                                path.addLine(to: positions.p2)
                            }
                            .stroke(Color.white, lineWidth: 1.5)

                            gradientKnob(hex: color1Hex, isSelected: activeStop == .first)
                                .position(positions.p1)
                                .onTapGesture { activeStop = .first }
                                .gesture(dragGesture(for: .first, in: geo.size))

                            gradientKnob(hex: color2Hex, isSelected: activeStop == .second)
                                .position(positions.p2)
                                .onTapGesture { activeStop = .second }
                                .gesture(dragGesture(for: .second, in: geo.size))
                        }
                    }
                }
            }
    }

    private func gradientKnob(hex: UInt32, isSelected: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 44, height: 44)
                .overlay {
                    Circle().strokeBorder(Color.white, lineWidth: isSelected ? 1 : 2)
                }
                .shadow(color: .black.opacity(0.30), radius: 4, y: 2)

            Circle()
                .strokeBorder(isSelected ? Color.white : Color.black.opacity(0.12), lineWidth: isSelected ? 4 : 1)
                .frame(width: isSelected ? 52 : 46, height: isSelected ? 52 : 46)
        }
        .frame(width: 52, height: 52)
        .contentShape(Circle())
    }

    private func dragGesture(for stop: ActiveStop, in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if draggingStop == nil {
                    draggingStop = stop
                    activeStop = stop
                }
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                var dx = value.location.x - center.x
                var dy = -(value.location.y - center.y)
                if stop == .second {
                    dx = -dx
                    dy = -dy
                }
                guard abs(dx) > 1 || abs(dy) > 1 else { return }
                angleRadians = atan2(dx, dy)
            }
            .onEnded { _ in
                draggingStop = nil
            }
    }

    private static func knobPositions(in size: CGSize, angleRadians: Double) -> (p1: CGPoint, p2: CGPoint) {
        let inset: CGFloat = 30
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        guard rect.width > 0, rect.height > 0 else {
            let mid = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            return (mid, mid)
        }
        let ux = sin(angleRadians)
        let uy = -cos(angleRadians)
        let maxDim = max(rect.width, rect.height)
        let ox = ux * maxDim
        let oy = uy * maxDim
        let scaleX = abs(ox) > 0 ? (rect.width * 0.5) / abs(ox) : .greatestFiniteMagnitude
        let scaleY = abs(oy) > 0 ? (rect.height * 0.5) / abs(oy) : .greatestFiniteMagnitude
        let scale = min(scaleX, scaleY)
        let vx = ox * scale
        let vy = oy * scale
        let cx = rect.midX
        let cy = rect.midY
        return (CGPoint(x: cx + vx, y: cy + vy), CGPoint(x: cx - vx, y: cy - vy))
    }

    private static let hueGradientStops: [Color] = (0...24).map { idx in
        Color(hex: NewDesignColorSpectrum.rgbHex(hueAlpha: Double(idx) / 24.0, saturationAlpha: 1.0))
    }

    private func saturationGradientStops(hue: Double) -> [Color] {
        [
            Color(hex: NewDesignColorSpectrum.rgbHex(hueAlpha: hue, saturationAlpha: 0.0)),
            Color(hex: NewDesignColorSpectrum.rgbHex(hueAlpha: hue, saturationAlpha: 1.0)),
        ]
    }

    private func save() {
        let saved: NewDesignCustomChatColor
        if let editing {
            saved = NewDesignCustomChatColor(id: editing.id, setting: draftSetting, createdAt: editing.createdAt)
        } else {
            saved = NewDesignCustomChatColor(setting: draftSetting)
        }
        appearance.upsertNewDesignCustomColor(saved)
        if let chat {
            appearance.updateNewDesignChat(chat) {
                $0.chatColor = .custom(saved.id)
                $0.inlineCustomColor = nil
            }
        } else {
            appearance.updateNewDesign {
                $0.chatColor = .custom(saved.id)
                $0.inlineCustomColor = nil
            }
        }
        DiguesHaptics.tap()
        close()
    }

    private func close() {
        if let router {
            router.pop()
        } else {
            dismiss()
        }
    }
}

private struct SpectrumSlider: View {
    @Binding var value: Double
    let colors: [Color]

    private let knobDiameter: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let maxX = max(0, geo.size.width - knobDiameter)
            let clamped = min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 24)

                Circle()
                    .fill(Color.white)
                    .frame(width: knobDiameter, height: knobDiameter)
                    .shadow(color: .black.opacity(0.30), radius: 4, y: 2)
                    .offset(x: clamped * maxX)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let width = max(1, geo.size.width)
                        value = min(max(gesture.location.x / width, 0), 1)
                    }
            )
        }
        .frame(height: knobDiameter)
    }
}
