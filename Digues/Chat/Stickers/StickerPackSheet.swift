import Chatmail
import SwiftUI

/// A received sticker pack before it is added: its stickers, read from the message's zip, and the bubble's add button.
struct StickerPackSheet: View {
    let message: ChatMessage
    let actions: ChatActions
    /// Kept from the opening, so the grid stays whatever the state does.
    @State private var pack: StickerPackInstall.Pack?
    @State private var peek = StickerPeek()
    @State private var openedAsAdded: Bool
    @State private var dismissTask: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let install = StickerPackInstall.shared

    init(message: ChatMessage, actions: ChatActions) {
        self.message = message
        self.actions = actions
        let initial = StickerPackInstall.shared.state(accountId: actions.accountId, messageId: message.id)
        _pack = State(initialValue: initial?.pack)
        _openedAsAdded = State(initialValue: { if case .added = initial { true } else { false } }())
    }

    private var state: StickerPackInstall.State? { install.state(accountId: actions.accountId, messageId: message.id) }
    private var previews: [StickerPackInstall.Preview]? { install.previews(accountId: actions.accountId, messageId: message.id) }

    var body: some View {
        VStack(spacing: 0) {
            header
            grid
        }
        .stickerSheetFooter {
            VStack(spacing: 8) {
                if case .addFailed = state {
                    Text("Couldn’t add these stickers. Make sure you have enough free storage.").font(DiguesFont(size: 15))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                Button {
                    if openedAsAdded { dismiss() } else { actions.addStickerPack(message) }
                } label: {
                    HStack(spacing: 8) {
                        if !openedAsAdded, case .added = state {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                        Text(openedAsAdded ? "Done" : StickerPackInstall.title(for: state))
                    }
                }
                .buttonStyle(StickerActionButtonStyle(isBusy: isBusy))
                .disabled(!openedAsAdded && state?.canAdd != true)
                .animation(.easeInOut(duration: 0.15), value: state)
            }
        }
        .task {
            guard let pack else { return }
            await install.loadPreviews(accountId: actions.accountId, messageId: message.id, pack: pack, file: message.file)
        }
        .onChange(of: state) { _, next in
            switch next {
            case .added:
                guard !openedAsAdded else { return }
                DiguesHaptics.success()
                // A short beat on "Stickers Added" before the sheet goes.
                dismissTask?.cancel()
                dismissTask = Task {
                    if !reduceMotion {
                        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    }
                    dismiss()
                }
            case .addFailed, .failed:
                DiguesHaptics.error()
            default: break
            }
        }
        .onDisappear {
            dismissTask?.cancel()
            peek.close()
            install.clearPreviews(accountId: actions.accountId, messageId: message.id)
            LottieSticker.dropFrames(keysStartingWith: "\(actions.accountId)/\(message.id)/")
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var isBusy: Bool {
        switch state {
        case .adding, .updating: true
        default: false
        }
    }

    private var header: some View {
        VStack(spacing: 2) {
            // The app name names the part of a split pack; the pack's own title is the one for all its parts.
            Text(WebxdcStore.shared.info(accountId: actions.accountId, messageId: message.id)?.title ?? pack?.name ?? "")
                .font(DiguesTypography.navTitle)
            Text("\(pack?.stickers.count ?? 0) Stickers").font(DiguesTypography.navSubtitle).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var grid: some View {
        ScrollView {
            // Five to a row, square and edge to edge; the cells are reserved before the stickers are decoded.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
                // One ForEach over the pack: the lazy grid keys cells by id alone, so a second ForEach with the same
                // ids would keep the empty placeholders.
                let previews = previews.map { Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
                ForEach(pack?.stickers ?? [], id: \.fileName) { item in
                    if let sticker = previews?[item.fileName] {
                        cell { content(sticker) }
                            .accessibilityElement()
                            .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
                            .accessibilityAddTraits(.isImage)
                            .stickerPeek(peek, id: sticker.id) { peeked(sticker, item: item) }
                    } else {
                        cell { StickerSkeletonView() }
                    }
                }
            }
            .padding(12)
        }
        .scrollIndicators(.hidden)
        .overlay {
            if install.isUnreadable(accountId: actions.accountId, messageId: message.id) {
                Text("Couldn’t load these stickers. The pack may be damaged.").font(DiguesFont(size: 15)).foregroundStyle(
                    .secondary
                )
                .multilineTextAlignment(.center).padding(24)
            }
        }
    }

    private func peeked(_ sticker: StickerPackInstall.Preview, item: StickerPackInstall.Item) -> StickerPeek.Sticker {
        StickerPeek.Sticker(id: sticker.id, emoji: sticker.emoji, view: AnyView(content(sticker, motion: .chat))) {
            Task { [actions, file = message.file] in
                // shortcut: a failed extraction (full disk) sends nothing and says nothing; report it once the sheet has an error line.
                guard let file, let url = await StickerPackInstall.sticker(item, file: file) else { return }
                _ = await actions.sendSticker(url, item.fileName)
                // The core keeps its own copy once the message is created.
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
            dismiss()
        }
    }

    private func cell(@ViewBuilder _ content: () -> some View) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay { content().padding(4) }
    }

    @ViewBuilder private func content(_ sticker: StickerPackInstall.Preview, motion: LottieStickerView.Motion = .grid)
        -> some View
    {
        switch sticker.content {
        case .lottie(let packed):
            // Only cells on screen exist in the lazy grid, so only those are parsed and drawn.
            LottieStickerView(
                path: "\(actions.accountId)/\(message.id)/\(sticker.id)", motion: motion, packed: packed)
        case .image(let image):
            Image(uiImage: image).resizable().scaledToFit()
        }
    }
}
