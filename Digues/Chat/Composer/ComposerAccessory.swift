import SwiftUI

struct ComposerAccessory: View {
    let mode: ComposerMode
    let close: () -> Void
    @Environment(\.diguesTheme) private var theme

    private var isEdit: Bool { if case .edit = mode { true } else { false } }

    var body: some View {
        let message = mode.message
        let name = message.overrideSenderName ?? message.sender.displayName
        // Reply panel: 52pt tall, 2x38pt line from y 8, 14pt title at y 10 and the text 1pt under it.
        HStack(alignment: .top, spacing: 0) {
            Capsule().fill(theme.accent)
                .frame(width: 2, height: 38)
                .background(SendSourceMarker(kind: .replyLine))
                .padding(.leading, 12)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(isEdit ? "Edit Message" : "Reply to \(name)")
                    .font(DiguesFont(size: 14, weight: .medium, scalesWithDynamicType: false))
                    .foregroundStyle(theme.accent)
                    .background(SendSourceMarker(kind: .replyTitle))
                    .padding(.bottom, 1)
                Text(
                    message.text.isEmpty
                        ? ((BubbleContentKind(message) == .sticker ? message.kindName : nil) ?? message.fileName
                            ?? message.kindName ?? String(localized: "Message"))
                        : MessageMarkup.preview(message.text)
                )
                .font(DiguesFont(size: 14, scalesWithDynamicType: false))
                .foregroundStyle(theme.composer.inputText)
                .background(SendSourceMarker(kind: .replyText))
            }
            .lineLimit(1)
            .padding(.top, 10)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark").resizable().scaledToFit().frame(width: 12, height: 12)
                    .foregroundStyle(theme.composer.inputText.opacity(0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityLabel(isEdit ? "Cancel editing" : "Cancel reply")
        }
        .frame(height: 52, alignment: .top)
    }
}

/// The link preview of the typed text, in the reply panel's 52pt layout. Until it loads it shows the host and the
/// address, so the panel keeps its size when the preview arrives.
struct ComposerLinkPreview: View {
    let url: URL
    let preview: LinkPreview?
    let close: () -> Void
    @Environment(\.diguesTheme) private var theme

    /// The title, unless it only repeats the site name (home pages): then the description.
    private var detail: String {
        guard let preview else { return url.absoluteString }
        let title = preview.title == preview.site ? nil : preview.title
        return title ?? preview.description ?? preview.title ?? url.absoluteString
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Capsule().fill(theme.accent)
                .frame(width: 2, height: 38)
                .padding(.leading, 12)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(preview?.site ?? url.host() ?? url.absoluteString)
                    .font(DiguesFont(size: 14, weight: .medium, scalesWithDynamicType: false))
                    .foregroundStyle(theme.accent)
                    .padding(.bottom, 1)
                Text(detail)
                    .font(DiguesFont(size: 14, scalesWithDynamicType: false))
                    .foregroundStyle(theme.composer.inputText)
            }
            .lineLimit(1)
            .padding(.top, 10)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let image = preview?.image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(.top, 8)
            }
            Button(action: close) {
                Image(systemName: "xmark").resizable().scaledToFit().frame(width: 12, height: 12)
                    .foregroundStyle(theme.composer.inputText.opacity(0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityLabel("Remove link preview")
        }
        .frame(height: 52, alignment: .top)
    }
}
