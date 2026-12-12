import Chatmail
import SwiftUI

/// Reply quote at the top of a bubble, on an inline block background.
struct ReplyQuoteView: View {
    let quote: MessageQuote
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions
    @Environment(RowEntrance.self) private var entrance: RowEntrance?

    var body: some View {
        HStack(spacing: 6) {
            if let path = quote.image {
                // Keep the same slot while a quoted image is unavailable.
                accent.opacity(0.12)
                    .frame(width: 32, height: 32)
                    .overlay {
                        if path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") {
                            LottieStickerView(path: path, motion: .still)
                        } else if let image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: 120) {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .background(SendSourceMarker(kind: .quoteImage))
                    .opacity(entrance?.quoteTextHidden == true ? 0 : 1)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let author {
                    Text(author).font(DiguesTypography.replyAuthor).foregroundStyle(accent)
                        .background(SendSourceMarker(kind: .quoteTitle))
                }
                Text(snippet)
                    .font(DiguesTypography.replySnippet)
                    .foregroundStyle(isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
                    .background(SendSourceMarker(kind: .quoteText))
            }
            .lineLimit(1)
            .opacity(entrance?.quoteTextHidden == true ? 0 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background {
            InlineBlockBackground(color: accent)
                .opacity(entrance?.quoteBackgroundHidden == true ? 0 : 1)
                .background(SendSourceMarker(kind: .quoteBackground))
        }
        .contentShape(Rectangle())
        .onTapGesture { if quote.messageId != nil { actions.jumpToQuote(quote) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(quote.messageId == nil ? [] : .isButton)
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

/// Reaction button: 30pt capsule, 20pt emoji, then up to three reactors' avatars or a medium 11 count.
struct ReactionChip: View {
    let reaction: MessageReactions.Reaction
    let isOutgoing: Bool
    var reactors: MessageReactors?
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    private static let avatarSize: CGFloat = 20
    /// Each avatar after the first covers the previous one's trailing third.
    private static let avatarStep: CGFloat = 14

    var body: some View {
        let avatars = reactors?.avatars(for: reaction)
        Button(action: action) {
            HStack(spacing: avatars == nil ? 2 : 4) {
                Text(reaction.emoji)
                    .font(.system(size: 17))
                    // The 17pt emoji is wider than 20pt; fixedSize lets it overflow the slot instead of clipping.
                    .fixedSize()
                    .frame(width: 20, height: 20)
                if let avatars {
                    avatarStack(avatars)
                } else if reaction.count > 0 {
                    Text(BubbleFormat.compactCount(Int(reaction.count)))
                        .font(DiguesTypography.reactionCount)
                        .monospacedDigit()
                        .foregroundStyle(reaction.isFromSelf ? colors.activeForeground ?? bubbleFill : colors.inactiveForeground)
                }
            }
            .padding(.leading, 11)
            // Without a count the chip is 41pt wide; avatars sit 5pt from the end, like the emoji's optical inset.
            .padding(.trailing, avatars != nil ? 5 : reaction.count > 0 ? 11 : 10)
            .frame(height: 30)
            .background(Capsule().fill(reaction.isFromSelf ? colors.activeBackground : colors.inactiveBackground))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            Text(
                verbatim: avatars.map { MessageReactors.spokenLabel($0, emoji: reaction.emoji) }
                    ?? "\(reaction.emoji) \(reaction.count.formatted())")
        )
        .accessibilityAddTraits(reaction.isFromSelf ? .isSelected : [])
    }

    /// Overlapping avatars; each one cuts a gap into the one before it, so the chip shows through on any fill.
    private func avatarStack(_ contacts: [ContactInfo]) -> some View {
        let size = Self.avatarSize, step = Self.avatarStep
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

    private var colors: DiguesTheme.BubbleColors.ReactionColors {
        isOutgoing ? theme.bubbles.outgoingReaction : theme.bubbles.incomingReaction
    }
    /// A clear active foreground shows the bubble through the count.
    private var bubbleFill: Color { isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill }
}

/// The red 22pt marker beside a failed outgoing bubble.
struct DeliveryFailedMarker: View {
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Circle()
            .fill(theme.bubbles.failedIndicator)
            .frame(width: 22, height: 22)
            .overlay {
                Text("!").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            .accessibilityLabel("Not sent")
    }
}
