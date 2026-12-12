import SwiftUI

struct PhotoMarkup: View {
    private enum Mode { case draw, sticker, text }
    private enum Tool: String, CaseIterable {
        case pen = "Pen", arrow = "Arrow", marker = "Marker", neon = "Neon", blur = "Blur", eraser = "Eraser"
        var label: LocalizedStringKey {
            switch self {
            case .pen: "Pen"
            case .arrow: "Arrow"
            case .marker: "Marker"
            case .neon: "Neon"
            case .blur: "Blur"
            case .eraser: "Eraser"
            }
        }
        var initialWidth: CGFloat {
            switch self {
            case .pen, .arrow: 0.012;
            case .neon: 0.021;
            case .marker: 0.045;
            case .blur, .eraser: 0.08
            }
        }
        var initialColor: Color {
            switch self {
            case .pen: .red;
            case .arrow: .orange;
            case .marker: .yellow;
            case .neon: .green;
            default: .white
            }
        }
    }

    private struct Mark: Identifiable {
        let id = UUID()
        var points: [CGPoint]
        var text: String?
        var sticker: UIImage?
        var tool = Tool.pen
        var font = Font.Design.default
        var framed = false
        let color: Color
        var width: CGFloat
        var rotation: Angle = .zero
    }

    let image: UIImage
    let finish: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.draw
    @State private var marks: [Mark] = []
    @State private var redo: [Mark] = []
    @State private var stroke: Mark?
    @State private var color = Color.red
    @State private var tool = Tool.pen
    @State private var sizes: [Tool: CGFloat] = [:]
    @State private var colors: [Tool: Color] = [:]
    @State private var stickerSheet = false
    @State private var emojiTab = true
    @State private var font = Font.Design.default
    @State private var framed = false
    @State private var dragMark: UUID?
    @State private var selectedMark: UUID?
    @State private var initialWidth: CGFloat?
    @State private var initialRotation: Angle?
    @State private var stickerError = false
    @State private var text = ""
    @State private var writing = false
    @FocusState private var textFocused: Bool

    var body: some View {
        VStack {
            HStack {
                Button {
                    if let last = marks.popLast() { redo.append(last) }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(marks.isEmpty).accessibilityLabel("Undo")
                Button {
                    if let last = redo.popLast() { marks.append(last) }
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(redo.isEmpty).accessibilityLabel("Redo")
                Spacer()
                Button("Clear All") {
                    redo = marks.reversed(); marks = []
                }.disabled(marks.isEmpty)
            }.padding(.horizontal)
            GeometryReader { proxy in
                let scale = min(proxy.size.width / image.size.width, proxy.size.height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                artwork(size)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { drag in
                            guard !writing else { return }
                            if stroke == nil && dragMark == nil {
                                dragMark =
                                    marks.last(where: { mark in
                                        guard mark.text != nil || mark.sticker != nil, let p = mark.points.first else {
                                            return false
                                        }
                                        return hypot(
                                            p.x * size.width - drag.startLocation.x, p.y * size.height - drag.startLocation.y)
                                            < 44
                                    })?.id
                            }
                            if let dragMark, let index = marks.firstIndex(where: { $0.id == dragMark }) {
                                selectedMark = dragMark
                                marks[index].points = [normalized(drag.location, size)]
                                return
                            }
                            guard mode == .draw else { return }
                            let point = normalized(drag.location, size)
                            if stroke == nil {
                                stroke = Mark(points: [point], tool: tool, color: color, width: sizes[tool] ?? tool.initialWidth)
                            }
                            stroke?.points.append(point)
                        }.onEnded { drag in
                            defer { dragMark = nil }
                            if let stroke {
                                marks.append(stroke)
                                self.stroke = nil
                                redo = []
                            } else if mode != .draw,
                                let index = marks.lastIndex(where: { mark in
                                    guard let anchor = mark.points.first, mark.text != nil else { return false }
                                    return hypot(
                                        anchor.x * size.width - drag.startLocation.x,
                                        anchor.y * size.height - drag.startLocation.y) < 70
                                })
                            {
                                marks[index].points = [normalized(drag.location, size)]
                            }
                        }
                    )
                    .simultaneousGesture(
                        MagnifyGesture().onChanged { gesture in
                            guard let index = marks.firstIndex(where: { $0.id == selectedMark }) else { return }
                            let start = initialWidth ?? marks[index].width
                            initialWidth = start
                            marks[index].width = min(1.5, max(0.025, start * gesture.magnification))
                        }.onEnded { _ in initialWidth = nil }
                    )
                    .simultaneousGesture(
                        RotateGesture().onChanged { gesture in
                            guard let index = marks.firstIndex(where: { $0.id == selectedMark }) else { return }
                            let start = initialRotation ?? marks[index].rotation
                            initialRotation = start
                            marks[index].rotation = start + gesture.rotation
                        }.onEnded { _ in initialRotation = nil }
                    )
                    .overlay {
                        if mode == .text && writing {
                            Color.black.opacity(0.45).allowsHitTesting(false)
                            TextField("Text", text: $text, axis: .vertical)
                                .focused($textFocused).onAppear { textFocused = true }.multilineTextAlignment(.center)
                                .font(.system(.title, design: font, weight: .bold)).foregroundStyle(color)
                                .padding(6).background(
                                    framed ? (color == .black ? Color.white : .black) : .clear,
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .fixedSize(horizontal: false, vertical: true).padding(.horizontal)
                        }
                    }
                    .overlay(alignment: .leading) {
                        if mode == .draw {
                            Slider(
                                value: Binding(get: { sizes[tool] ?? tool.initialWidth }, set: { sizes[tool] = $0 }),
                                in: 0.003...0.12
                            ).tint(.white).frame(width: 108).rotationEffect(.degrees(-90))
                                .frame(width: 20, height: 108).accessibilityLabel("Thickness")
                        }
                    }
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            if mode == .text {
                HStack {
                    ColorPicker("Text", selection: $color)
                        .labelsHidden()
                    Button {
                        framed.toggle()
                    } label: {
                        Image(systemName: framed ? "a.square.fill" : "a.square")
                    }
                    .accessibilityLabel("Text")
                    Menu {
                        Button {
                            font = .default
                        } label: {
                            Text(verbatim: "San Francisco")
                        }
                        Button {
                            font = .serif
                        } label: {
                            Text(verbatim: "New York")
                        }
                        Button {
                            font = .monospaced
                        } label: {
                            Text(verbatim: "SF Mono")
                        }
                    } label: {
                        Image(systemName: "textformat")
                    }.accessibilityLabel("Font")
                    Spacer()
                    Button {
                        if writing { insertText() } else { writing = true }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }.accessibilityLabel("Add")
                }.padding(.horizontal)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 2) {
                        ForEach(Tool.allCases, id: \.self) { brush in
                            Button {
                                colors[tool] = color
                                tool = brush
                                color = colors[brush] ?? brush.initialColor
                            } label: {
                                ZStack(alignment: .top) {
                                    Image("MarkupTool" + brush.rawValue).resizable()
                                    if brush != .eraser {
                                        Image("MarkupTool" + brush.rawValue + "Tip").resizable()
                                            .renderingMode(brush == .blur ? .original : .template)
                                            .foregroundStyle(colors[brush] ?? brush.initialColor)
                                    }
                                }.frame(width: 32, height: 141)
                                    .offset(y: tool == brush ? 0 : 13)
                                    .frame(maxWidth: .infinity).frame(height: 76, alignment: .top).clipped()
                            }.accessibilityLabel(brush.label)
                        }
                    }.frame(maxWidth: 300)
                    HStack(spacing: 8) {
                        ColorPicker("Draw", selection: $color).labelsHidden()
                        ForEach([Color.white, .black, .red, .orange, .yellow, .green, .blue, .purple], id: \.self) { ink in
                            Button {
                                color = ink
                            } label: {
                                Circle().fill(ink).strokeBorder(color == ink ? .white : .gray, lineWidth: color == ink ? 3 : 1)
                                    .frame(width: 24, height: 24)
                            }.accessibilityLabel(Text(ink.description))
                        }
                    }
                }
            }
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.glassEffect().accessibilityLabel("Cancel")
                Spacer()
                Picker("Edit", selection: $mode) {
                    Text("Draw").tag(Mode.draw)
                    Text("Sticker").tag(Mode.sticker)
                    Text("Text").tag(Mode.text)
                }.pickerStyle(.segmented).frame(maxWidth: 240)
                Spacer()
                Button {
                    if !text.isEmpty { insertText() }
                    if !marks.isEmpty {
                        let renderer = ImageRenderer(content: artwork(image.size))
                        renderer.scale = image.scale
                        if let edited = renderer.uiImage { finish(edited) }
                    }
                    dismiss()
                } label: {
                    Image(systemName: "checkmark").frame(width: 44, height: 44)
                }
                .glassEffect(.regular.tint(.blue)).accessibilityLabel("Done")
            }.padding(.horizontal)
        }
        .onChange(of: color) { _, value in colors[tool] = value }
        .sheet(isPresented: $stickerSheet, onDismiss: { mode = .draw }) {
            VStack {
                Picker("Sticker", selection: $emojiTab) {
                    Text("Emoji").tag(true)
                    Text("Stickers").tag(false)
                }.pickerStyle(.segmented).padding(.horizontal)
                if emojiTab {
                    EmojiPage { emoji in
                        add(emoji); stickerSheet = false
                    }
                } else {
                    StickerPage(addingToPhoto: true, chatStickers: []) { url, _ in
                        Task {
                            if let image = await Self.sticker(url) {
                                marks.append(Mark(points: [CGPoint(x: 0.5, y: 0.5)], sticker: image, color: .white, width: 0.25))
                                redo = []
                                selectedMark = marks.last?.id
                                stickerSheet = false
                            } else {
                                stickerError = true
                            }
                        }
                    }.task { await StickerLibrary.shared.reload().value }
                }
            }.padding(.top, 16).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                .alert("Couldn't send", isPresented: $stickerError) {
                    Button("OK") {}
                } message: {
                    Text("The attachment could not be prepared. Try again.")
                }
        }
        .onChange(of: mode) { _, value in
            if !text.isEmpty { insertText() }
            writing = value == .text
            stickerSheet = value == .sticker
        }
        .background(.black).foregroundStyle(.white).preferredColorScheme(.dark)
    }

    @concurrent private static func sticker(_ url: URL) async -> UIImage? {
        if url.pathExtension.lowercased() == StickerLibrary.lottieExtension {
            return await LottieSticker.firstFrame(url.path, side: 1024)
        }
        return UIImage.downsampled(contentsOfFile: url.path, maxPixelSize: 1024)
    }

    private func normalized(_ point: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x / size.width)), y: min(1, max(0, point.y / size.height)))
    }

    private func add(_ value: String) {
        marks.append(
            Mark(
                points: [CGPoint(x: 0.5, y: 0.5)], text: value, font: font, framed: mode == .text && framed, color: color,
                width: 0.09))
        selectedMark = marks.last?.id
        redo = []
    }

    private func insertText() {
        guard !text.isEmpty else { return }
        add(text)
        text = ""
        writing = false
    }

    private func artwork(_ size: CGSize) -> some View {
        Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
            .overlay {
                Canvas { context, bounds in
                    for mark in marks + [stroke].compactMap({ $0 }) {
                        let points = mark.points.map { CGPoint(x: $0.x * bounds.width, y: $0.y * bounds.height) }
                        guard var first = points.first else { continue }
                        var context = context
                        if mark.sticker != nil || mark.text != nil {
                            context.translateBy(x: first.x, y: first.y)
                            context.rotate(by: mark.rotation)
                            first = .zero
                        }
                        if let sticker = mark.sticker {
                            let side = mark.width * bounds.width
                            let scale = side / max(sticker.size.width, sticker.size.height)
                            let w = sticker.size.width * scale, h = sticker.size.height * scale
                            context.draw(
                                Image(uiImage: sticker), in: CGRect(x: first.x - w / 2, y: first.y - h / 2, width: w, height: h))
                        } else if let text = mark.text {
                            let label = context.resolve(
                                Text(verbatim: text).font(
                                    .system(size: mark.width * bounds.width, weight: .bold, design: mark.font)
                                ).foregroundStyle(mark.color))
                            if mark.framed {
                                let measured = label.measure(in: bounds)
                                context.fill(
                                    Path(
                                        roundedRect: CGRect(
                                            x: first.x - measured.width / 2 - 3, y: first.y - measured.height / 2,
                                            width: measured.width + 6, height: measured.height), cornerRadius: 4),
                                    with: .color(mark.color == .black ? .white : .black))
                            }
                            context.draw(label, at: first)
                        } else {
                            var path = Path()
                            path.move(to: first)
                            for point in points.dropFirst() { path.addLine(to: point) }
                            let line = mark.width * bounds.width
                            let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
                            var ink = context
                            switch mark.tool {
                            case .eraser: ink.blendMode = .destinationOut
                            case .blur:
                                ink.clip(to: path.strokedPath(style))
                                ink.addFilter(.blur(radius: bounds.width * 0.02))
                                ink.draw(Image(uiImage: image), in: CGRect(origin: .zero, size: bounds))
                                continue
                            case .marker: ink.opacity = 0.55
                            case .neon: ink.addFilter(.shadow(color: mark.color, radius: line))
                            case .arrow:
                                if let last = points.last,
                                    let tail = points.dropLast().last(where: { hypot(last.x - $0.x, last.y - $0.y) > line })
                                {
                                    let angle = atan2(last.y - tail.y, last.x - tail.x)
                                    for delta in [-0.55, 0.55] {
                                        path.move(to: last)
                                        path.addLine(
                                            to: CGPoint(
                                                x: last.x - cos(angle + delta) * line * 4,
                                                y: last.y - sin(angle + delta) * line * 4))
                                    }
                                }
                            case .pen: break
                            }
                            ink.stroke(path, with: .color(mark.color), style: style)
                            if mark.tool == .neon {
                                context.stroke(
                                    path, with: .color(.white),
                                    style: StrokeStyle(lineWidth: line * 0.35, lineCap: .round, lineJoin: .round))
                            }
                        }
                    }
                }
            }.clipped()
    }
}
