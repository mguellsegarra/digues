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
    /// Whether this row is the newest outgoing message in the conversation.
    var isLastOutgoing = false
    var burstPosition: BubbleMergePosition? = nil
    var hidesBurstFooter = false
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.bubbleCornerRadius) private var cornerRadius
    @Environment(\.bubbleAuxiliaryRadius) private var auxiliaryRadius
    @Environment(\.bubbleTailGutter) private var tailGutter
    @Environment(\.modernChat) private var modernChat
    @Environment(\.modernFontFamily) private var modernFontFamily
    @Environment(\.modernBubbleFill) private var modernBubbleFill
    @Environment(\.chatActions) private var actions
    @Environment(\.historyMentions) private var mentions
    @Environment(\.historyLinksCommands) private var linksCommands
    @Environment(\.forceShowLinkPreviews) private var forceShowLinkPreviews
    @Environment(RowEntrance.self) private var entrance: RowEntrance?
    @AppStorage(LinkPreviewStore.enabledKey) private var linkPreviewsEnabled = false
    @AppStorage(PastedLinkCleaner.receivedKey) private var cleansReceivedLinks = false
    @State private var linkPreview: LinkPreview?

    private var cleanedText: String? { PastedLinkCleaner.cleanedReceived(message, enabled: cleansReceivedLinks) }
    /// The text as drawn: received links without tracking when that setting is on.
    private var shownText: String { cleanedText ?? message.text }

    private var direction: BubbleDirection { message.isOutgoing ? .outgoing : .incoming }
    private var kind: BubbleContentKind { BubbleContentKind(message) }
    private var isFailed: Bool { message.isFailed }
    private var isSaved: Bool { actions.saveLink(message)?.savedMessageId != nil }
    private var hasOriginal: Bool { actions.isSelfTalk() && actions.saveLink(message)?.originalMsgId != nil }
    /// An album shows every picture's reactions; each chip reacts to its own picture.
    private var reactions: [OwnedReaction] {
        (album.isEmpty ? [message] : album).flatMap { owner in
            (owner.reactions?.reactions ?? []).map { OwnedReaction(owner: owner, reaction: $0) }
        }
    }
    private var reactionsOutsideBubble: Bool {
        if modernChat { return !reactions.isEmpty }
        return message.reactionsOutsideBubble(album: album)
    }
    private var showsInsideReactions: Bool { !reactions.isEmpty && !reactionsOutsideBubble }
    private var isForwarded: Bool { message.isForwarded ?? false }
    /// An album's reply sits on its first picture.
    private var quote: MessageQuote? { (album.first ?? message).quote }
    private var hasHeader: Bool { showsName || isForwarded || quote != nil }
    /// The red mark opens Message Info, with the reason and Resend.
    private var failedMarker: some View {
        Button {
            actions.info(message)
        } label: {
            // 44pt tap area around the 22pt mark, without changing the layout.
            DeliveryFailedMarker().padding(11).contentShape(Rectangle()).padding(-11)
        }
        .buttonStyle(.pressDim)
        .accessibilityHint(Text("Shows message info."))
    }
    /// In Saved Messages, jumps straight to the original chat and message.
    private var originalMarker: some View {
        Button {
            actions.openOriginal(message)
        } label: {
            Image(systemName: "arrow.uturn.left")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.bubbles.mediaOverlayPillText)
                .frame(width: 24, height: 24)
                .background(theme.bubbles.mediaOverlayPillBackground, in: Circle())
                .padding(10)
                .contentShape(Rectangle())
                .padding(-10)
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(Text("Show in Chat"))
    }
    /// A failed message drops the check from its date and shows the red marker instead.
    private var status: MessageDeliveryStatus? { isFailed ? nil : MessageDeliveryStatus(coreState: message.state) }
    private var isPending: Bool { message.id < 0 || status == .sending }
    private var effectivePosition: BubbleMergePosition { modernChat ? (burstPosition ?? position) : position }
    private var showsInlineTimestamp: Bool {
        if !modernChat { return true }
        if isFailed || isPending || (message.isEdited ?? false) { return true }
        return !hidesBurstFooter
    }

    nonisolated static func shouldShowInlineTimestamp(
        modern: Bool,
        mergePosition: BubbleMergePosition,
        isFailed: Bool,
        isPending: Bool,
        isEdited: Bool,
        hidesBurstFooter: Bool? = nil
    ) -> Bool {
        if !modern { return true }
        if isFailed || isPending || isEdited { return true }
        if let hidesBurstFooter { return !hidesBurstFooter }
        return mergePosition == .last || mergePosition == .standalone
    }

    @Environment(\.historySearchQuery) private var searchQuery

    var body: some View {
        if let action { actionRow(action) } else { bubbleRow }
    }

    /// `/me waves` as "Name waves" in a puffy cloud, with two thought dots rising from the sender's avatar.
    private func actionRow(_ action: String) -> some View {
        let dotBridgeWidth: CGFloat = 24
        let cloudMaxWidth = max(
            120,
            DiguesMetrics.Bubble.maxWidth(for: containerWidth, isRegular: regularWidth)
                - DiguesMetrics.Bubble.groupAvatarColumnWidth - dotBridgeWidth - (isFailed ? 24 : 0) - (hasOriginal ? 30 : 0))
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
        .padding(.horizontal, 22)
        .padding(.vertical, 15)
        .frame(minWidth: 84, minHeight: 50)
        .background {
            CumulusCloudBackground(isOutgoing: message.isOutgoing)
        }
        .background(HistoryBubbleMarker())
        .frame(maxWidth: cloudMaxWidth, alignment: message.isOutgoing ? .trailing : .leading)
        .padding(.bottom, 20)

        return HStack(alignment: .bottom, spacing: 0) {
            if message.isOutgoing { Spacer(minLength: 0) }
            if message.isOutgoing, isFailed {
                failedMarker.padding(.trailing, 4).padding(.bottom, 20)
            }
            if !message.isOutgoing {
                actionAvatar.padding(.leading, DiguesMetrics.Bubble.groupAvatarLeadingInset)
                CumulusThoughtDots(isOutgoing: false)
            }
            cloud
                .overlay(alignment: message.isOutgoing ? .leading : .trailing) {
                    if hasOriginal {
                        originalMarker
                            .padding(.bottom, 20)
                            .offset(x: message.isOutgoing ? -30 : 30)
                    }
                }
            if message.isOutgoing {
                CumulusThoughtDots(isOutgoing: true)
                actionAvatar.padding(.trailing, DiguesMetrics.Bubble.groupAvatarLeadingInset)
            }
            if !message.isOutgoing { Spacer(minLength: 0) }
        }
        .padding(.horizontal, DiguesMetrics.Bubble.edgeInset)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func actionCloudContent<Content: View>(
        measure: BubbleTextMeasure, fontSize: CGFloat, @ViewBuilder text: () -> Content
    ) -> some View {
        if reactions.isEmpty {
            if showsInlineTimestamp {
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
                text()
            }
        } else {
            ReactionFooterLayout(hasText: true) {
                text()
                reactionChips
                if showsInlineTimestamp { meta } else { Color.clear.frame(width: 0, height: 0) }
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
                Button {
                    actions.openSenderProfile(message.sender.id)
                } label: {
                    AvatarView(
                        id: message.sender.id, name: senderName, coreColor: message.sender.color,
                        image: message.sender.profileImage.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) },
                        size: DiguesMetrics.Bubble.groupAvatarSize
                    )
                }
                .buttonStyle(.pressDim)
                .disabled(message.sender.id <= 9)
                .background(HistoryAvatarMarker())
                .opacity(entrance?.avatarHidden == true ? 0 : 1)
                .padding(.leading, DiguesMetrics.Bubble.groupAvatarLeadingInset)
            } else if reservesAvatarColumn {
                Color.clear.frame(width: DiguesMetrics.Bubble.groupAvatarColumnWidth, height: 1)
            }
            OutsideReactionsLayout(isOutgoing: message.isOutgoing, isModern: modernChat) {
                bubble
                    .background(HistoryBubbleMarker())
                    .overlay(alignment: message.isOutgoing ? .leading : .trailing) {
                        if hasOriginal {
                            originalMarker.offset(x: message.isOutgoing ? -30 : 30)
                        }
                    }
                if reactionsOutsideBubble { reactionChips }
            }
            .frame(maxWidth: maxBubbleWidth, alignment: message.isOutgoing ? .trailing : .leading)
            .padding(message.isOutgoing ? .trailing : .leading, metrics.outerTailCompensation)
            if isFailed {
                // 24pt column, the 22pt marker 2pt off the bubble edge.
                failedMarker.padding(.leading, 2)
            }
            if !message.isOutgoing { Spacer(minLength: 0) }
        }
        .padding(.horizontal, metrics.rowHorizontalInset)
        .padding(.top, metrics.rowTopInset(for: effectivePosition))
        .padding(.bottom, metrics.rowBottomInset(for: effectivePosition))
        .padding(.vertical, kind == .sticker || kind == .emoji ? DiguesMetrics.Bubble.backgroundInset : 0)
    }

    private var metrics: BubbleMetrics {
        BubbleMetrics(
            modern: modernChat,
            containerWidth: containerWidth,
            regularWidth: regularWidth,
            hairline: hairline,
            tailGutter: tailGutter
        )
    }

    private var fileFooterInsets: EdgeInsets {
        guard !shownText.isEmpty else { return EdgeInsets(top: 5, leading: 3, bottom: 0, trailing: 0) }
        let gap: CGFloat = message.viewType == "Audio" ? 5 : 12
        let textSideInset = metrics.textSideInset
        return EdgeInsets(top: gap + hairline, leading: textSideInset - 9, bottom: 0, trailing: textSideInset - 12)
    }

    private var maxBubbleWidth: CGFloat {
        metrics.maxBubbleWidth(reservesAvatarColumn: reservesAvatarColumn, isFailed: isFailed, hasOriginal: hasOriginal)
    }

    private var senderName: String { message.overrideSenderName ?? message.sender.displayName }

    /// What follows `/me ` in a plain text message; such a message is drawn as a centred action pill.
    private var action: String? {
        message.viewType == "Text" && quote == nil ? MessageMarkup.meAction(shownText) : nil
    }

    /// Core calls the self contact "Me"; an action reads with the profile's own name.
    private var actionName: String { message.sender.id == 1 ? actions.selfName() ?? senderName : senderName }

    // MARK: Bubble kinds

    /// Large emoji, no bubble, the date pill under it.
    private var largeEmoji: some View {
        VStack(alignment: .trailing, spacing: 2) {
            let emoji = shownText.filter { !$0.isWhitespace }
            AttributedString(emoji).markingSearch(searchQuery)
                .textRenderer(SearchMatchRenderer(isDark: theme.isDark))
                .font(DiguesTypography.standaloneEmoji(count: emoji.count))
            if showsInlineTimestamp {
                MediaTimestampPill(
                    date: message.date, isEdited: message.isEdited ?? false, status: status, isSaved: isSaved, isBlurred: true)
            }
        }
        // Lines up with the bubble bodies, past the tail gutter.
        .padding(message.isOutgoing ? .trailing : .leading, tailGutter)
    }

    @ViewBuilder private var bubble: some View {
        switch kind {
        case .sticker:
            StickerContent(message: message, status: status)
        case .emoji:
            if let path = StickerLibrary.shared.animatedEmojiPath(for: shownText) {
                let side = MediaSizing.stickerMaxSide
                LottieStickerView(path: path)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: shownText.trimmingCharacters(in: .whitespacesAndNewlines)))
                    .frame(width: side, height: side)
                    .overlay(alignment: .bottomTrailing) {
                        if showsInlineTimestamp {
                            MediaTimestampPill(
                                date: message.date, isEdited: message.isEdited ?? false, status: status, isSaved: isSaved,
                                isBlurred: true)
                        }
                    }
            } else {
                largeEmoji
            }
        case .media where album.count > 1:
            let showsFooter = !shownText.isEmpty || (!reactions.isEmpty && !reactionsOutsideBubble)
            let hidesBackground = hidesMediaBackground(showsFooter: showsFooter)
            let inset = hidesBackground ? DiguesMetrics.Bubble.backgroundInset : DiguesMetrics.Bubble.mediaInset
            let clip = mediaClip(hidesBackground: hidesBackground, showsFooter: showsFooter)
            mediaBubbleChrome(clip: clip, hidesBackground: hidesBackground, inset: inset) {
                AlbumBubbleContent(
                    messages: album,
                    maxWidth: maxBubbleWidth - 2 * inset - tailGutter,
                    clip: clip,
                    showsHeader: hasHeader,
                    showsFooter: showsFooter,
                    status: status
                ) {
                    header.padding(.top, headerTop - inset).padding(.bottom, headerBottomGap)
                } footer: {
                    bodyAndFooter(text: shownText.isEmpty ? nil : shownText)
                }
            }
        case .media:
            let showsFooter = !shownText.isEmpty || (!reactions.isEmpty && !reactionsOutsideBubble)
            let hidesBackground = hidesMediaBackground(showsFooter: showsFooter)
            let inset = hidesBackground ? DiguesMetrics.Bubble.backgroundInset : DiguesMetrics.Bubble.mediaInset
            let clip = mediaClip(hidesBackground: hidesBackground, showsFooter: showsFooter)
            mediaBubbleChrome(clip: clip, hidesBackground: hidesBackground, inset: inset) {
                MediaBubbleContent(
                    message: message,
                    maxWidth: maxBubbleWidth - 2 * inset - tailGutter,
                    clip: clip,
                    showsHeader: hasHeader,
                    showsFooter: showsFooter,
                    status: status,
                    showsTimestamp: showsInlineTimestamp
                ) {
                    header.padding(.top, headerTop - inset).padding(.bottom, headerBottomGap)
                } footer: {
                    bodyAndFooter(text: shownText.isEmpty ? nil : shownText)
                }
            }
        case .file:
            let contentMaxWidth = max(0, maxBubbleWidth - 21 - tailGutter)
            let showsFileMeta = showsInlineTimestamp && shownText.isEmpty && reactions.isEmpty
            // A file caption uses the same text edges and final baseline as an ordinary message.
            BubbleColumnLayout {
                if hasHeader {
                    header
                        .padding(.leading, metrics.textSideInset - 9)
                        .padding(.trailing, metrics.textSideInset - 12)
                        .padding(.top, headerTop - 15)
                        .padding(.bottom, quote != nil ? 15 : 10)
                        .fillsBubbleColumn()
                }
                if message.viewType == "Webxdc" {
                    WebxdcBubbleRow(
                        message: message, maxWidth: contentMaxWidth, showsMeta: showsFileMeta
                    ) { meta }
                    .fillsBubbleColumn()
                } else if message.viewType == "Vcard" || actions.vcard(message) != nil {
                    VCardBubbleRow(message: message, showsMeta: showsFileMeta) { meta }
                        .fillsBubbleColumn()
                } else {
                    FileBubbleRow(message: message) {
                        if showsFileMeta { meta }
                    }
                    .fillsBubbleColumn()
                }
                if !shownText.isEmpty || showsInsideReactions {
                    bodyAndFooter(text: shownText.isEmpty ? nil : shownText)
                        .padding(fileFooterInsets)
                        .fillsBubbleColumn()
                }
            }
            .padding(
                EdgeInsets(
                    top: 15, leading: 9, bottom: shownText.isEmpty ? 15 : DiguesMetrics.Bubble.textBottomInset - hairline,
                    trailing: 12)
            )
            .padding(message.isOutgoing ? .trailing : .leading, tailGutter)
            .background(BubbleBackground(direction: direction, position: effectivePosition))
        case .location:
            let caption = message.isLiveLocationStart || shownText.isEmpty ? nil : shownText
            let showsFooter =
                message.isLiveLocationStart || caption != nil
                || (!reactions.isEmpty && !reactionsOutsideBubble)
            let hidesBackground = hidesMediaBackground(showsFooter: showsFooter)
            let inset = hidesBackground ? DiguesMetrics.Bubble.backgroundInset : DiguesMetrics.Bubble.mediaInset
            let clip = mediaClip(hidesBackground: hidesBackground, showsFooter: showsFooter)
            mediaBubbleChrome(clip: clip, hidesBackground: hidesBackground, inset: inset) {
                LocationBubbleContent(
                    message: message,
                    width: min(270, maxBubbleWidth - 2 * inset - tailGutter),
                    clip: clip,
                    showsHeader: hasHeader,
                    showsFooter: showsFooter,
                    status: status
                ) {
                    header.padding(.top, headerTop - inset).padding(.bottom, headerBottomGap)
                } footer: {
                    bodyAndFooter(text: caption)
                }
            }
        case .call:
            textColumn { CallBubbleRow(message: message, info: actions.callInfo(message)) }
                .background(BubbleBackground(direction: direction, position: effectivePosition))
        case .voice:
            BubbleColumnLayout {
                if hasHeader {
                    // The header keeps a 15pt top inset: 15pt below a reply, 10pt below a name.
                    header.padding(.top, headerTop - 15).padding(.bottom, quote != nil ? 15 : 10).fillsBubbleColumn()
                }
                VoiceMessageView(message: message, constrainedWidth: maxBubbleWidth - 21 - tailGutter)
                if !shownText.isEmpty || showsInsideReactions {
                    bodyAndFooter(text: shownText.isEmpty ? nil : shownText)
                        .padding(shownText.isEmpty ? EdgeInsets(top: 5, leading: 0, bottom: 0, trailing: 0) : fileFooterInsets)
                        .fillsBubbleColumn()
                }
            }
            .padding(
                EdgeInsets(
                    top: 15, leading: 9, bottom: shownText.isEmpty ? 15 : DiguesMetrics.Bubble.textBottomInset - hairline,
                    trailing: 12)
            )
            .padding(message.isOutgoing ? .trailing : .leading, tailGutter)
            .background(BubbleBackground(direction: direction, position: effectivePosition))
        case .text:
            textColumn {
                if let preview = shownPreview {
                    if modernChat {
                        VStack(alignment: .leading, spacing: 6) {
                            LinkPreviewBlock(preview: preview, isOutgoing: message.isOutgoing)
                            bodyAndFooter(text: bodyText, fillsWidth: true)
                        }
                    } else {
                        // Link preview layout: text, the block 3pt (less a pixel) under it, the date on its own line
                        // 3pt (plus a pixel) under the block. The block takes the full column, so a preview widens the
                        // bubble to its maximum.
                        VStack(alignment: .leading, spacing: 0) {
                            textView(bodyText).fixedSize(horizontal: false, vertical: true)
                            LinkPreviewBlock(preview: preview, isOutgoing: message.isOutgoing)
                                .padding(.top, 3 - hairline)
                                .padding(.bottom, showsInlineTimestamp || showsInsideReactions ? 3 + hairline : 0)
                            if showsInlineTimestamp || showsInsideReactions {
                                bodyAndFooter(text: nil)
                            }
                        }
                    }
                } else {
                    bodyAndFooter(text: bodyText, fillsWidth: hasHeader)
                }
            }
            .background(BubbleBackground(direction: direction, position: effectivePosition))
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
        var insets = metrics.textContentInsets(for: direction)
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
    private var headerTop: CGFloat { metrics.headerTop(showsNameOrForward: showsName || isForwarded) }
    /// Media starts 4pt under a name or forward line, 9pt under a reply.
    private var headerBottomGap: CGFloat { kind == .media || kind == .location ? (quote != nil ? 9 : 4) : 0 }

    // MARK: Body + footer

    /// Text with the date inline (BubbleTimestampLayout), or text over reaction rows sharing their last row with
    /// the date.
    @ViewBuilder private func bodyAndFooter(text: String?, fillsWidth: Bool = true) -> some View {
        if !showsInsideReactions {
            if let text {
                if showsInlineTimestamp {
                    BubbleTimestampLayout(
                        measure: FormattedMessageText.timestampMeasure(
                            MessageMarkup.format(text), base: bodySize, mentions: mentions, linksCommands: linksCommands,
                            family: modernChat ? modernFontFamily : nil),
                        inlineGap: metrics.timestampInlineGap,
                        baselineOffset: 1 - hairline, fillsWidth: fillsWidth
                    ) {
                        textView(text)
                        meta
                    }
                } else {
                    textView(text)
                        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
                }
            } else if showsInlineTimestamp {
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
            if showsInlineTimestamp { meta } else { Color.clear.frame(width: 0, height: 0) }
        }
    }

    private var reactionChips: some View {
        ForEach(reactions) { item in
            ReactionChip(
                reaction: item.reaction, isOutgoing: message.isOutgoing, reactors: actions.reactors(item.owner)
            ) {
                if item.reaction.isFromSelf {
                    DiguesHaptics.impact(.soft)
                } else {
                    DiguesHaptics.tap()
                }
                actions.react(item.owner, item.reaction.isFromSelf ? nil : item.reaction.emoji)
            }
        }
    }

    private func textView(_ text: String) -> some View {
        FormattedMessageText(formatted: MessageMarkup.format(text), isOutgoing: message.isOutgoing, base: bodySize)
            // A reused cell starts the next message with spoilers hidden.
            .id(message.id)
            .padding(.bottom, modernChat ? 0 : DiguesTypography.messageLineSpacing(size: bodySize))
    }

    /// Body point size at the current text size; the date placement measures text at the same size.
    private var bodySize: CGFloat { DiguesTypography.messageBody().pointSize(for: dynamicTypeSize) }

    // MARK: Link preview

    private var previewURL: URL? {
        (linkPreviewsEnabled || forceShowLinkPreviews) && message.viewType == "Text" && !shownText.isEmpty
            && !actions.hidesLinkPreview(message)
            ? MessageLinks.firstWebURL(in: shownText) : nil
    }

    /// The loaded preview, or the cached one so the sizing pass and the first frame already include it.
    private var shownPreview: LinkPreview? {
        guard let url = previewURL else { return nil }
        if let linkPreview, linkPreview.url == url { return linkPreview }
        return LinkPreviewStore.cached(url)
    }

    private var meta: some View {
        BubbleTimestampView(
            date: message.date, isOutgoing: message.isOutgoing, isEdited: message.isEdited ?? false, status: status,
            isCleaned: cleanedText != nil, isSaved: isSaved
        )
        .background(HistoryStatusMarker())
        .opacity(entrance?.metaHidden == true ? 0 : 1)
    }

    private var bodyText: String {
        shownText.isEmpty ? (message.fileName ?? "") : shownText
    }

    private var outlineMediaStroke: Color? {
        guard modernChat, modernBubbleFill == .outline, message.isOutgoing else { return nil }
        return theme.bubbles.outgoingStroke
    }

    @ViewBuilder
    private func mediaBubbleChrome<Content: View>(
        clip: MediaClipShape,
        hidesBackground: Bool,
        inset: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .overlay {
                if hidesBackground, let strokeColor = outlineMediaStroke {
                    clip.stroke(strokeColor, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .padding(0.75)
                        .allowsHitTesting(false)
                }
            }
            .padding(inset)
            // Keep media out of the tail gutter that BubbleShape reserves on the tail side.
            .padding(message.isOutgoing ? .trailing : .leading, tailGutter)
            .background {
                if !hidesBackground { BubbleBackground(direction: direction, position: mediaPosition) }
            }
    }

    /// On solid-colour wallpapers, captionless and headerless media sits directly on the background.
    private func hidesMediaBackground(showsFooter: Bool) -> Bool {
        !hasHeader && !showsFooter && !theme.wallpaper.hasWallpaper
    }

    /// Media corners: bubble corner minus 1 (15 / 7 by default), or full bubble corner when the background is hidden,
    /// square where the media meets a header or caption, and flared with the tail notch on the tail side.
    private func mediaClip(hidesBackground: Bool, showsFooter: Bool) -> MediaClipShape {
        let r = BubbleCornerRadii.resolve(
            direction: direction, position: mediaPosition, mainRadius: cornerRadius, auxiliaryRadius: auxiliaryRadius)
        func corner(_ radius: CGFloat) -> CGFloat { hidesBackground ? radius : radius - 1 }
        let top: (CGFloat) -> CGFloat = { hasHeader ? 0 : corner($0) }
        let bottomOpen = !showsFooter
        let radii = RectangleCornerRadii(
            topLeading: top(r.topLeft),
            bottomLeading: bottomOpen ? corner(r.bottomLeft) : 0,
            bottomTrailing: bottomOpen ? corner(r.bottomRight) : 0,
            topTrailing: top(r.topRight))
        let tail: HorizontalEdge? =
            !hidesBackground && bottomOpen && tailGutter > 0 && mediaPosition.drawsTail
            ? (message.isOutgoing ? .trailing : .leading) : nil
        return MediaClipShape(radii: radii, tail: tail)
    }

    private var mediaPosition: BubbleMergePosition {
        !modernChat && reactionsOutsideBubble ? effectivePosition.mergedBelow : effectivePosition
    }
}

private struct BubbleMetrics {
    let modern: Bool
    let containerWidth: CGFloat
    let regularWidth: Bool
    let hairline: CGFloat
    let tailGutter: CGFloat

    var rowHorizontalInset: CGFloat { modern ? 12 : DiguesMetrics.Bubble.edgeInset }

    private var clusterGap: CGFloat { modern ? 6 : DiguesMetrics.Bubble.clusterEndInset + hairline }

    func rowTopInset(for position: BubbleMergePosition) -> CGFloat {
        position == .first || position == .standalone ? clusterGap : 0
    }

    func rowBottomInset(for position: BubbleMergePosition) -> CGFloat {
        position == .last || position == .standalone ? clusterGap : 0
    }

    var textSideInset: CGFloat {
        if modern { return 12 }
        return regularWidth ? DiguesMetrics.Bubble.regularTextHorizontalInset : DiguesMetrics.Bubble.textHorizontalInset
    }

    /// Equivalent outer margin when tailless (`tailGutter == 0`) so bubbles stay aligned and keep consistent width.
    var outerTailCompensation: CGFloat {
        modern ? 0 : max(0, DiguesMetrics.Bubble.tailProtrusion - tailGutter)
    }

    func maxBubbleWidth(reservesAvatarColumn: Bool, isFailed: Bool, hasOriginal: Bool) -> CGFloat {
        let baseMax: CGFloat =
            if modern {
                floor(containerWidth * (regularWidth ? 0.65 : 0.78))
            } else {
                DiguesMetrics.Bubble.maxWidth(for: containerWidth, isRegular: regularWidth) - outerTailCompensation
            }
        return max(
            DiguesMetrics.Bubble.minWidth,
            baseMax
                - (reservesAvatarColumn ? DiguesMetrics.Bubble.groupAvatarColumnWidth : 0)
                - (isFailed ? 24 : 0)
                - (hasOriginal ? 30 : 0)
        )
    }

    func textContentInsets(for direction: BubbleDirection) -> EdgeInsets {
        if modern {
            return EdgeInsets(
                top: 7,
                leading: 12 + (direction == .incoming ? tailGutter : 0),
                bottom: 7,
                trailing: 12 + (direction == .outgoing ? tailGutter : 0)
            )
        }
        return direction.textContentInsets(
            hairline: hairline, includeTailGutter: tailGutter > 0, horizontalInset: textSideInset)
    }

    func headerTop(showsNameOrForward: Bool) -> CGFloat {
        modern || showsNameOrForward ? 7 : 11
    }

    var timestampInlineGap: CGFloat {
        modern ? 6 : DiguesMetrics.Bubble.timestampInlineGap
    }
}

private struct OwnedReaction: Identifiable {
    let owner: ChatMessage
    let reaction: MessageReactions.Reaction
    var id: String { "\(owner.id)-\(reaction.emoji)" }
}

// MARK: - Thought Clouds (/me actions)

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
        let width: CGFloat = 24
        let height = DiguesMetrics.Bubble.groupAvatarSize
        let fill = isOutgoing ? theme.bubbles.outgoingFill : theme.bubbles.incomingFill
        let stroke: Color? =
            (isOutgoing ? theme.bubbles.outgoingStroke : theme.bubbles.incomingStroke)
            ?? (theme.isDark ? Color.white.opacity(isOutgoing ? 0.16 : 0.14) : nil)
        let dots: [(x: CGFloat, y: CGFloat, diameter: CGFloat)] = [
            (6.0, 10.5, 4.5),
            (16.0, 4.0, 7.5),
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

extension EnvironmentValues {
    @Entry var forceShowLinkPreviews = false
}
