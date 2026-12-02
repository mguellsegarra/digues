import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Images pasted into the composer or dropped on the chat, shown before they go out with an optional caption.
struct PastedMediaSheet: View {
    let providers: [NSItemProvider]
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

    struct Prepared: Identifiable {
        let attachment: OutgoingAttachment
        let preview: UIImage?
        var id: UUID { attachment.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(theme.list.primaryText)
                        .frame(width: 44, height: 44)
                        .diguesGlassCircle(.panel, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                Spacer()
            }
            .padding(16)
            previews.frame(maxWidth: .infinity, maxHeight: .infinity)
            captionPanel.padding(16)
        }
        .background(theme.list.plainBackground)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.list.plainBackground)
        .interactiveDismissDisabled(isSending)
        .task {
            do {
                items = try await Self.prepare(providers)
            } catch {
                showsError = true
            }
        }
        .onDisappear {
            guard !sent else { return }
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
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(items) { item in
                        if let preview = item.preview {
                            Image(uiImage: preview)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .containerRelativeFrame(.horizontal, count: 1, spacing: 12)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
        } else {
            ProgressView()
        }
    }

    private var captionPanel: some View {
        HStack(alignment: .bottom, spacing: 0) {
            TextField("Add a caption...", text: $caption, axis: .vertical)
                .font(DiguesTypography.composerInput())
                .lineLimit(1...6)
                .padding(.leading, 13)
                .padding(.trailing, 14)
                .padding(.vertical, 9)
                .frame(minHeight: 40)
            Button(action: send) {
                ZStack {
                    if isSending {
                        ProgressView().tint(theme.composer.sendButtonIcon)
                    } else {
                        Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold))
                    }
                }
                .foregroundStyle(theme.composer.sendButtonIcon)
                .frame(width: 40, height: 34)
                .diguesGlassPill(.tinted(theme.composer.sendButtonBackground), interactive: true)
            }
            .buttonStyle(.plain)
            .disabled(isSending || items == nil)
            .padding(3)
            .accessibilityLabel("Send \(items?.count ?? 0)")
        }
        .diguesGlass(.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
    }

    private func send() {
        guard let items, !isSending else { return }
        isSending = true
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let rest = await onSend(items.map(\.attachment), text.isEmpty ? nil : text)
            isSending = false
            if rest.isEmpty {
                sent = true
                dismiss()
            } else {
                // Retry only what is left; what went out is not sent twice.
                let left = Set(rest.map(\.id))
                self.items = items.filter { left.contains($0.id) }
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
