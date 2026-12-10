import Chatmail
import SwiftUI

/// One message bubble: incoming on the left (group avatar column), outgoing on the right.
struct MessageRow: View {
    let message: ChatMessage
    let position: BubbleMergePosition
    let showsName: Bool
    let showsAvatar: Bool
    /// Incoming group rows keep the avatar column so a cluster stays aligned.
    var reservesAvatarColumn = false
    var containerWidth: CGFloat = 390
    var regularWidth = false
    /// Photos and videos drawn as one mosaic; `message` is the last of them.
    var album: [ChatMessage] = []
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.bubbleCornerRadius) private var cornerRadius
    @Environment(\.chatActions) private var actions
    @AppStorage(LinkPreviewStore.enabledKey) private var linkPreviewsEnabled = false
    @State private var linkPreview: LinkPreview?

    private var direction: BubbleDirection { message.isOutgoing ? .outgoing : .incoming }
    private var kind: BubbleContentKind { BubbleContentKind(message) }
    private var isFailed: Bool { message.isOutgoing && message.state == 24 }
    /// An album shows every picture's reactions; each chip reacts to its own picture.
    private var reactions: [OwnedReaction] {
        (album.isEmpty ? [message] : album).flatMap { owner in
            (owner.reactions?.reactions ?? []).map { OwnedReaction(owner: owner, reaction: $0) }
        }
    }
    private var reactionsOutsideBubble: Bool { message.reactionsOutsideBubble(album: album) }
    private var isForwarded: Bool { message.isForwarded ?? false }
    /// An album's reply sits on its first picture.
    private var quote: MessageQuote? { (album.first ?? message).quote }
    private var hasHeader: Bool { showsName || isForwarded || quote != nil }
    /// A failed message drops the check from its date and shows the red marker instead.
    private var status: MessageDeliveryStatus? { isFailed ? nil : MessageDeliveryStatus(coreState: message.state) }

    @Environment(\.historySearchQuery) private var searchQuery

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if message.isOutgoing { Spacer(minLength: 0) }
            if showsAvatar {
                AvatarView(
                    id: message.sender.id, name: senderName, coreColor: message.sender.color,
                    image: message.sender.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                    size: DiguesMetrics.Bubble.groupAvatarSize
                )
                .padding(.leading, DiguesMetrics.Bubble.groupAvatarLeadingInset)
            } else if reservesAvatarColumn {
                Color.clear.frame(width: DiguesMetrics.Bubble.groupAvatarColumnWidth, height: 1)
            }
            OutsideReactionsLayout(isOutgoing: message.isOutgoing) {
                bubble.background(HistoryBubbleMarker())
                if reactionsOutsideBubble { reactionChips }
            }
            .frame(maxWidth: maxBubbleWidth, alignment: message.isOutgoing ? .trailing : .leading)
            if isFailed {
                // 24pt column, the 22pt marker 2pt off the bubble edge.
                DeliveryFailedMarker().padding(.leading, 2)
            }
            if !message.isOutgoing { Spacer(minLength: 0) }
        }
        .padding(.horizontal, DiguesMetrics.Bubble.edgeInset)
        .padding(.top, position == .first || position == .standalone ? clusterEndInset : 0)
        .padding(.bottom, position == .last || position == .standalone ? clusterEndInset : 0)
        .padding(.vertical, kind == .sticker || kind == .emoji ? DiguesMetrics.Bubble.backgroundInset : 0)
    }

    private var clusterEndInset: CGFloat { DiguesMetrics.Bubble.clusterEndInset + hairline }
    private var textSideInset: CGFloat {
        regularWidth ? DiguesMetrics.Bubble.regularTextHorizontalInset : DiguesMetrics.Bubble.textHorizontalInset
    }

    private var fileFooterInsets: EdgeInsets {
        guard !message.text.isEmpty else { return EdgeInsets(top: 5, leading: 3, bottom: 0, trailing: 0) }
        let gap: CGFloat = message.viewType == "Audio" ? 5 : 12
        return EdgeInsets(top: gap + hairline, leading: textSideInset - 9, bottom: 0, trailing: textSideInset - 12)
    }

    private var maxBubbleWidth: CGFloat {
        DiguesMetrics.Bubble.maxWidth(for: containerWidth, isRegular: regularWidth)
            - (reservesAvatarColumn ? DiguesMetrics.Bubble.groupAvatarColumnWidth : 0)
            - (isFailed ? 24 : 0)
    }

    private var senderName: String { message.overrideSenderName ?? message.sender.displayName }

    // MARK: Bubble kinds

    @ViewBuilder private var bubble: some View {
        switch kind {
        case .sticker:
            StickerContent(message: message, status: status)
        case .emoji:
            // Large emoji, no bubble, the date pill under it.
            VStack(alignment: .trailing, spacing: 2) {
                let emoji = message.text.filter { !$0.isWhitespace }
                AttributedString(emoji).markingSearch(searchQuery)
                    .textRenderer(SearchMatchRenderer(isDark: theme.isDark))
                    .font(DiguesTypography.standaloneEmoji)
                MediaTimestampPill(date: message.date, isEdited: message.isEdited ?? false, status: status, isBlurred: true)
            }
            // Lines up with the bubble bodies, past the tail gutter.
            .padding(message.isOutgoing ? .trailing : .leading, DiguesMetrics.Bubble.tailProtrusion)
        case .media where album.count > 1:
            AlbumBubbleContent(
                messages: album,
                maxWidth: maxBubbleWidth - 2 * DiguesMetrics.Bubble.mediaInset - DiguesMetrics.Bubble.tailProtrusion,
                clip: mediaClip,
                showsHeader: hasHeader,
                showsFooter: !message.text.isEmpty || (!reactions.isEmpty && !reactionsOutsideBubble),
                status: status
            ) {
                header.padding(.top, headerTop - DiguesMetrics.Bubble.mediaInset).padding(.bottom, headerBottomGap)
            } footer: {
                bodyAndFooter(text: message.text.isEmpty ? nil : message.text)
            }
            .padding(DiguesMetrics.Bubble.mediaInset)
            .padding(message.isOutgoing ? .trailing : .leading, DiguesMetrics.Bubble.tailProtrusion)
            .background(BubbleBackground(direction: direction, position: mediaPosition))
        case .media:
            MediaBubbleContent(
                message: message,
                maxWidth: maxBubbleWidth - 2 * DiguesMetrics.Bubble.mediaInset - DiguesMetrics.Bubble.tailProtrusion,
                clip: mediaClip,
                showsHeader: hasHeader,
                showsFooter: !message.text.isEmpty || (!reactions.isEmpty && !reactionsOutsideBubble),
                status: status
            ) {
                header.padding(.top, headerTop - DiguesMetrics.Bubble.mediaInset).padding(.bottom, headerBottomGap)
            } footer: {
                bodyAndFooter(text: message.text.isEmpty ? nil : message.text)
            }
            .padding(DiguesMetrics.Bubble.mediaInset)
            // Keep media out of the tail gutter that BubbleShape reserves on the tail side.
            .padding(message.isOutgoing ? .trailing : .leading, DiguesMetrics.Bubble.tailProtrusion)
            .background(BubbleBackground(direction: direction, position: mediaPosition))
        case .file:
            // A file caption uses the same text edges and final baseline as an ordinary message.
            BubbleColumnLayout {
                if hasHeader {
                    header
                        .padding(.leading, textSideInset - 9)
                        .padding(.trailing, textSideInset - 12)
                        .padding(.top, headerTop - 15)
                        .padding(.bottom, quote != nil ? 15 : 10)
                        .fillsBubbleColumn()
                }
                if message.viewType == "Webxdc" {
                    WebxdcBubbleRow(message: message, showsMeta: message.text.isEmpty && reactions.isEmpty) { meta }
                        .fillsBubbleColumn()
                } else {
                    FileBubbleRow(message: message) {
                        if message.text.isEmpty && reactions.isEmpty { meta }
                    }
                    .fillsBubbleColumn()
                }
                if !message.text.isEmpty || !reactions.isEmpty {
                    bodyAndFooter(text: message.text.isEmpty ? nil : message.text)
                        .padding(fileFooterInsets)
                        .fillsBubbleColumn()
                }
            }
            .padding(
                EdgeInsets(
                    top: 15, leading: 9, bottom: message.text.isEmpty ? 15 : DiguesMetrics.Bubble.textBottomInset - hairline,
                    trailing: 12)
            )
            .padding(message.isOutgoing ? .trailing : .leading, DiguesMetrics.Bubble.tailProtrusion)
            .background(BubbleBackground(direction: direction, position: position))
        case .location:
            let caption = message.isLiveLocationStart || message.text.isEmpty ? nil : message.text
            LocationBubbleContent(
                message: message,
                width: min(270, maxBubbleWidth - 2 * DiguesMetrics.Bubble.mediaInset - DiguesMetrics.Bubble.tailProtrusion),
                clip: mediaClip,
                showsHeader: hasHeader,
                showsFooter: message.isLiveLocationStart || caption != nil
                    || (!reactions.isEmpty && !reactionsOutsideBubble),
                status: status
            ) {
                header.padding(.top, headerTop - DiguesMetrics.Bubble.mediaInset).padding(.bottom, headerBottomGap)
            } footer: {
                bodyAndFooter(text: caption)
            }
            .padding(DiguesMetrics.Bubble.mediaInset)
            .padding(message.isOutgoing ? .trailing : .leading, DiguesMetrics.Bubble.tailProtrusion)
            .background(BubbleBackground(direction: direction, position: mediaPosition))
        case .call:
            textColumn { CallBubbleRow(message: message, info: actions.callInfo(message)) }
                .background(BubbleBackground(direction: direction, position: position))
        case .voice:
            BubbleColumnLayout {
                if hasHeader {
                    // The header keeps a 15pt top inset: 15pt below a reply, 10pt below a name.
                    header.padding(.top, headerTop - 15).padding(.bottom, quote != nil ? 15 : 10).fillsBubbleColumn()
                }
                VoiceMessageView(message: message, constrainedWidth: maxBubbleWidth - 21 - DiguesMetrics.Bubble.tailProtrusion)
                if !message.text.isEmpty || !reactions.isEmpty {
                    bodyAndFooter(text: message.text.isEmpty ? nil : message.text)
                        .padding(message.text.isEmpty ? EdgeInsets(top: 5, leading: 0, bottom: 0, trailing: 0) : fileFooterInsets)
                        .fillsBubbleColumn()
                }
            }
            .padding(
                EdgeInsets(
                    top: 15, leading: 9, bottom: message.text.isEmpty ? 15 : DiguesMetrics.Bubble.textBottomInset - hairline,
                    trailing: 12)
            )
            .padding(message.isOutgoing ? .trailing : .leading, DiguesMetrics.Bubble.tailProtrusion)
            .background(BubbleBackground(direction: direction, position: position))
        case .text:
            textColumn {
                if let preview = shownPreview {
                    // Link preview layout: text, the block 3pt (less a pixel) under it, the date on its own line
                    // 3pt (plus a pixel) under the block. The block takes the full column, so a preview widens the
                    // bubble to its maximum.
                    VStack(alignment: .leading, spacing: 0) {
                        textView(bodyText).fixedSize(horizontal: false, vertical: true)
                        LinkPreviewBlock(preview: preview, isOutgoing: message.isOutgoing)
                            .padding(.top, 3 - hairline).padding(.bottom, 3 + hairline)
                        bodyAndFooter(text: nil)
                    }
                } else {
                    bodyAndFooter(text: bodyText, fillsWidth: hasHeader)
                }
            }
            .background(BubbleBackground(direction: direction, position: position))
            .task(id: previewURL) {
                guard let url = previewURL, linkPreview?.url != url else { return }
                if let cached = LinkPreviewStore.cached(url) { linkPreview = cached; return }
                let loaded = await LinkPreviewStore.load(url)
                // The history animates the row's new height (ChatHistoryViewController.updateHeight).
                if !Task.isCancelled { linkPreview = loaded }
            }
        }
    }

    /// Header (name, forward line, reply quote) over `content`, with the text bubble insets.
    private func textColumn<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        var insets = direction.textContentInsets(hairline: hairline, horizontalInset: textSideInset)
        let bodyTop = insets.top
        if hasHeader { insets.top = 0 }
        return BubbleColumnLayout {
            if hasHeader { header.padding(.top, headerTop).padding(.bottom, headerBottomGap).fillsBubbleColumn() }
            content()
                .padding(.top, hasHeader ? (quote != nil ? bodyTop : 1 + hairline) : 0)
                .fillsBubbleColumn(hasHeader && shownPreview == nil)
        }
        .padding(insets)
        .frame(minHeight: DiguesMetrics.Bubble.minHeight)
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        // A VStack, not BubbleColumnLayout: measured unconstrained it keeps its natural width, and placed at the
        // column width the reply block stretches across the bubble.
        VStack(alignment: .leading, spacing: 2) {
            if showsName {
                Text(senderName)
                    .font(DiguesTypography.bubbleGroupAuthor)
                    .foregroundStyle(theme.bubbles.groupAuthorColor(for: message.sender.id))
                    .lineLimit(1)
                    // A name widens the bubble to its width + 8 + the side insets.
                    .padding(.trailing, 8)
            }
            if isForwarded { ForwardedHeaderView(isOutgoing: message.isOutgoing) }
            if let quote {
                ReplyQuoteView(quote: quote, isOutgoing: message.isOutgoing).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Bubble header: a name or forward line starts 7pt down, a reply alone 11pt.
    private var headerTop: CGFloat { showsName || isForwarded ? 7 : 11 }
    /// Media starts 4pt under a name or forward line, 9pt under a reply.
    private var headerBottomGap: CGFloat { kind == .media || kind == .location ? (quote != nil ? 9 : 4) : 0 }

    // MARK: Body + footer

    /// Text with the date inline (BubbleTimestampLayout), or text over reaction rows sharing their last row with
    /// the date.
    @ViewBuilder private func bodyAndFooter(text: String?, fillsWidth: Bool = true) -> some View {
        if reactions.isEmpty {
            if let text {
                BubbleTimestampLayout(
                    measure: FormattedMessageText.timestampMeasure(MessageMarkup.format(text), base: bodySize),
                    baselineOffset: 1 - hairline, fillsWidth: fillsWidth
                ) {
                    textView(text)
                    meta
                }
            } else {
                meta.frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .trailing)
            }
        } else {
            // Beside the reactions of a captionless file or voice message the date sits 1pt lower.
            let drop: CGFloat = text == nil && (kind == .file || kind == .voice) ? 1 : 0
            reactionsAndMeta(hasText: text != nil, fillsWidth: fillsWidth, dateDrop: drop) { if let text { textView(text) } }
        }
    }

    private func reactionsAndMeta<Lead: View>(
        hasText: Bool, fillsWidth: Bool = false, dateDrop: CGFloat = 0,
        @ViewBuilder lead: () -> Lead
    ) -> some View {
        ReactionFooterLayout(hasText: hasText, fillsWidth: fillsWidth, dateDrop: dateDrop) {
            lead()
            reactionChips
            meta
        }
    }

    private var reactionChips: some View {
        ForEach(reactions) { item in
            ReactionChip(reaction: item.reaction, isOutgoing: message.isOutgoing) {
                actions.react(item.owner, item.reaction.isFromSelf ? nil : item.reaction.emoji)
            }
        }
    }

    private func textView(_ text: String) -> some View {
        FormattedMessageText(formatted: MessageMarkup.format(text), isOutgoing: message.isOutgoing, base: bodySize)
            // A reused cell starts the next message with spoilers hidden.
            .id(message.id)
            .padding(.bottom, DiguesTypography.messageLineSpacing(size: bodySize))
    }

    /// Body point size at the current text size; the date placement measures text at the same size.
    private var bodySize: CGFloat { DiguesTypography.messageBody().pointSize(for: dynamicTypeSize) }

    // MARK: Link preview

    private var previewURL: URL? {
        linkPreviewsEnabled && message.viewType == "Text" && !message.text.isEmpty && !actions.hidesLinkPreview(message)
            ? MessageLinks.firstWebURL(in: message.text) : nil
    }

    /// The loaded preview, or the cached one so the sizing pass and the first frame already include it.
    private var shownPreview: LinkPreview? {
        guard let url = previewURL else { return nil }
        if let linkPreview, linkPreview.url == url { return linkPreview }
        return LinkPreviewStore.cached(url)
    }

    private var meta: some View {
        BubbleTimestampView(
            date: message.date, isOutgoing: message.isOutgoing, isEdited: message.isEdited ?? false, status: status)
    }

    private var bodyText: String {
        message.text.isEmpty ? (message.fileName ?? "") : message.text
    }

    /// Media corners: bubble corner minus 1 (15 / 7 by default), square where the media meets a header or caption,
    /// and on the tail side a square corner that flares into the tail (MediaClipShape).
    private var mediaClip: MediaClipShape {
        let r = BubbleCornerRadii.resolve(direction: direction, position: mediaPosition, mainRadius: cornerRadius)
        func corner(_ radius: CGFloat) -> CGFloat { radius - 1 }
        let top: (CGFloat) -> CGFloat = { hasHeader ? 0 : corner($0) }
        let bottomOpen = message.text.isEmpty && (reactions.isEmpty || reactionsOutsideBubble)
        let radii = RectangleCornerRadii(
            topLeading: top(r.topLeft),
            bottomLeading: bottomOpen ? corner(r.bottomLeft) : 0,
            bottomTrailing: bottomOpen ? corner(r.bottomRight) : 0,
            topTrailing: top(r.topRight))
        let tail: HorizontalEdge? = bottomOpen && mediaPosition.drawsTail ? (message.isOutgoing ? .trailing : .leading) : nil
        return MediaClipShape(radii: radii, tail: tail)
    }

    private var mediaPosition: BubbleMergePosition { reactionsOutsideBubble ? position.mergedBelow : position }
}

private struct OwnedReaction: Identifiable {
    let owner: ChatMessage
    let reaction: MessageReactions.Reaction
    var id: String { "\(owner.id)-\(reaction.emoji)" }
}
