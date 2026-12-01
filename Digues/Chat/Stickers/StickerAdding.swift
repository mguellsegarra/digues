import Chatmail
import SwiftUI

extension View {
    /// Keeps a received sticker: picks an existing pack, or names a new one.
    func addingSticker(_ message: Binding<ChatMessage?>) -> some View {
        modifier(StickerAdding(message: message))
    }
}

private struct StickerAdding: ViewModifier {
    @Binding var message: ChatMessage?
    @State private var choosingPack: ChatMessage?
    @State private var namingPack: ChatMessage?
    @State private var newPack = ""
    @State private var error: String?
    private let library = StickerLibrary.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: message?.id) { _, _ in
                guard let message else { return }
                self.message = nil
                if library.packs.isEmpty { name(message) } else { choosingPack = message }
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
