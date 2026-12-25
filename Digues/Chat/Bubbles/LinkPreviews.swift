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
            lineSpacing: DiguesTypography.messageLineSpacing(for: DiguesSystemFont.uiFont(size: fontSize)))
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
    var maxWidth: CGFloat? = nil
    @Environment(\.diguesTheme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.chatActions) private var actions

    private var isLargeImage: Bool { preview.imageWidth >= 200 && preview.imageWidth >= preview.imageHeight * 1.3 }

    var body: some View {
        modernBody
            .onTapGesture {
                actions.lastBubbleActionAt = CACurrentMediaTime()
                openURL(preview.url)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isLink)
    }

    private var modernBody: some View {
        let cardFill: Color =
            isOutgoing
            ? Color.white.opacity(theme.isDark ? 0.48 : 0.60)
            : (theme.isDark ? Color.white.opacity(0.16) : Color.white.opacity(0.65))
        let titleColor: Color = isOutgoing ? Color.black.opacity(0.92) : theme.bubbles.incomingText
        let descriptionColor: Color =
            isOutgoing ? Color.black.opacity(0.78) : theme.bubbles.incomingText.opacity(0.75)
        let domainColor: Color =
            isOutgoing ? Color.black.opacity(0.65) : theme.bubbles.incomingText.opacity(0.60)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Group {
            if isLargeImage, let image = preview.image {
                let heroWidth = maxWidth ?? 290
                let ratio = preview.imageHeight / max(1, preview.imageWidth)
                let heroHeight = min(heroWidth, max(heroWidth * 0.5, heroWidth * ratio)).rounded(.up)
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(width: maxWidth, height: heroHeight)
                        .frame(maxWidth: .infinity)
                        .overlay { Image(uiImage: image).resizable().scaledToFill() }
                        .clipped()
                    modernMetadata(titleColor: titleColor, descriptionColor: descriptionColor, domainColor: domainColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                }
            } else {
                HStack(alignment: .center, spacing: 10) {
                    if let image = preview.image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    modernMetadata(titleColor: titleColor, descriptionColor: descriptionColor, domainColor: domainColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
            }
        }
        .frame(width: maxWidth, alignment: .leading)
        .frame(maxWidth: maxWidth == nil ? .infinity : nil, alignment: .leading)
        .background(cardFill)
        .clipShape(shape)
        .contentShape(shape)
    }

    private func modernMetadata(titleColor: Color, descriptionColor: Color, domainColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title = preview.title {
                Text(title)
                    .font(DiguesFont(size: 15, weight: .semibold))
                    .foregroundStyle(titleColor)
                    .lineLimit(2)
            }
            if let description = preview.description {
                Text(description)
                    .font(DiguesFont(size: 13))
                    .foregroundStyle(descriptionColor)
                    .lineLimit(2)
            }
            Text(preview.site)
                .font(DiguesFont(size: 12))
                .foregroundStyle(domainColor)
                .lineLimit(1)
        }
    }
}
