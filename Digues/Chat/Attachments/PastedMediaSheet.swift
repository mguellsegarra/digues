import PhotoCrop
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Images pasted into the composer or dropped on the chat, shown before they go out with an optional caption.
struct PastedMediaSheet: View {
    let providers: [NSItemProvider]
    let prepared: [OutgoingAttachment]
    let fromCamera: Bool
    /// Returns the attachments not sent; empty means all went out.
    let onSend: ([OutgoingAttachment], String?) async -> [OutgoingAttachment]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    /// nil while the private copies are written.
    @State private var items: [Prepared]?
    @State private var caption = ""
    @State private var isSending = false
    @State private var showsError = false
    @State private var sent = false
    @State private var page: UUID?
    @State private var markup: Prepared?
    @State private var adjustments: Prepared?
    @State private var excluded: Set<UUID> = []
    @State private var cropHistory: [UUID: (original: UIImage, state: MediaCropState)] = [:]
    @State private var cropItem: Prepared?
    @State private var swipe: CGFloat = 0
    @FocusState private var captionFocused: Bool
    private var current: Prepared? { items?.first { $0.id == page } ?? items?.first }

    struct Prepared: Identifiable {
        let attachment: OutgoingAttachment
        let preview: UIImage?
        var id: UUID { attachment.id }
    }

    init(
        providers: [NSItemProvider] = [], prepared: [OutgoingAttachment] = [], caption: String = "", excludeFirst: Bool = false,
        fromCamera: Bool = false,
        onSend: @escaping ([OutgoingAttachment], String?) async -> [OutgoingAttachment]
    ) {
        self.providers = providers
        self.prepared = prepared
        self.fromCamera = fromCamera
        if excludeFirst, let first = prepared.first { _excluded = State(initialValue: [first.id]) }
        self.onSend = onSend
        _caption = State(initialValue: caption)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(max(0, 1 - abs(swipe) / 37.5)).ignoresSafeArea()
            previews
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
                    if let current, current.attachment.viewtype == "Image" {
                        HStack(spacing: 0) {
                            Button {
                                crop(current)
                            } label: {
                                Image("PhotoCrop").resizable().scaledToFit().frame(width: 25, height: 25).frame(
                                    width: 46, height: 44)
                            }
                            .accessibilityLabel("Crop")
                            Button {
                                isSending = true
                                Task {
                                    if let original = await Self.original(current.attachment.url) {
                                        markup = Prepared(attachment: current.attachment, preview: original)
                                    } else {
                                        showsError = true
                                    }
                                    isSending = false
                                }
                            } label: {
                                Image(systemName: "pencil.tip.crop.circle").frame(width: 46, height: 44)
                            }.accessibilityLabel("Draw")
                            Button {
                                adjustments = current
                            } label: {
                                Image(systemName: "slider.horizontal.3").frame(width: 46, height: 44)
                            }
                            .accessibilityLabel("Adjustments")
                        }.glassEffect(.regular.interactive(), in: Capsule())
                    }
                    Spacer(minLength: 4)
                    Button(action: send) {
                        Image(systemName: "paperplane.fill").frame(width: 44, height: 44)
                    }.glassEffect(.regular.tint(.blue).interactive(), in: Circle()).accessibilityLabel("Send")
                }
            }.padding(.horizontal, 16).padding(.bottom, 4)
                .opacity(swipe == 0 ? 1 : 0).disabled(isSending || items == nil)
        }
        .overlay(alignment: .topTrailing) {
            if let items, let current {
                let selected = items.filter { !excluded.contains($0.id) }
                Button {
                    toggle(current)
                } label: {
                    SelectionCheck(number: selected.firstIndex(where: { $0.id == current.id }).map { $0 + 1 })
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("Change Selection").disabled(isSending).opacity(swipe == 0 ? 1 : 0).padding(.trailing, 8)

            }
        }
        .presentationBackground(.clear)
        .buttonStyle(.plain).foregroundStyle(.white).preferredColorScheme(.dark)
        .fullScreenCover(item: $cropItem) { item in
            if let original = item.preview {
                PhotoCropScreen(
                    image: original, initial: cropHistory[item.id]?.state ?? MediaCropState(originalSize: original.size)
                ) { edited, state in
                    isSending = true
                    Task {
                        defer { isSending = false }
                        do {
                            try await Self.save(edited, to: item.attachment.url)
                            update(item, edited)
                            cropHistory[item.id] = (original, state)
                        } catch { showsError = true }
                    }
                }
            }
        }
        .fullScreenCover(item: $markup) { item in
            if let original = item.preview {
                PhotoMarkup(image: original) { edited in
                    isSending = true
                    Task {
                        defer { isSending = false }
                        do {
                            try await Self.save(edited, to: item.attachment.url)
                            update(item, edited)
                        } catch { showsError = true }
                    }
                }
            }
        }
        .fullScreenCover(item: $adjustments) { item in
            PhotoAdjustments(preview: item.preview) { brightness, contrast, saturation in
                isSending = true
                Task {
                    defer { isSending = false }
                    do {
                        let edited = try await Self.adjust(item.attachment.url, brightness, contrast, saturation)
                        update(item, edited)
                    } catch { showsError = true }
                }
            }
        }
        .interactiveDismissDisabled()
        .task {
            guard items == nil else { return }
            do {
                if prepared.isEmpty {
                    items = try await Self.prepare(providers)
                } else {
                    var previews: [Prepared] = []
                    for attachment in prepared {
                        previews.append(Prepared(attachment: attachment, preview: await Self.preview(of: attachment.url)))
                    }
                    items = previews
                }
            } catch {
                showsError = true
            }
        }
        .onDisappear {
            guard !sent, !isSending, adjustments == nil, markup == nil, cropItem == nil else { return }
            for item in items ?? [] { try? FileManager.default.removeItem(at: item.attachment.url.deletingLastPathComponent()) }
        }
        .alert("Couldn't send", isPresented: $showsError) {
            Button("OK", role: .cancel) { if items == nil { dismiss() } }
        } message: {
            Text("The attachment could not be prepared. Try again.")
        }
    }

    @ViewBuilder private var previews: some View {
        if let items {
            TabView(selection: Binding(get: { current?.id }, set: { page = $0 })) {
                ForEach(items) { item in
                    Group {
                        if let preview = item.preview {
                            ZoomableMediaView(
                                content: .image(preview), naturalSize: preview.size,
                                onTap: { _ in if !isSending && !captionFocused { toggle(item) } },
                                editorDismissEnabled: !fromCamera && !isSending && !captionFocused,
                                onDrag: { offset, animated in
                                    withAnimation(animated ? .spring(duration: 0.3) : nil) { swipe = offset }
                                }, onDismiss: { dismiss() })
                        } else {
                            Text(item.attachment.filename)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).tag(Optional(item.id))
                }
            }.tabViewStyle(.page(indexDisplayMode: .never)).ignoresSafeArea()
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func toggle(_ item: Prepared) {
        if excluded.contains(item.id) {
            excluded.remove(item.id)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            excluded.insert(item.id)
        }
    }

    private func update(_ item: Prepared, _ edited: UIImage) {
        excluded.remove(item.id)
        cropHistory[item.id] = nil
        if let index = items?.firstIndex(where: { $0.id == item.id }) {
            items?[index] = Prepared(attachment: item.attachment, preview: edited)
        }
    }

    @concurrent private static func adjust(_ url: URL, _ brightness: Double, _ contrast: Double, _ saturation: Double)
        async throws -> UIImage
    {
        guard let input = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw AttachmentExport.ExportError.noData
        }
        let output = input.applyingFilter(
            "CIColorControls",
            parameters: [kCIInputBrightnessKey: brightness, kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation])
        guard let cg = CIContext().createCGImage(output, from: output.extent) else { throw AttachmentExport.ExportError.noData }
        let image = UIImage(cgImage: cg)
        try await save(image, to: url)
        return image
    }

    private func crop(_ item: Prepared) {
        guard !isSending else { return }
        isSending = true
        Task {
            defer { isSending = false }
            if let prior = cropHistory[item.id] {
                cropItem = Prepared(attachment: item.attachment, preview: prior.original)
                return
            }
            guard let image = await Self.original(item.attachment.url) else { showsError = true; return }
            cropItem = Prepared(attachment: item.attachment, preview: image)
        }
    }

    @concurrent private static func original(_ url: URL) async -> UIImage? {
        UIImage(contentsOfFile: url.path)
    }

    @concurrent private static func save(_ image: UIImage, to url: URL) async throws {
        guard let data = image.jpegData(compressionQuality: 0.9) else { throw AttachmentExport.ExportError.noData }
        try data.write(to: url, options: .atomic)
    }

    private func send() {
        guard let all = items, !isSending else { return }
        let selected = all.filter { !excluded.contains($0.id) }
        let items = selected.isEmpty ? [current].compactMap { $0 } : selected
        guard !items.isEmpty else { return }
        isSending = true
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let outgoing = items.map(\.attachment)
            let rest = await onSend(outgoing, text.isEmpty ? nil : text)
            isSending = false
            let left = Set(rest.map(\.id))
            let remaining = items.filter { left.contains($0.id) }
            let retained = Set(remaining.map(\.id))
            for item in all where !retained.contains(item.id) {
                try? FileManager.default.removeItem(at: item.attachment.url.deletingLastPathComponent())
            }
            if rest.isEmpty {
                sent = true
                dismiss()
            } else {
                // Retry only what is left; what went out is not sent twice.
                self.items = remaining
                excluded = []
                showsError = true
            }
        }
    }

    /// Writes a private copy of every image the providers carry; GIFs stay GIFs, the rest become JPEG.
    /// Item providers aren't Sendable, so they're read here; writing and decoding run off the main actor.
    private static func prepare(_ providers: [NSItemProvider]) async throws -> [Prepared] {
        var result: [Prepared] = []
        for provider in providers {
            guard let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }) else { continue }
            let data: Data = try await withCheckedThrowingContinuation { done in
                _ = provider.loadDataRepresentation(for: type) { data, error in
                    if let data {
                        done.resume(returning: data)
                    } else {
                        done.resume(throwing: error ?? AttachmentExport.ExportError.noData)
                    }
                }
            }
            let attachment = try await AttachmentExport.write(data, type: type, asFile: false)
            let preview = await preview(of: attachment.url)
            result.append(Prepared(attachment: attachment, preview: preview))
        }
        guard !result.isEmpty else { throw AttachmentExport.ExportError.noData }
        return result
    }

    @concurrent private static func preview(of file: URL) async -> UIImage? {
        UIImage.downsampled(contentsOfFile: file.path(percentEncoded: false), maxPixelSize: 2048)
    }
}
