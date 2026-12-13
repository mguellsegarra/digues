import Chatmail
import SwiftUI

extension View {
    /// Keeps a received sticker: picks an existing pack, or names a new one.
    func addingSticker(_ message: Binding<ChatMessage?>, actions: ChatActions) -> some View {
        modifier(StickerAdding(message: message, actions: actions))
    }
}

private struct StickerAdding: ViewModifier {
    @Binding var message: ChatMessage?
    let actions: ChatActions
    @State private var choosingPack: ChatMessage?
    @State private var namingPack: ChatMessage?
    @State private var newPack = ""
    @State private var error: String?
    /// A pack already holding the tapped sticker: shown with its remove button instead of the add menu.
    @State private var ownedPack: StickerPack?
    /// A sticker sent from a named pack the receiver lacks: added to a pack of that name in one tap.
    @State private var namedSticker: NamedSticker?
    @State private var lookup: Task<Void, Never>?
    private let library = StickerLibrary.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: message?.id) { _, _ in
                guard let message else { return }
                self.message = nil
                lookup?.cancel()
                lookup = Task {
                    // The library may not have been read yet in this chat.
                    await library.reload().value
                    let pack = if let file = message.file { await library.pack(holding: file) } else { StickerPack?.none }
                    guard !Task.isCancelled else { return }
                    if let pack {
                        ownedPack = pack
                    } else if let file = message.file, let named = message.fileName.flatMap(Sticker.init(fileName:)),
                        let pack = StickerPackInstall.packName(named.pack)
                    {
                        namedSticker = NamedSticker(message: message, file: file, pack: pack)
                    } else if library.packs.isEmpty {
                        name(message)
                    } else {
                        choosingPack = message
                    }
                }
            }
            .onDisappear { lookup?.cancel() }
            .sheet(item: $ownedPack) { OwnedStickerPackSheet(pack: $0, actions: actions) }
            .sheet(item: $namedSticker) { named in
                NamedStickerSheet(sticker: named) { add(named.message, to: named.pack) }
            }
            .confirmationDialog(
                "Add to Stickers", isPresented: Binding(get: { choosingPack != nil }, set: { if !$0 { choosingPack = nil } }),
                titleVisibility: .visible, presenting: choosingPack
            ) { message in
                ForEach(library.packs) { pack in
                    Button(pack.name) { add(message, to: pack.name) }
                }
                Button("New Pack…") { name(message) }
            }
            .alert(
                "New Pack", isPresented: Binding(get: { namingPack != nil }, set: { if !$0 { namingPack = nil } }),
                presenting: namingPack
            ) { message in
                TextField("Pack name", text: $newPack)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    if let pack = Sticker.sanitizedPack(newPack) { add(message, to: pack) }
                }
            }
            .alert("Stickers", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
    }

    private func name(_ message: ChatMessage) {
        newPack = ""
        namingPack = message
    }

    private func add(_ message: ChatMessage, to pack: String) {
        guard let file = message.file else { return }
        Task {
            do {
                if try await library.add(file: file, to: pack) == false {
                    error = String(localized: "This sticker is already in \(pack).")
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// A pack on this device, opened from one of its stickers in a chat.
private struct OwnedStickerPackSheet: View {
    let pack: StickerPack
    let actions: ChatActions
    @State private var peek = StickerPeek()
    @Environment(\.dismiss) private var dismiss
    private let library = StickerLibrary.shared

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(pack.name).font(DiguesTypography.navTitle)
                Text("\(pack.stickers.count) Stickers").font(DiguesTypography.navSubtitle).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
                    ForEach(pack.stickers) { sticker in
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { StickerThumbnail(path: library.path(sticker)).padding(4) }
                            .accessibilityElement()
                            .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
                            .accessibilityAddTraits(.isImage)
                            .stickerPeek(peek, id: sticker.id) { peeked(sticker) }
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.hidden)
        }
        .onDisappear { peek.close() }
        .safeAreaInset(edge: .bottom) {
            Button(role: .destructive) {
                Task {
                    await library.remove(pack)
                    StickerPackInstall.shared.removed(packNamed: pack.name)
                    dismiss()
                }
            } label: {
                Text("Remove \(pack.stickers.count) Stickers").frame(maxWidth: .infinity).foregroundStyle(.red)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func peeked(_ sticker: Sticker) -> StickerPeek.Sticker {
        let path = library.path(sticker)
        let view =
            StickerPackInstall.isLottie(sticker.fileName)
            ? AnyView(LottieStickerView(path: path)) : AnyView(StickerThumbnail(path: path))
        return StickerPeek.Sticker(id: sticker.id, emoji: sticker.emoji, view: view) {
            library.noteSent(sticker)
            Task { _ = await actions.sendSticker(URL(fileURLWithPath: path), sticker.fileName) }
            dismiss()
        }
    }
}

private struct NamedSticker: Identifiable {
    let message: ChatMessage
    let file: String
    let pack: String
    var id: Int { message.id }
}

/// A received sticker from a pack this device lacks, with one button that keeps it in a pack of the same name.
private struct NamedStickerSheet: View {
    let sticker: NamedSticker
    let add: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text(sticker.pack).font(DiguesTypography.navTitle).lineLimit(1)
                .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityAddTraits(.isHeader)
            StickerThumbnail(path: sticker.file).frame(width: 180, height: 180)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(Text("Sticker"))
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                add()
                dismiss()
            } label: {
                Text("Add to Stickers")
            }
            .buttonStyle(.primary)
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
