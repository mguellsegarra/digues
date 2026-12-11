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
        if let action { actionRow(action) } else { bubbleRow }
    }

    /// `/me waves` as "Name waves" in a puffy cloud, with two thought dots rising from the sender's avatar.
    private func actionRow(_ action: String) -> some View {
        let dotBridgeWidth: CGFloat = 21
        let cloudMaxWidth = max(
            120,
            DiguesMetrics.Bubble.maxWidth(for: containerWidth, isRegular: regularWidth)
                - DiguesMetrics.Bubble.groupAvatarColumnWidth - dotBridgeWidth - (isFailed ? 24 : 0))
        let font = DiguesTypography.messageBody()
        let fontSize = font.pointSize(for: dynamicTypeSize)
        let bodyAttributed = Self.actionBody(action)
        let measure = Self.actionTimestampMeasure(
            prefix: actionName, bodyPlain: String(bodyAttributed.characters).trimmingCharacters(in: .whitespaces),
            fontSize: fontSize)
        let textColor = message.isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText
        let nameColor =
            message.isOutgoing ? theme.bubbles.outgoingAccentText : theme.bubbles.groupAuthorColor(for: message.sender.id)
        let name = Text(actionName).fontWeight(.semibold).foregroundStyle(nameColor)

        let cloud = actionCloudContent(measure: measure, fontSize: fontSize) {
            Text("\(name)\(Text(bodyAttributed).italic())")
                .font(font)
                .foregroundStyle(textColor)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(minWidth: 82, minHeight: 48)
        .background {
            CumulusCloudBackground(isOutgoing: message.isOutgoing)
        }
        .background(HistoryBubbleMarker())
        .frame(maxWidth: cloudMaxWidth, alignment: message.isOutgoing ? .trailing : .leading)
        .padding(.bottom, 16)

        return HStack(alignment: .bottom, spacing: 0) {
            if message.isOutgoing { Spacer(minLength: 0) }
            if message.isOutgoing, isFailed {
                DeliveryFailedMarker().padding(.trailing, 4).padding(.bottom, 16)
            }
            if !message.isOutgoing {
                actionAvatar.padding(.leading, DiguesMetrics.Bubble.groupAvatarLeadingInset)
                CumulusThoughtDots(isOutgoing: false)
            }
            cloud
            if message.isOutgoing {
                CumulusThoughtDots(isOutgoing: true)
                actionAvatar.padding(.trailing, DiguesMetrics.Bubble.groupAvatarLeadingInset)
            }
            if !message.isOutgoing { Spacer(minLength: 0) }
        }
        .padding(.horizontal, DiguesMetrics.Bubble.edgeInset)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func actionCloudContent<Content: View>(
        measure: BubbleTextMeasure, fontSize: CGFloat, @ViewBuilder text: () -> Content
    ) -> some View {
        if reactions.isEmpty {
            BubbleTimestampLayout(
                measure: measure,
                fontSize: fontSize,
                inlineGap: DiguesMetrics.Bubble.timestampInlineGap + 2,
                baselineOffset: 1 - hairline
            ) {
                text()
                meta
            }
        } else {
            ReactionFooterLayout(hasText: true) {
                text()
                reactionChips
                meta
            }
        }
    }

    private var actionAvatar: some View {
        AvatarView(
            id: message.sender.id, name: actionName, coreColor: message.sender.color,
            image: message.sender.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
            size: DiguesMetrics.Bubble.groupAvatarSize
        )
    }

    /// CoreText measure for inline timestamp placement inside a thought cloud.
    private static func actionTimestampMeasure(prefix: String?, bodyPlain: String, fontSize: CGFloat) -> BubbleTextMeasure {
        let attributed = NSMutableAttributedString()
        if let prefix {
            let semi = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
            attributed.append(NSAttributedString(string: prefix + " ", attributes: [.font: semi]))
        }
        let italic = UIFont.italicSystemFont(ofSize: fontSize)
        attributed.append(NSAttributedString(string: bodyPlain, attributes: [.font: italic]))
        return BubbleTextMeasure(last: attributed, blocksAbove: false)
    }

    /// The action's own markup (bold, strike, code, links) on top of the cloud's italics; spoilers stay hidden.
    private static func actionBody(_ action: String) -> AttributedString {
        let inline = MessageMarkup.inline(action, lineSyntax: false)
        let source = inline.text as NSString
        var body = AttributedString(" ")
        for run in inline.runs {
            let text = source.substring(with: run.range)
            var part = AttributedString(
                run.style.contains(.spoiler) ? String(repeating: "⠿", count: min(run.range.length, 12)) : text)
            var intent: InlinePresentationIntent = []
            if run.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if run.style.contains(.strike) { intent.insert(.strikethrough) }
            if run.style.contains(.code) { intent.insert(.code) }
            part.inlinePresentationIntent = intent
            // Same link policy as the bubble: a hidden spoiler opens nothing, a masked link asks first.
            if let link = run.link, !run.style.contains(.spoiler) {
                part.link = run.hidesURL ? MessageTextAction.url(confirming: link) : link
            }
            body += part
        }
        return body
    }

    private var bubbleRow: some View {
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

    /// What follows `/me ` in a plain text message; such a message is drawn as a centred action pill.
    private var action: String? {
        message.viewType == "Text" && quote == nil ? MessageMarkup.meAction(message.text) : nil
    }

    /// Core calls the self contact "Me"; an action reads with the profile's own name.
    private var actionName: String { message.sender.id == 1 ? actions.selfName() ?? senderName : senderName }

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

// MARK: - Thought Clouds (/me actions)

/// Single-contour puffy cumulus cloud built from overlapping circles along a rounded-rect core.
private struct CumulusCloudShape: Shape {
    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: DiguesMetrics.Bubble.backgroundInset, dy: DiguesMetrics.Bubble.backgroundInset)
        guard rect.width > 16, rect.height > 16 else {
            return RoundedRectangle(cornerRadius: min(rect.width, rect.height) * 0.5, style: .continuous).path(in: rect)
        }

        let baseR = min(max(rect.height * 0.25, 14.0), 19.0)
        let insetX = min(baseR * 0.95, rect.width * 0.34)
        let insetY = min(baseR * 1.02, rect.height * 0.34)
        let core = rect.insetBy(dx: insetX, dy: insetY)
        // Cap corner radius so multi-line clouds keep full rectangular clearance at all four corners.
        let cr = min(core.width * 0.5, core.height * 0.5, 11)
        let sw = max(0, core.width - 2 * cr)
        let sh = max(0, core.height - 2 * cr)
        let quarterArc = 0.5 * .pi * cr
        let perimeter = 2 * sw + 2 * sh + 4 * quarterArc
        guard perimeter > 1 else { return Path(ellipseIn: rect) }

        let targetStep = baseR * 1.44
        var count = max(8, Int((perimeter / targetStep).rounded()))
        if count % 2 != 0 { count += 1 }
        let step = perimeter / CGFloat(count)
        let minSafeR = step * 0.65

        struct Puff {
            let center: CGPoint
            let radius: CGFloat
        }
        var puffs: [Puff] = []
        puffs.reserveCapacity(count)

        for i in 0..<count {
            let s = CGFloat(i) * step
            let pt = Self.pointOnRoundedRect(
                core, cornerRadius: cr, straightW: sw, straightH: sh, quarterArc: quarterArc, distance: s)
            let isTop = pt.y <= core.minY + 1.0
            let isBottom = pt.y >= core.maxY - 1.0
            let centerWeight = 1.0 - min(1.0, abs(pt.x - core.midX) / max(1, core.width * 0.5))
            // Subtle organic variation so wider clouds feel drawn rather than mechanically scalloped.
            let rhythm = sin(CGFloat(i) * 2.15) * 0.05
            var r = max(baseR, minSafeR)
            var center = pt
            if isTop {
                r *= (1.0 + 0.02 + 0.07 * centerWeight + rhythm)
                center.y = max(rect.minY + r, pt.y)
            } else if isBottom {
                r *= (0.98 + rhythm * 0.4)
                center.y = min(rect.maxY - r, pt.y)
            } else {
                r *= 0.96
                center.x = pt.x < core.midX ? max(rect.minX + r, pt.x) : min(rect.maxX - r, pt.x)
            }
            r = max(r, minSafeR)
            puffs.append(Puff(center: center, radius: r))
        }

        var joins: [CGPoint] = []
        joins.reserveCapacity(count)
        for i in 0..<count {
            let a = puffs[i]
            let b = puffs[(i + 1) % count]
            let dx = b.center.x - a.center.x
            let dy = b.center.y - a.center.y
            let d = hypot(dx, dy)
            guard d > 0.001 else {
                joins.append(a.center)
                continue
            }
            let ra = a.radius
            let rb = b.radius
            let ratio = (ra * ra - rb * rb + d * d) / (2 * d)
            let hSq = ra * ra - ratio * ratio
            let h = hSq > 0 ? sqrt(hSq) : 0
            let mx = a.center.x + ratio * (dx / d)
            let my = a.center.y + ratio * (dy / d)
            // Clockwise around core (+y down): outward normal is (dy/d, -dx/d).
            joins.append(CGPoint(x: mx + h * (dy / d), y: my + h * (-dx / d)))
        }

        var path = Path()
        path.move(to: joins[count - 1])
        for i in 0..<count {
            let puff = puffs[i]
            let startPt = joins[(i - 1 + count) % count]
            let endPt = joins[i]
            let startAngle = Angle(radians: atan2(startPt.y - puff.center.y, startPt.x - puff.center.x))
            let endAngle = Angle(radians: atan2(endPt.y - puff.center.y, endPt.x - puff.center.x))
            path.addArc(
                center: puff.center, radius: puff.radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        }
        path.closeSubpath()
        return path
    }

    private static func pointOnRoundedRect(
        _ rect: CGRect, cornerRadius cr: CGFloat, straightW sw: CGFloat, straightH sh: CGFloat,
        quarterArc: CGFloat, distance rawS: CGFloat
    ) -> CGPoint {
        var s = rawS
        let halfSH = sh * 0.5
        if s < halfSH { return CGPoint(x: rect.minX, y: rect.midY - s) }
        s -= halfSH
        if s < quarterArc {
            let angle = CGFloat.pi + (cr > 0 ? s / cr : 0)
            return CGPoint(x: rect.minX + cr + cos(angle) * cr, y: rect.minY + cr + sin(angle) * cr)
        }
        s -= quarterArc
        if s < sw { return CGPoint(x: rect.minX + cr + s, y: rect.minY) }
        s -= sw
        if s < quarterArc {
            let angle = -0.5 * CGFloat.pi + (cr > 0 ? s / cr : 0)
            return CGPoint(x: rect.maxX - cr + cos(angle) * cr, y: rect.minY + cr + sin(angle) * cr)
        }
        s -= quarterArc
        if s < sh { return CGPoint(x: rect.maxX, y: rect.minY + cr + s) }
        s -= sh
        if s < quarterArc {
            let angle = cr > 0 ? s / cr : 0
            return CGPoint(x: rect.maxX - cr + cos(angle) * cr, y: rect.maxY - cr + sin(angle) * cr)
        }
        s -= quarterArc
        if s < sw { return CGPoint(x: rect.maxX - cr - s, y: rect.maxY) }
        s -= sw
        if s < quarterArc {
            let angle = 0.5 * CGFloat.pi + (cr > 0 ? s / cr : 0)
            return CGPoint(x: rect.minX + cr + cos(angle) * cr, y: rect.maxY - cr + sin(angle) * cr)
        }
        s -= quarterArc
        return CGPoint(x: rect.minX, y: rect.maxY - cr - min(s, halfSH))
    }
}

private struct CumulusCloudBackground: View {
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    var body: some View {
        let shape = CumulusCloudShape()
        let strokeColor: Color? =
            (isOutgoing ? theme.bubbles.outgoingStroke : theme.bubbles.incomingStroke)
            ?? (theme.isDark ? Color.white.opacity(isOutgoing ? 0.14 : 0.12) : nil)
        ZStack {
            if isOutgoing, theme.bubbles.outgoingFillColors.count > 1 {
                shape.fill(LinearGradient(colors: theme.bubbles.outgoingFillColors, startPoint: .top, endPoint: .bottom))
            } else {
                shape.fill(isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill)
            }
            if let strokeColor {
                shape.stroke(
                    strokeColor,
                    style: StrokeStyle(
                        lineWidth: hairline + DiguesMetrics.Bubble.strokeExtraWidth, lineCap: .round, lineJoin: .round))
            }
        }
        .shadow(color: Color.black.opacity(theme.isDark ? 0.20 : 0.06), radius: 3, y: 1)
    }
}

/// Two graduated dots rising diagonally from the avatar's upper-inner shoulder to the cumulus cloud.
private struct CumulusThoughtDots: View {
    let isOutgoing: Bool
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    var body: some View {
        let width: CGFloat = 21
        let height = DiguesMetrics.Bubble.groupAvatarSize
        let fill = isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill
        let stroke: Color? =
            (isOutgoing ? theme.bubbles.outgoingStroke : theme.bubbles.incomingStroke)
            ?? (theme.isDark ? Color.white.opacity(isOutgoing ? 0.16 : 0.14) : nil)
        let dots: [(x: CGFloat, y: CGFloat, diameter: CGFloat)] = [
            (5.5, 12.0, 5.5),
            (14.5, 4.0, 9.5),
        ]
        ZStack {
            ForEach(dots, id: \.diameter) { dot in
                let x = isOutgoing ? width - dot.x : dot.x
                Circle()
                    .fill(fill)
                    .overlay {
                        if let stroke {
                            Circle().stroke(stroke, lineWidth: hairline + DiguesMetrics.Bubble.strokeExtraWidth)
                        }
                    }
                    .frame(width: dot.diameter, height: dot.diameter)
                    .position(x: x, y: dot.y)
            }
        }
        .frame(width: width, height: height)
        .shadow(color: Color.black.opacity(theme.isDark ? 0.20 : 0.06), radius: 2, y: 1)
        .accessibilityHidden(true)
    }
}
