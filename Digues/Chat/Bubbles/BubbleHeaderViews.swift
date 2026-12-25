import Chatmail
import SwiftUI

/// Reply quote at the top of a bubble.
struct ReplyQuoteView: View {
    let quote: MessageQuote
    let isOutgoing: Bool
    var sharpTop = false
    var sharpBottom = true
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions
    @Environment(RowEntrance.self) private var entrance: RowEntrance?

    var body: some View {
        modernBody
            .contentShape(Rectangle())
            .onTapGesture {
                guard quote.messageId != nil else { return }
                actions.lastBubbleActionAt = CACurrentMediaTime()
                actions.jumpToQuote(quote)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(quote.messageId == nil ? [] : .isButton)
    }

    private var modernBody: some View {
        let topR: CGFloat = sharpTop ? 4 : 10
        let bottomR: CGFloat = sharpBottom ? 4 : 10
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topR,
            bottomLeadingRadius: bottomR,
            bottomTrailingRadius: bottomR,
            topTrailingRadius: topR,
            style: .continuous
        )
        let stripeColor: Color =
            isOutgoing
            ? Color.white.opacity(0.80)
            : (theme.isDark ? Color.white.opacity(0.48) : accent)
        let fillColor: Color =
            isOutgoing
            ? Color.white.opacity(theme.isDark ? 0.48 : 0.60)
            : (theme.isDark ? Color.white.opacity(0.16) : accent.opacity(0.12))
        let authorColor: Color = isOutgoing ? Color.black.opacity(0.92) : theme.bubbles.incomingText
        let snippetColor: Color = isOutgoing ? Color.black.opacity(0.86) : theme.bubbles.incomingText.opacity(0.92)

        return VStack(alignment: .leading, spacing: 2) {
            if let author {
                Text(author).font(DiguesTypography.replyAuthor).foregroundStyle(authorColor)
                    .lineLimit(1)
                    .background(SendSourceMarker(kind: .quoteTitle))
            }
            Text(snippet)
                .font(DiguesTypography.replySnippet)
                .foregroundStyle(snippetColor)
                .lineLimit(2)
                .background(SendSourceMarker(kind: .quoteText))
        }
        .opacity(entrance?.quoteTextHidden == true ? 0 : 1)
        .padding(.leading, 12)
        .padding(.trailing, quote.image != nil ? 52 : 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: quote.image != nil ? 44 : nil, alignment: .leading)
        .overlay(alignment: .trailing) {
            if let path = quote.image {
                quoteThumbnail(path: path, maxPixelSize: 160)
                    .frame(width: 44)
                    .clipped()
                    .background(SendSourceMarker(kind: .quoteImage))
                    .opacity(entrance?.quoteTextHidden == true ? 0 : 1)
                    .accessibilityHidden(true)
            }
        }
        .background {
            shape
                .fill(fillColor)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(stripeColor)
                        .frame(width: 4)
                }
                .opacity(entrance?.quoteBackgroundHidden == true ? 0 : 1)
                .background(SendSourceMarker(kind: .quoteBackground))
        }
        .clipShape(shape)
    }

    private func quoteThumbnail(path: String, maxPixelSize: Int) -> some View {
        // Keep the same slot while a quoted image is unavailable or hidden as a spoiler.
        accent.opacity(0.12)
            .overlay {
                if actions.isQuoteSpoiler(quote) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isOutgoing ? Color.black.opacity(0.65) : accent)
                } else if path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") {
                    LottieStickerView(path: path, motion: .still)
                } else if let image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: maxPixelSize) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
    }

    private var author: String? {
        quote.kind == "JustText" ? nil : (quote.overrideSenderName ?? quote.authorDisplayName)
    }

    private var snippet: String {
        let cleans = UserDefaults.standard.bool(forKey: PastedLinkCleaner.receivedKey)
        return MessageMarkup.preview(PastedLinkCleaner.cleanedShown(quote.text, enabled: cleans) ?? quote.text).split(
            whereSeparator: \.isNewline
        ).joined(separator: " ")
    }

    private var accent: Color {
        isOutgoing
            ? theme.bubbles.outgoingAccentText : (Color(coreHex: quote.authorDisplayColor) ?? theme.bubbles.incomingAccentText)
    }
}

/// 4pt rounded block with a 3pt leading stripe and a 10% tint.
struct InlineBlockBackground: View {
    let color: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        shape.fill(color.opacity(0.1))
            .overlay(alignment: .leading) { color.frame(width: 3) }
            .clipShape(shape)
    }
}

/// Delta Chat keeps no original author, so the header is a single "Forwarded message" line.
struct ForwardedHeaderView: View {
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Text("Forwarded message")
            .font(DiguesTypography.forwardPrefix)
            .foregroundStyle(isOutgoing ? theme.bubbles.outgoingAccentText : theme.bubbles.incomingAccentText)
            .lineLimit(1)
    }
}

/// Reaction button: 24pt cutout capsule.
struct ReactionChip: View {
    let reaction: MessageReactions.Reaction
    var reactors: MessageReactors?
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    private static let modernAvatarSize: CGFloat = 16
    private static let modernAvatarStep: CGFloat = 11

    var body: some View {
        let avatars = reactors?.avatars(for: reaction)
        Button(action: action) {
            modernBody(avatars: avatars)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            Text(
                verbatim: avatars.map { MessageReactors.spokenLabel($0, emoji: reaction.emoji) }
                    ?? "\(reaction.emoji) \(reaction.count.formatted())")
        )
        .accessibilityAddTraits(reaction.isFromSelf ? .isSelected : [])
    }

    private func modernBody(avatars: [ContactInfo]?) -> some View {
        let cutoutColor = theme.wallpaper.baseBackground
        let pillFill: Color =
            if reaction.isFromSelf {
                theme.isDark ? Color(hex: 0x5E5E66) : Color(hex: 0xB9B9BF)
            } else {
                theme.isDark ? Color(hex: 0x242426) : Color(hex: 0xEFEFF1)
            }
        let countColor: Color =
            if reaction.isFromSelf {
                theme.isDark ? Color(hex: 0xE5E5EA) : Color(hex: 0x1B1B1D)
            } else {
                theme.list.secondaryText
            }
        return HStack(spacing: avatars == nil ? 2 : 4) {
            Text(reaction.emoji)
                .font(.system(size: 14))
                .fixedSize()
                .frame(width: 16, height: 16)
            if let avatars {
                avatarStack(avatars, size: Self.modernAvatarSize, step: Self.modernAvatarStep)
            } else if reaction.count > 1 {
                Text(BubbleFormat.compactCount(Int(reaction.count)))
                    .font(DiguesFont(size: 12, weight: .bold, monospacedDigit: true))
                    .foregroundStyle(countColor)
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, avatars != nil ? 4 : 7)
        .frame(minHeight: 24)
        .background {
            Capsule()
                .fill(cutoutColor)
                .overlay(Capsule().inset(by: 1).fill(pillFill))
        }
    }

    /// Overlapping avatars; each one cuts a gap into the one before it, so the chip shows through on any fill.
    private func avatarStack(_ contacts: [ContactInfo], size: CGFloat, step: CGFloat) -> some View {
        return ZStack(alignment: .leading) {
            ForEach(Array(contacts.enumerated()), id: \.element.id) { index, contact in
                AvatarView(
                    id: contact.id, name: contact.displayName, coreColor: contact.color,
                    image: contact.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 60) },
                    size: size
                )
                .mask {
                    Rectangle()
                        .overlay {
                            if index < contacts.count - 1 {
                                Circle().frame(width: size + 3, height: size + 3).offset(x: step).blendMode(.destinationOut)
                            }
                        }
                        .compositingGroup()
                }
                .offset(x: CGFloat(index) * step)
            }
        }
        .frame(width: size + CGFloat(contacts.count - 1) * step, height: size, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// The red 22pt marker beside a failed outgoing bubble.
struct DeliveryFailedMarker: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Circle()
            .fill(theme.bubbles.failedIndicator)
            .frame(width: 22, height: 22)
            .overlay {
                Text("!").font(DiguesSystemFont.font(size: 15, weight: .bold)).foregroundStyle(.white)
            }
            .accessibilityLabel("Not sent")
    }
}
