import AVFoundation
import PhotoCrop
import Photos
import SwiftUI
import UIKit

/// A photo opened from the attachment grid: pages through every item of the grid, checks into the grid's own
/// selection, edits the photo on screen, and sends the selection (or the photo on screen when nothing is checked).
/// Pages load their picture when they come into view; a private copy is made only to edit or send.
struct MediaPickerGallery: View {
    let assets: AnyRandomAccessCollection<PHAsset>
    let imageManager: PHCachingImageManager
    let thumbnails: [String: UIImage]
    /// The grid's selection in order; the order gives the check numbers.
    let selected: [PHAsset]
    @Binding var concealments: [String: MediaConcealment]
    @Binding var caption: String
    let onToggle: (String) -> Void
    /// Told the photo on screen, so the closing zoom lands on its cell.
    let onPageChange: (String) -> Void
    let confirmSpoilerSend: () async -> Bool
    /// Returns the attachments not sent; empty means all went out.
    let onSend: ([OutgoingAttachment], String?) async -> [OutgoingAttachment]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @State private var page: String?
    @State private var current: PHAsset?
    /// Private copies by asset, kept for a later edit, the send and a retry.
    @State private var copies: [String: OutgoingAttachment] = [:]
    /// Edited pictures shown in place of the library's.
    @State private var edited: [String: UIImage] = [:]
    @State private var cropHistory: [String: (original: UIImage, state: MediaCropState)] = [:]
    @State private var editing: Editing?
    @State private var isBusy = false
    @State private var showsError = false
    @State private var swipe: CGFloat = 0
    @FocusState private var captionFocused: Bool

    private struct Editing: Identifiable {
        enum Tool { case crop, markup, adjustments }
        let tool: Tool
        let asset: PHAsset
        let copy: OutgoingAttachment
        let original: UIImage
        var id: String { asset.localIdentifier }
    }

    init(
        assets: AnyRandomAccessCollection<PHAsset>, start: String, imageManager: PHCachingImageManager,
        thumbnails: [String: UIImage], selected: [PHAsset], concealments: Binding<[String: MediaConcealment]>,
        caption: Binding<String>, onToggle: @escaping (String) -> Void,
        onPageChange: @escaping (String) -> Void,
        confirmSpoilerSend: @escaping () async -> Bool = { true },
        onSend: @escaping ([OutgoingAttachment], String?) async -> [OutgoingAttachment]
    ) {
        self.assets = assets
        self.imageManager = imageManager
        self.thumbnails = thumbnails
        self.selected = selected
        _concealments = concealments
        _caption = caption
        self.onToggle = onToggle
        self.onPageChange = onPageChange
        self.confirmSpoilerSend = confirmSpoilerSend
        self.onSend = onSend
        _page = State(initialValue: start)
        _current = State(initialValue: assets.first { $0.localIdentifier == start })
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(max(0, 1 - abs(swipe) / 37.5)).ignoresSafeArea()
            pages
            controls.opacity(swipe == 0 ? 1 : 0).disabled(isBusy)
        }
        .overlay(alignment: .topTrailing) {
            if let current {
                Button {
                    onToggle(current.localIdentifier)
                } label: {
                    SelectionCheck(number: number(of: current)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Change Selection").disabled(isBusy).opacity(swipe == 0 ? 1 : 0).padding(.trailing, 8)
            }
        }
        .presentationBackground(.clear)
        .buttonStyle(.plain).foregroundStyle(.white).preferredColorScheme(.dark)
        .onChange(of: page) { _, id in
            current = assets.first { $0.localIdentifier == id } ?? current
            if let id { onPageChange(id) }
        }
        .fullScreenCover(item: $editing) { editing in editor(editing) }
        .interactiveDismissDisabled()
        .onDisappear {
            // An editor on top hides this screen without closing it.
            guard editing == nil else { return }
            let left = Array(copies.values)
            copies = [:]
            Task { await AttachmentExport.discard(left) }
        }
        .alert("Couldn't send", isPresented: $showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The attachment could not be prepared. Try again.")
        }
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    GalleryPage(
                        asset: asset, imageManager: imageManager, placeholder: thumbnails[asset.localIdentifier],
                        edited: edited[asset.localIdentifier], concealment: concealments[asset.localIdentifier] ?? .none,
                        isCurrent: page == asset.localIdentifier,
                        dismissEnabled: !isBusy && !captionFocused,
                        onTap: { if !isBusy && !captionFocused { onToggle(asset.localIdentifier) } },
                        onDrag: { offset, animated in withAnimation(animated ? .spring(duration: 0.3) : nil) { swipe = offset } },
                        onDismiss: { dismiss() }
                    )
                    .containerRelativeFrame([.horizontal, .vertical])
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
        .scrollDisabled(swipe != 0)
        .ignoresSafeArea()
    }

    private var controls: some View {
        VStack(spacing: 10) {
            TextField("Add a caption...", text: $caption, axis: .vertical)
                .focused($captionFocused).font(DiguesTypography.composerInput()).multilineTextAlignment(.center)
                .lineLimit(1...4).padding(.horizontal, 12).frame(minHeight: 40)
                .glassEffect(.regular, in: Capsule())
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: Circle()).accessibilityLabel("Back")
                Spacer(minLength: 4)
                if let current {
                    let mode = concealments[current.localIdentifier] ?? .none
                    HStack(spacing: 0) {
                        if current.mediaType == .image {
                            Button {
                                edit(.crop)
                            } label: {
                                Image("PhotoCrop").resizable().scaledToFit().frame(width: 25, height: 25)
                                    .frame(width: 46, height: 44)
                            }
                            .accessibilityLabel("Crop")
                            Button {
                                edit(.markup)
                            } label: {
                                Image(systemName: "pencil.tip.crop.circle").frame(width: 46, height: 44)
                            }
                            .accessibilityLabel("Draw")
                            Button {
                                edit(.adjustments)
                            } label: {
                                Image(systemName: "slider.horizontal.3").frame(width: 46, height: 44)
                            }
                            .accessibilityLabel("Adjustments")
                        }
                        Button {
                            toggleConcealment(.spoiler, for: current)
                        } label: {
                            Image(systemName: mode == .spoiler ? "eye.slash.fill" : "eye.slash")
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 46, height: 44)
                        }
                        .accessibilityLabel(mode == .spoiler ? "Remove Spoiler" : "Hide with Spoiler")
                        .accessibilityAddTraits(mode == .spoiler ? .isSelected : [])
                        Button {
                            toggleConcealment(.viewOnce, for: current)
                        } label: {
                            Image(systemName: mode == .viewOnce ? "1.circle.fill" : "1.circle")
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 46, height: 44)
                        }
                        .accessibilityLabel(mode == .viewOnce ? "Remove View Once" : "View Once")
                        .accessibilityAddTraits(mode == .viewOnce ? .isSelected : [])
                    }
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
                Spacer(minLength: 4)
                Button(action: send) {
                    ZStack {
                        if isBusy {
                            ProgressView().tint(theme.composer.sendButtonIcon)
                        } else {
                            Image(systemName: "paperplane.fill")
                        }
                    }
                    .frame(width: 44, height: 44)
                }
                .foregroundStyle(theme.composer.sendButtonIcon)
                .glassEffect(.regular.tint(theme.composer.sendButtonBackground).interactive(), in: Circle())
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 4)
    }

    private func number(of asset: PHAsset) -> Int? {
        selected.firstIndex { $0.localIdentifier == asset.localIdentifier }.map { $0 + 1 }
    }

    @ViewBuilder private func editor(_ editing: Editing) -> some View {
        let id = editing.id
        switch editing.tool {
        case .crop:
            PhotoCropScreen(
                image: editing.original,
                initial: cropHistory[id]?.state ?? MediaCropState(originalSize: editing.original.size)
            ) { image, state in
                apply(editing, onSuccess: { cropHistory[id] = (editing.original, state) }) {
                    try await PastedMediaSheet.save(image, to: editing.copy.url)
                    return image
                }
            }
        case .markup:
            PhotoMarkup(image: editing.original) { image in
                apply(editing) {
                    try await PastedMediaSheet.save(image, to: editing.copy.url)
                    return image
                }
            }
        case .adjustments:
            PhotoAdjustments(preview: editing.original) { brightness, contrast, saturation in
                apply(editing) {
                    try await PastedMediaSheet.adjust(editing.copy.url, brightness, contrast, saturation)
                }
            }
        }
    }

    /// Opens an editor on the private copy of the photo on screen, made now if it has none yet.
    private func edit(_ tool: Editing.Tool) {
        guard let asset = current, !isBusy else { return }
        let id = asset.localIdentifier
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let copy = try await copy(of: asset)
                // A second crop starts again from the picture before the first one.
                let original: UIImage? =
                    if tool == .crop, let prior = cropHistory[id] { prior.original } else {
                        await PastedMediaSheet.original(copy.url)
                    }
                guard let original else { throw AttachmentExport.ExportError.noData }
                editing = Editing(tool: tool, asset: asset, copy: copy, original: original)
            } catch {
                DiguesHaptics.error()
                showsError = true
            }
        }
    }

    /// Saves an edit into the copy, shows it, and checks the photo, as an edited photo is meant to go out.
    private func apply(
        _ editing: Editing, onSuccess: (() -> Void)? = nil, _ write: @escaping () async throws -> UIImage
    ) {
        let id = editing.id
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                edited[id] = try await write()
                if editing.tool != .crop { cropHistory[id] = nil }
                onSuccess?()
                if number(of: editing.asset) == nil { onToggle(id) }
            } catch {
                DiguesHaptics.error()
                showsError = true
            }
        }
    }

    private func copy(of asset: PHAsset) async throws -> OutgoingAttachment {
        if let copy = copies[asset.localIdentifier] { return copy }
        let copy = try await AttachmentExport.export(asset, asFile: false)
        copies[asset.localIdentifier] = copy
        return copy
    }

    private func toggleConcealment(_ target: MediaConcealment, for asset: PHAsset) {
        DiguesHaptics.tap()
        let id = asset.localIdentifier
        if concealments[id] == target {
            concealments[id] = nil
        } else {
            concealments[id] = target
            if number(of: asset) == nil { onToggle(id) }
        }
    }

    private func send() {
        guard !isBusy, let current else { return }
        let outgoing = selected.isEmpty ? [current] : selected
        let map = concealments
        isBusy = true
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isBusy = false }
            if outgoing.contains(where: { (map[$0.localIdentifier] ?? .none).isHidden }) {
                guard await confirmSpoilerSend() else { return }
            }
            var items: [OutgoingAttachment] = []
            do {
                for asset in outgoing {
                    let exported = try await copy(of: asset)
                    items.append(exported.withConcealment(map[asset.localIdentifier] ?? .none))
                }
            } catch {
                DiguesHaptics.error()
                showsError = true
                return
            }
            let rest = Set(await onSend(items, text.isEmpty ? nil : text).map(\.id))
            // What went out leaves the selection; what is left keeps its copy for the retry.
            var sent: [OutgoingAttachment] = []
            for (asset, item) in zip(outgoing, items) where !rest.contains(item.id) {
                copies[asset.localIdentifier] = nil
                sent.append(item)
                if number(of: asset) != nil { onToggle(asset.localIdentifier) }
            }
            await AttachmentExport.discard(sent)
            if !rest.isEmpty {
                DiguesHaptics.error()
                showsError = true
            }
        }
    }
}

/// One page: the grid's thumbnail at once, then the library picture at screen size, or the edited picture.
/// A video plays from its play button and stops when the page leaves the screen.
private struct GalleryPage: View {
    let asset: PHAsset
    let imageManager: PHCachingImageManager
    let placeholder: UIImage?
    let edited: UIImage?
    let concealment: MediaConcealment
    let isCurrent: Bool
    let dismissEnabled: Bool
    let onTap: () -> Void
    let onDrag: (CGFloat, Bool) -> Void
    let onDismiss: () -> Void
    @State private var image: UIImage?
    @State private var spoilerCover: UIImage?
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var loading: Task<Void, Never>?

    private var isHidden: Bool { concealment.isHidden }

    var body: some View {
        ZStack {
            // One view for the poster and the player, so starting a video doesn't rebuild the page.
            if let content {
                ZoomableMediaView(
                    content: content,
                    naturalSize: !isHidden && player != nil
                        ? .zero : edited?.size ?? CGSize(width: asset.pixelWidth, height: asset.pixelHeight),
                    onTap: { _ in tapped() }, editorDismissEnabled: dismissEnabled, onDrag: onDrag, onDismiss: onDismiss)
            }
            if isHidden {
                Image(systemName: concealment == .viewOnce ? "1.circle.fill" : "eye.slash.fill")
                    .font(.system(size: concealment == .viewOnce ? 32 : 28))
                    .frame(width: 64, height: 64)
                    .glassEffect(.regular, in: Circle())
                    .overlay {
                        if concealment == .viewOnce {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                                .padding(2)
                        }
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
            } else if asset.mediaType == .video, !isPlaying {
                // The zoom view takes the touches; a tap on the page plays.
                Image(systemName: "play.fill").font(.system(size: 28)).offset(x: 2)  // the triangle's mass sits left
                    .frame(width: 64, height: 64)
                    .glassEffect(.regular, in: Circle()).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .task(id: asset.localIdentifier) {
            image = await MediaPickerCell.thumbnail(asset, manager: imageManager, size: CGSize(width: 2048, height: 2048))
        }
        .task(id: [asset.localIdentifier, String(isHidden), String(edited != nil), String(image != nil)]) {
            guard isHidden, let source = edited ?? image ?? placeholder else {
                spoilerCover = nil
                return
            }
            let blurred = await SpoilerCoverCache.cover(for: source)
            guard !Task.isCancelled else { return }
            spoilerCover = blurred
        }
        .onChange(of: isHidden) { _, on in if on { pause() } }
        .onChange(of: isCurrent) { _, isCurrent in if !isCurrent { pause() } }
        .onReceive(
            NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: player?.currentItem)
        ) {
            _ in
            player?.seek(to: .zero)
            isPlaying = false
        }
        .onDisappear {
            loading?.cancel()
            pause()
        }
    }

    private var content: ZoomableMediaView.Content? {
        if isHidden {
            return (spoilerCover ?? edited ?? image ?? placeholder).map { .image($0) }
        }
        if let player { return .player(player) }
        return (edited ?? image ?? placeholder).map { .image($0) }
    }

    private func tapped() {
        if isHidden { return onTap() }
        guard asset.mediaType == .video else { return onTap() }
        if isPlaying { pause() } else { play() }
    }

    private func pause() {
        loading?.cancel()
        player?.pause()
        isPlaying = false
    }

    private func play() {
        if let player {
            player.play()
            isPlaying = true
            return
        }
        guard loading == nil else { return }
        loading = Task {
            defer { loading = nil }
            guard let source = try? await AttachmentExport.avAsset(for: asset) else { return }
            let player = AVPlayer(playerItem: AVPlayerItem(asset: source))
            player.play()
            // The poster stays until frames come, so the page doesn't flash black.
            let started = AsyncStream<Void> { continuation in
                let observation = player.observe(\.timeControlStatus, options: [.initial, .new]) { player, _ in
                    if player.timeControlStatus == .playing { continuation.finish() }
                }
                continuation.onTermination = { _ in observation.invalidate() }
            }
            for await _ in started {}
            guard !Task.isCancelled, isCurrent else { return player.pause() }
            self.player = player
            isPlaying = true
        }
    }
}
