import SwiftUI
import UniformTypeIdentifiers

/// One pack in Settings: rename it, set the emoji each sticker stands for, delete stickers.
struct StickerPackView: View {
    @State private var name: String
    @State private var renaming = false
    @State private var newName = ""
    @State private var choosingEmoji: Sticker?
    @State private var emoji = ""
    @AppStorage(MediaPreferences.largeEmoji) private var largeEmoji = true
    @Environment(\.diguesTheme) private var theme
    private let library = StickerLibrary.shared

    init(pack: StickerPack) { _name = State(initialValue: pack.name) }

    private var stickers: [Sticker] { library.packs.first { $0.name == name }?.stickers ?? [] }

    var body: some View {
        ScrollView {
            if let pack = library.packs.first(where: { $0.name == name }),
                library.animatedEmojiPack == name || StickerLibrary.isAnimatedEmojiPack(pack)
            {
                Toggle(
                    isOn: Binding(
                        get: { library.animatedEmojiPack == name },
                        set: { library.setAnimatedEmojiPack($0 ? name : nil) })
                ) {
                    Text("Use for Animated Emoji").font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.list.primaryText)
                }
                .tint(theme.list.switchOn)
                .disabled(!largeEmoji)
                .padding(.horizontal, DiguesMetrics.List.insetGroupedMargin)
                .frame(minHeight: DiguesMetrics.List.rowMinHeight)
                .background(
                    theme.list.blockCardBackground,
                    in: .rect(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius)
                )
                .padding([.horizontal, .top], DiguesMetrics.List.insetGroupedMargin)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(stickers) { sticker in
                    Menu {
                        Button("Set Emoji…", systemImage: "face.smiling") {
                            emoji = sticker.emoji
                            choosingEmoji = sticker
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            Task { await library.remove(sticker) }
                        }
                    } label: {
                        StickerThumbnail(path: library.path(sticker))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(alignment: .bottomTrailing) {
                                if !sticker.emoji.isEmpty { Text(sticker.emoji).font(DiguesTypography.listRowTitle) }
                            }
                    }
                    .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
                }
            }
            .padding(DiguesMetrics.List.insetGroupedMargin)
        }
        .background(theme.list.blocksBackground)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Rename") {
                newName = name
                renaming = true
            }
        }
        .alert("Rename Pack", isPresented: $renaming) {
            TextField("Pack name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        }
        .alert(
            "Sticker Emoji", isPresented: Binding(get: { choosingEmoji != nil }, set: { if !$0 { choosingEmoji = nil } }),
            presenting: choosingEmoji
        ) { sticker in
            TextField("Emoji", text: $emoji)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                // The emoji is part of the file name, so path separators can't be in it.
                let clean = emoji.trimmingCharacters(in: .whitespaces).filter { $0 != "/" && $0 != "_" && $0 != "\\" }
                Task { await library.setEmoji(clean, for: sticker) }
            }
        } message: { _ in
            Text("The emoji this sticker stands for.")
        }
    }

    private func rename() {
        guard let pack = library.packs.first(where: { $0.name == name }), let clean = Sticker.sanitizedPack(newName)
        else { return }
        Task {
            await library.rename(pack, to: clean)
            // Its bubbles no longer hold the old name.
            StickerPackInstall.shared.removed(packNamed: pack.name)
            name = clean
        }
    }
}

extension View {
    /// Picks sticker images, Lottie stickers or a folder of them (such as Parla's unzipped sticker download) to import.
    func importingStickers(isPresented: Binding<Bool>, onImported: @escaping (Int) -> Void = { _ in }) -> some View {
        let lottie = UTType(importedAs: "dev.ondori.digues.lottie-sticker")
        return fileImporter(
            isPresented: isPresented, allowedContentTypes: [.image, lottie, .folder], allowsMultipleSelection: true
        ) {
            result in
            switch result {
            case .success(let urls):
                Task {
                    let added = await StickerLibrary.shared.importFiles(urls, into: String(localized: "Imported"))
                    onImported(added)
                }
            case .failure: break
            }
        }
    }
}
