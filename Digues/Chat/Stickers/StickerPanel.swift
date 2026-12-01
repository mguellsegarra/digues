import SwiftUI

/// The sticker pane that takes the keyboard's place: pack icons on top, five stickers a row under a header per pack,
/// and Emoji / Stickers tabs at the bottom. A tap sends; a long press previews the sticker with Send and Remove.
struct StickerPanel: View {
    let theme: DiguesTheme
    let onSend: (Sticker) -> Void
    let onEmoji: () -> Void
    private let library = StickerLibrary.shared
    @State private var visiblePack: String?

    var body: some View {
        VStack(spacing: 0) {
            packStrip
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(library.packs) { pack in
                        section(pack).id(pack.name)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
            .scrollPosition(id: $visiblePack, anchor: .top)
            .scrollIndicators(.hidden)
            tabs
        }
        .environment(\.diguesTheme, theme)
        .tint(theme.accent)
    }

    private var selectedPack: String? { visiblePack ?? library.packs.first?.name }

    private var packStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(library.packs) { pack in
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { visiblePack = pack.name }
                    } label: {
                        StickerThumbnail(path: pack.stickers.first.map(library.path))
                            .frame(width: 28, height: 28)
                            .padding(3)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(pack.name == selectedPack ? 0.1 : 0)))
                    }
                    .buttonStyle(.pressDim)
                    .accessibilityLabel(pack.name)
                }
            }
            .padding(.horizontal, 14)
        }
        .scrollIndicators(.hidden)
        .frame(height: 40)
    }

    private func section(_ pack: StickerPack) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pack.name.uppercased())
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(height: 24)
                .padding(.horizontal, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 2) {
                ForEach(pack.stickers) { sticker in
                    cell(sticker)
                }
            }
        }
    }

    private func cell(_ sticker: Sticker) -> some View {
        Button {
            StickerFlight.launch(sticker)
            onSend(sticker)
        } label: {
            StickerThumbnail(path: library.path(sticker))
                .aspectRatio(1, contentMode: .fit)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: {
                    StickerFlight.frames[sticker.id] = $0
                }
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
        .contextMenu {
            Button("Send", systemImage: "paperplane") { onSend(sticker) }
            Button("Remove from Stickers", systemImage: "trash", role: .destructive) {
                Task { await library.remove(sticker) }
            }
        } preview: {
            VStack(spacing: 18) {
                if !sticker.emoji.isEmpty { Text(sticker.emoji).font(.system(size: 32)) }
                StickerThumbnail(path: library.path(sticker)).frame(width: 180, height: 180)
            }
            .padding(12)
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            tab("Emoji", selected: false, action: onEmoji)
            tab("Stickers", selected: true) {}
        }
        .padding(3)
        .diguesGlassPill()
        .padding(.vertical, 4)
    }

    private func tab(_ title: LocalizedStringKey, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? theme.accent : .secondary)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Capsule().fill(Color.primary.opacity(selected ? 0.08 : 0)))
        }
        .buttonStyle(.pressDim)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A sticker sent from the panel flies from its cell to its row. The keyboard window sits above the app, so the copy
/// flies in a window of its own above the keyboard, and the row shows when it lands.
@MainActor enum StickerFlight {
    /// Screen frames of the panel's cells, by sticker; not observed, so scrolling updates no view.
    static var frames: [String: CGRect] = [:]
    private static var origin: (frame: CGRect, path: String, at: ContinuousClock.Instant)?
    private static var window: UIWindow?

    static func launch(_ sticker: Sticker) {
        origin = frames[sticker.id].map { ($0, StickerLibrary.shared.path(sticker), .now) }
    }

    /// Flies the sticker sent within the last two seconds onto `target` (screen coordinates); false when there is none,
    /// and the row then shows as usual. Each take-off is used once.
    static func fly(to target: CGRect, over view: UIView, arrived: @escaping () -> Void) -> Bool {
        defer { origin = nil }
        guard let origin, ContinuousClock.now - origin.at < .seconds(2), let scene = view.window?.windowScene,
            let image = BubbleImageCache.cached(origin.path)?.image
        else { return false }
        window?.isHidden = true
        let overlay = UIWindow(windowScene: scene)
        // Just above the keyboard's window level.
        overlay.windowLevel = UIWindow.Level(rawValue: 10_000_001)
        overlay.isUserInteractionEnabled = false
        let copy = UIImageView(image: image)
        copy.contentMode = .scaleAspectFit
        copy.frame = origin.frame
        overlay.addSubview(copy)
        overlay.isHidden = false
        window = overlay
        let duration = DiguesHistoryMotion.sendDuration
        UIView.animate(withDuration: duration, delay: 0, options: .curveEaseInOut) { copy.frame = target }
        // A timer, not the animation's completion, lands it: completions can be dropped.
        Task {
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            arrived()
            UIView.animate(withDuration: 0.14) { copy.alpha = 0 }
            do { try await Task.sleep(for: .seconds(0.14)) } catch { return }
            if window === overlay {
                overlay.isHidden = true
                window = nil
            }
        }
        return true
    }
}

/// A sticker's first frame, fitted; warm entries show in the first frame.
struct StickerThumbnail: View {
    let path: String?
    @State private var entry: BubbleImageCache.Entry?

    init(path: String?) {
        self.path = path
        _entry = State(initialValue: path.flatMap(BubbleImageCache.cached))
    }

    var body: some View {
        Group {
            if let image = BubbleImageCache.entry(entry, for: path)?.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .task(id: path) {
            guard let path, entry?.file != path else { return }
            let loaded = await BubbleImageCache.load(path, isVideo: false)
            if !Task.isCancelled { entry = loaded }
        }
    }
}
