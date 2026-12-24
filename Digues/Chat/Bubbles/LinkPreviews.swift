import CoreText
import Foundation
import SwiftUI
import UIKit

extension MessageLinks {
    /// The link under `point` in plain or formatted message text laid out at `width` with the bubble body font.
    static func link(
        at point: CGPoint, in text: String, width: CGFloat,
        fontSize: CGFloat = DiguesTypography.defaultBaseSize
    ) -> URL? {
        link(
            at: point, in: MessageTextStyle.measure(MessageMarkup.inline(text), base: fontSize), width: width,
            lineSpacing: DiguesTypography.messageLineSpacing(for: DiguesInterFont.uiFont(size: fontSize)))
    }
}

extension LinkPreview {
    var image: UIImage? {
        imageFile.flatMap {
            UIImage.downsampled(contentsOfFile: LinkPreviewStore.directory.appendingPathComponent($0).path, maxPixelSize: 900)
        }
    }
}

/// Link preview block: the inline block background, 9pt / 6pt content insets, site name (accent) and title in
/// 14pt semibold, the description in 14pt regular, a wide image above the text or a 54pt thumbnail beside it.
struct LinkPreviewBlock: View {
    let preview: LinkPreview
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.openURL) private var openURL

    private var text: Color { isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText }
    private var isLargeImage: Bool { preview.imageWidth >= 200 && preview.imageWidth >= preview.imageHeight * 1.3 }

    var body: some View {
        modernBody
            .onTapGesture { openURL(preview.url) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isLink)
    }

    private var modernBody: some View {
        let cardFill = isOutgoing ? Color.black.opacity(0.20) : theme.list.primaryText.opacity(0.06)
        let secondary = isOutgoing ? theme.bubbles.outgoingText.opacity(0.75) : theme.list.secondaryText
        let descriptionColor = isOutgoing ? theme.bubbles.outgoingText.opacity(0.85) : theme.list.secondaryText
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return Group {
            if isLargeImage, let image = preview.image {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .aspectRatio(max(1.3, preview.imageWidth / max(1, preview.imageHeight)), contentMode: .fit)
                        .overlay { Image(uiImage: image).resizable().scaledToFill() }
                        .clipped()
                    modernMetadata(secondary: secondary, descriptionColor: descriptionColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    modernMetadata(secondary: secondary, descriptionColor: descriptionColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let image = preview.image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill)
        .clipShape(shape)
        .contentShape(shape)
    }

    private func modernMetadata(secondary: Color, descriptionColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(preview.site)
                .font(DiguesFont(size: 12))
                .foregroundStyle(secondary)
                .lineLimit(1)
            if let title = preview.title {
                Text(title)
                    .font(DiguesFont(size: 15, weight: .bold))
                    .foregroundStyle(text)
                    .lineLimit(2)
            }
            if let description = preview.description {
                Text(description)
                    .font(DiguesFont(size: 13))
                    .foregroundStyle(descriptionColor)
                    .lineLimit(2)
            }
        }
    }
}
