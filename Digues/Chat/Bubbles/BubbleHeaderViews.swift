import Chatmail
import SwiftUI

/// Reply quote at the top of a bubble, on an inline block background.
struct ReplyQuoteView: View {
    let quote: MessageQuote
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.chatActions) private var actions

    var body: some View {
        HStack(spacing: 6) {
            if let path = quote.image {
                // Keep the same slot while a quoted image is unavailable.
                accent.opacity(0.12)
                    .frame(width: 32, height: 32)
                    .overlay {
                        if let image = UIImage.downsampled(contentsOfFile: path, maxPixelSize: 120) {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let author {
                    Text(author).font(DiguesTypography.replyAuthor).foregroundStyle(accent)
                }
                Text(snippet)
                    .font(DiguesTypography.replySnippet)
                    .foregroundStyle(isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(InlineBlockBackground(color: accent))
        .contentShape(Rectangle())
        .onTapGesture { if let id = quote.messageId { actions.jumpTo(id) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(quote.messageId == nil ? [] : .isButton)
    }

    private var author: String? {
        quote.kind == "JustText" ? nil : (quote.overrideSenderName ?? quote.authorDisplayName)
    }

    private var snippet: String {
        MessageMarkup.preview(quote.text).split(whereSeparator: \.isNewline).joined(separator: " ")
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

/// Reaction button: 30pt capsule, 20pt emoji, medium 11 count.
struct ReactionChip: View {
    let reaction: MessageReactions.Reaction
    let isOutgoing: Bool
    let action: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2) {
                Text(reaction.emoji)
                    .font(.system(size: 17))
                    // The 17pt emoji is wider than 20pt; fixedSize lets it overflow the slot instead of clipping.
                    .fixedSize()
                    .frame(width: 20, height: 20)
                if reaction.count > 0 {
                    Text(BubbleFormat.compactCount(Int(reaction.count)))
                        .font(DiguesTypography.reactionCount)
                        .monospacedDigit()
                        .foregroundStyle(reaction.isFromSelf ? colors.activeForeground ?? bubbleFill : colors.inactiveForeground)
                }
            }
            .padding(.leading, 11)
            // Without a count the chip is 41pt wide.
            .padding(.trailing, reaction.count > 0 ? 11 : 10)
            .frame(height: 30)
            .background(Capsule().fill(reaction.isFromSelf ? colors.activeBackground : colors.inactiveBackground))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(reaction.emoji) \(reaction.count.formatted())"))
        .accessibilityAddTraits(reaction.isFromSelf ? .isSelected : [])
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
            .accessibilityLabel("Failed to send")
    }
}
