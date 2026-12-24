import SwiftUI

struct ComposerAccessory: View {
    let mode: ComposerMode
    let close: () -> Void
    @Environment(\.diguesTheme) private var theme

    private var isEdit: Bool { if case .edit = mode { true } else { false } }

    var body: some View {
        if isEdit {
            editHeader
        } else {
            replyCard
        }
    }

    private var editHeader: some View {
        HStack(spacing: 5) {
            Image(systemName: "pencil")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.composer.inputText)
            Text("Edit Message")
                .font(DiguesFont(size: 15, weight: .semibold))
                .foregroundStyle(theme.composer.inputText)
                .background(SendSourceMarker(kind: .replyTitle))
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.bottom, 2)
    }

    private var replyCard: some View {
        let message = mode.message
        let name = message.overrideSenderName ?? message.sender.displayName
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let cardFill = theme.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.06)
        let stripeFill = theme.isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.24)
        let closeFill = theme.isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.08)

        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(DiguesTypography.replyAuthor)
                    .foregroundStyle(theme.composer.inputText)
                    .lineLimit(1)
                    .background(SendSourceMarker(kind: .replyTitle))
                Text(
                    message.text.isEmpty
                        ? (([BubbleContentKind.media, .sticker].contains(BubbleContentKind(message)) ? message.kindName : nil)
                            ?? message.fileName ?? message.kindName ?? String(localized: "Message"))
                        : MessageMarkup.preview(message.text)
                )
                .font(DiguesTypography.replySnippet)
                .foregroundStyle(theme.composer.inputText.opacity(0.90))
                .lineLimit(2)
                .background(SendSourceMarker(kind: .replyText))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: close) {
                Circle()
                    .fill(closeFill)
                    .frame(width: 22, height: 22)
                    .overlay {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.composer.inputText.opacity(0.85))
                    }
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -4)
            .padding(.trailing, -4)
            .accessibilityLabel("Cancel reply")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background {
            shape
                .fill(cardFill)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(stripeFill)
                        .frame(width: 4)
                        .background(SendSourceMarker(kind: .replyLine))
                }
        }
        .clipShape(shape)
        .padding(.top, 8)
        .padding(.horizontal, 8)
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
                    .font(DiguesTypography.replyAuthor)
                    .foregroundStyle(theme.accent)
                    .padding(.bottom, 1)
                Text(detail)
                    .font(DiguesTypography.replySnippet)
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
                    .foregroundStyle(theme.composer.inputText.opacity(0.7))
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
