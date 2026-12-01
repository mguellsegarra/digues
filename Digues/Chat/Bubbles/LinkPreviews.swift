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
            lineSpacing: DiguesTypography.messageLineSpacing(for: .systemFont(ofSize: fontSize)))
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

    private var accent: Color { isOutgoing ? theme.bubbles.outgoingAccentText : theme.bubbles.incomingAccentText }
    private var text: Color { isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText }
    /// Wide og:images go under the text; small ones (icons, square logos) go beside it.
    private var isLargeImage: Bool { preview.imageWidth >= 200 && preview.imageWidth >= preview.imageHeight * 0.9 }

    var body: some View {
        // Text 3pt from the top and bottom; a small image 6pt in (66pt minimum height); a large image under the
        // text, 6pt from it and from the bottom.
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(preview.site).font(DiguesTypography.replyAuthor).foregroundStyle(accent).lineLimit(2)
                    if let title = preview.title {
                        Text(title).font(DiguesTypography.replyAuthor).foregroundStyle(text).lineLimit(5)
                    }
                    if let description = preview.description {
                        Text(description).font(DiguesTypography.replySnippet).foregroundStyle(text).lineLimit(12)
                    }
                }
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !isLargeImage, let image = preview.image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(.vertical, 6)
                }
            }
            if isLargeImage, let image = preview.image {
                Color.clear
                    .aspectRatio(max(1, preview.imageWidth / max(1, preview.imageHeight)), contentMode: .fit)
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(.top, 3)
                    .padding(.bottom, 6)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 6)
        .background(InlineBlockBackground(color: accent))
        .contentShape(Rectangle())
        .onTapGesture { openURL(preview.url) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
    }
}

extension LinkPreviewStore {
    nonisolated static func setPreviewHeaders(_ config: URLSessionConfiguration) {
        // A common preview-crawler UA: sites answer it with a short page whose
        // `<head>` holds the og: tags (with a browser UA, YouTube puts them ~850 KB in).
        config.httpAdditionalHeaders = ["User-Agent": "WhatsApp/2", "Accept-Language": "en"]
    }
}
