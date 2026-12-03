import AppKit
import Chatmail
import CoreText

/// The same CoreText lines supply the row height, glyph positions, drawing and link hit testing.
struct ChatTextLayout {
    struct Line {
        let line: CTLine
        let baseline: CGFloat
        let bottom: CGFloat
        let width: CGFloat
    }

    let text: NSAttributedString
    let lines: [Line]
    let size: CGSize

    /// `truncated` keeps one line and ends it with an ellipsis when it is wider than `width`.
    init(_ text: NSAttributedString, width: CGFloat, truncated: Bool = false) {
        self.text = text
        let wrapped: [CTLine]
        if truncated {
            let line = CTLineCreateWithAttributedString(text)
            let ellipsis = CTLineCreateWithAttributedString(
                NSAttributedString(
                    string: "…", attributes: text.length > 0 ? text.attributes(at: 0, effectiveRange: nil) : [:]))
            wrapped = [CTLineCreateTruncatedLine(line, Double(max(1, width)), .end, ellipsis) ?? line]
        } else {
            let setter = CTFramesetterCreateWithAttributedString(text)
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(1, width), height: 10_000_000), transform: nil)
            wrapped = CTFrameGetLines(CTFramesetterCreateFrame(setter, CFRange(), path, nil)) as? [CTLine] ?? []
        }
        var lines: [Line] = []
        var y: CGFloat = 0, widest: CGFloat = 0
        for line in wrapped {
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let length = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let baseline = y + ceil(ascent)
            y = baseline + ceil(descent + leading)
            lines.append(Line(line: line, baseline: baseline, bottom: y, width: length))
            widest = max(widest, length)
        }
        self.lines = lines
        size = CGSize(width: min(width, ceil(widest)), height: y)
    }

    func draw(at origin: CGPoint, in context: CGContext, selected: NSRange? = nil, selectionColor: NSColor? = nil) {
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: origin.x, y: origin.y)
        for line in lines {
            let range = CTLineGetStringRange(line.line)
            let nsRange = NSRange(location: range.location, length: range.length)
            text.enumerateAttributes(in: nsRange) { attributes, run, _ in
                let background = attributes[.backgroundColor] as? NSColor
                let struck = attributes[.strikethroughStyle] != nil && attributes[ChatMessageText.spoiler] == nil
                guard background != nil || struck else { return }
                let left = CTLineGetOffsetForStringIndex(line.line, run.location, nil)
                let right = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(run), nil)
                let height = CTLineGetBoundsWithOptions(line.line, []).height
                if let background {
                    context.setFillColor(background.cgColor)
                    context.fill(CGRect(x: min(left, right), y: line.bottom - height, width: abs(right - left), height: height))
                }
                if struck {
                    let color = attributes[.foregroundColor] as? NSColor ?? .labelColor
                    let center = (attributes[.font] as? NSFont)?.xHeight ?? height / 2
                    context.setFillColor(color.cgColor)
                    context.fill(CGRect(x: min(left, right), y: line.baseline - center / 2, width: abs(right - left), height: 1))
                }
            }
        }
        if let selected, selected.length > 0, let selectionColor {
            context.setFillColor(selectionColor.cgColor)
            for rect in rects(for: selected) { context.fill(rect) }
        }
        context.scaleBy(x: 1, y: -1)
        for line in lines {
            context.textPosition = CGPoint(x: 0, y: -line.baseline)
            CTLineDraw(line.line, context)
        }
        context.restoreGState()
    }

    var spokenText: String {
        var result = ""
        text.enumerateAttribute(ChatMessageText.spoiler, in: NSRange(location: 0, length: text.length)) { hidden, run, _ in
            result += hidden == nil ? (text.string as NSString).substring(with: run) : String(localized: "Spoiler")
        }
        return result
    }

    /// The frame uses the same glyph offsets as pointer hit testing, including wrapped links.
    func interactiveRuns(at origin: CGPoint) -> [(CGRect, ChatRowAction, String)] {
        var controls: [(CGRect, ChatRowAction, String)] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, run, _ in
            let action: ChatRowAction
            let label: String
            if attributes[ChatMessageText.spoiler] != nil {
                action = .reveal
                label = String(localized: "Show spoiler")
            } else if let url = attributes[.link] as? URL {
                action = .url(url)
                label = (text.string as NSString).substring(with: run)
            } else {
                return
            }
            let rect = rects(for: run).reduce(CGRect.null) { $0.union($1) }
            if !rect.isNull { controls.append((rect.offsetBy(dx: origin.x, dy: origin.y), action, label)) }
        }
        return controls
    }

    /// The character boundary nearest to `point`, clamped to the text: above it is 0, below it the end.
    func boundary(at point: CGPoint) -> Int {
        guard point.y >= 0 else { return 0 }
        guard let line = lines.first(where: { point.y < $0.bottom }) else { return text.length }
        let index = CTLineGetStringIndexForPosition(line.line, CGPoint(x: max(0, point.x), y: 0))
        return index == kCFNotFound ? text.length : min(max(0, index), text.length)
    }

    /// At a change of writing direction a logical range can cover separate spans on the same line.
    func rects(for range: NSRange) -> [CGRect] {
        var rects: [CGRect] = []
        var top: CGFloat = 0
        for line in lines {
            defer { top = line.bottom }
            let coveredLine = CTLineGetStringRange(line.line)
            guard NSIntersectionRange(range, NSRange(location: coveredLine.location, length: coveredLine.length)).length > 0
            else {
                continue
            }
            for run in CTLineGetGlyphRuns(line.line) as? [CTRun] ?? [] {
                let characters = CTRunGetStringRange(run)
                let span = NSRange(location: characters.location, length: characters.length)
                let covered = NSIntersectionRange(range, span)
                guard covered.length > 0, CTRunGetGlyphCount(run) > 0 else { continue }
                var first = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &first)
                let last = first.x + CTRunGetTypographicBounds(run, CFRange(), nil, nil, nil)
                let reversed = CTRunGetStatus(run).contains(.rightToLeft)
                func offset(_ index: Int) -> CGFloat {
                    if index == span.location { return reversed ? last : first.x }
                    if index == NSMaxRange(span) { return reversed ? first.x : last }
                    return CTLineGetOffsetForStringIndex(line.line, index, nil)
                }
                let start = offset(covered.location), end = offset(NSMaxRange(covered))
                rects.append(CGRect(x: min(start, end), y: top, width: abs(end - start), height: line.bottom - top))
            }
        }
        return rects
    }

    /// Word clicks and links use the glyph under the pointer, even on the trailing half of its last character.
    func character(at point: CGPoint) -> Int? {
        guard point.y >= 0, let line = lines.first(where: { point.y < $0.bottom }),
            point.x >= 0, point.x < line.width
        else { return nil }
        for run in CTLineGetGlyphRuns(line.line) as? [CTRun] ?? [] {
            for glyph in 0..<CTRunGetGlyphCount(run) {
                let one = CFRange(location: glyph, length: 1)
                var position = CGPoint.zero, advance = CGSize.zero
                CTRunGetPositions(run, one, &position)
                CTRunGetAdvances(run, one, &advance)
                if point.x >= position.x, point.x < position.x + advance.width {
                    var index = 0
                    CTRunGetStringIndices(run, one, &index)
                    return (0..<text.length).contains(index) ? index : nil
                }
            }
        }
        return nil
    }

    func target(at point: CGPoint) -> ChatTextTarget? {
        guard let index = character(at: point) else { return nil }
        if text.attribute(ChatMessageText.spoiler, at: index, effectiveRange: nil) != nil { return .reveal }
        return (text.attribute(.link, at: index, effectiveRange: nil) as? URL).map(ChatTextTarget.link)
    }
}

enum ChatHistoryEntry: Equatable {
    case spacer
    case unread
    case item(HistoryItem)

    var id: String {
        switch self {
        case .spacer: "spacer"
        case .unread: "unread"
        case .item(let item): item.id
        }
    }

    var messageId: Int? { if case .item(let item) = self { item.messageId } else { nil } }
    var message: ChatMessage? { if case .item(.message(let m, _, _, _, _, _)) = self { m } else { nil } }
}

@MainActor
struct ChatRowStyle {
    var incoming = NSColor.controlBackgroundColor
    var outgoing = NSColor.controlAccentColor.withAlphaComponent(0.25)
    var incomingText = NSColor.labelColor
    var outgoingText = NSColor.labelColor
    var incomingMeta = NSColor.secondaryLabelColor
    var outgoingMeta = NSColor.secondaryLabelColor
    var outgoingCheck = NSColor.secondaryLabelColor
    var failed = NSColor.systemRed
    var accent = NSColor.controlAccentColor
    var outgoingAccent = NSColor.controlAccentColor
    var outgoingGradient: [NSColor] = []
    var bubbleBorder: NSColor?
    var pill = NSColor.windowBackgroundColor.withAlphaComponent(0.9)
    var pillText = NSColor.labelColor
    var unreadBar = NSColor.windowBackgroundColor.withAlphaComponent(0.9)
    var unreadText = NSColor.secondaryLabelColor
    var incomingSelection = NSColor.selectedTextBackgroundColor
    var outgoingSelection = NSColor.selectedTextBackgroundColor
    var plainSelection = NSColor.selectedTextBackgroundColor
    /// Sender name colours, indexed like the avatar gradients.
    var peerNames: [NSColor] = []
    var isDark = false
    var font = MacTypography.body
    var corner: CGFloat = 14
}

enum ChatRowAction {
    case url(URL), reveal, quote(Int), react(String?), media, voice, download
}

struct ChatRowOptions: Equatable {
    struct QuotedMedia: Equatable {
        let file: String?
        let isVideo: Bool
    }

    var call: CallInfo?
    var preview: URL?
    var quotedMedia: QuotedMedia?
    var revealed = false
    var query = ""
    var selected = false
    var editing = false
    var largeEmoji = true
}

@MainActor
struct ChatRowLayout {
    struct TextPart {
        let layout: ChatTextLayout
        var origin: CGPoint
    }

    let entry: ChatHistoryEntry
    var height: CGFloat = 1
    var size = CGSize.zero
    /// Space above the bubble; 2 more below it, so consecutive bubbles stand 4 apart.
    var gap: CGFloat = 2
    var parts: [TextPart] = []
    /// The message text among `parts`, the one a pointer drag selects.
    var bodyPart: Int?
    var body: TextPart? { bodyPart.map { parts[$0] } }
    var bodyText: String? { body?.layout.text.string }
    var panels: [(rect: CGRect, color: NSColor, radius: CGFloat)] = []
    var targets: [(CGRect, ChatRowAction)] = []
    var editColor: NSColor?
    var selectionColor: NSColor?
    /// The reply panel with its stripe colour, and the quoted message's picture inside it.
    var quote: (rect: CGRect, tint: NSColor)?
    var quoteImage: (media: ChatRowOptions.QuotedMedia, rect: CGRect)?
    /// The outgoing delivery receipt after the time, drawn with the iPhone's shapes.
    var receipt: (status: MessageDeliveryStatus, rect: CGRect, check: NSColor, clock: NSColor, failed: NSColor)?
    private var mediaInset: CGFloat = 0
    var imageRect: CGRect?
    var previewRect: CGRect?
    var voiceRect: CGRect?
    var symbol: (name: String, rect: CGRect, color: NSColor)?
    var previewURL: URL?
    var gradient: [NSColor] = []
    var position = BubbleMergePosition.standalone
    var isGroupColumn = false
    var avatar: ContactInfo?
    var fill: NSColor?
    var border: NSColor?
    var corner: CGFloat
    var isPill = false
    /// The unread bar spans the row: its width comes from the row, not from `size`.
    var isBar = false
    var isOutgoing = false

    /// Bubble margins: 13 from the pane edges, 49 on the left when the group avatar column is shown.
    nonisolated static let margin: CGFloat = 13
    nonisolated static let avatarSize: CGFloat = 36

    /// Text width: at most 450, leaving the bubble insets (28), the far margin and room for a hover control (36 + 20).
    nonisolated static func textWidth(pane: CGFloat, group: Bool) -> CGFloat {
        max(30, min(450, pane - margin - (group ? avatarSize : 0) - 28 - 36 - 20))
    }

    /// The sender name colour: the palette hue matching the sender's avatar gradient.
    static func peerColor(id: Int, coreColor: String?, style: ChatRowStyle) -> NSColor {
        guard !style.peerNames.isEmpty else { return style.accent }
        let gradient = DiguesAvatarPalette.gradient(for: id, coreColor: coreColor)
        let index = DiguesAvatarPalette.peerGradients.firstIndex { $0.top == gradient.top } ?? 0
        return style.peerNames[index % style.peerNames.count]
    }

    init(entry: ChatHistoryEntry, width: CGFloat, style: ChatRowStyle, options: ChatRowOptions) {
        self.entry = entry
        corner = style.corner
        border = style.bubbleBorder
        switch entry {
        case .spacer: return
        case .unread:
            // A 32 pt row holding a 20 pt bar inset 10 at the sides, its label centred when drawn.
            isBar = true
            fill = style.unreadBar
            corner = 10
            let label = add(
                String(localized: "Unread Messages"), font: MacTypography.body, color: style.unreadText, width: width,
                at: .zero)
            parts[0].origin.y = floor((20 - label.size.height) / 2)
            size = CGSize(width: label.size.width, height: 20)
            gap = 6
            height = 32
        case .item(.day(let day, _)): pill(HistoryItem.dateLabel(day), width: width, style: style)
        case .item(.service(_, let text)): pill(text, width: width, style: style)
        case .item(.recovered(let message)):
            isOutgoing = message.outgoing
            fill = isOutgoing ? style.outgoing : style.incoming
            gradient = isOutgoing ? style.outgoingGradient : []
            let x: CGFloat = isOutgoing ? 11 : 17
            var y: CGFloat = 8, used: CGFloat = 0
            if let name = message.author, !isOutgoing {
                let author = add(name, font: MacTypography.header, color: style.accent, width: width, at: CGPoint(x: x, y: y))
                y += author.size.height + 2
                used = author.size.width
            }
            let body = add(
                message.text, font: style.font, color: isOutgoing ? style.outgoingText : style.incomingText,
                width: width, at: CGPoint(x: x, y: y))
            size = CGSize(width: max(used, body.size.width) + 28, height: y + body.size.height + 8)
            height = gap + size.height + 2
        case .item(.message(let message, let position, let name, let avatar, let group, _)):
            editColor = options.editing ? style.accent : nil
            self.position = position
            isGroupColumn = group
            self.avatar = avatar ? message.sender : nil
            isOutgoing = message.isOutgoing
            fill = isOutgoing ? style.outgoing : style.incoming
            selectionColor = isOutgoing ? style.outgoingSelection : style.incomingSelection
            let ink = isOutgoing ? style.outgoingText : style.incomingText
            let secondary = isOutgoing ? style.outgoingMeta : style.incomingMeta
            let x: CGFloat = isOutgoing ? 11 : 17
            var y: CGFloat = 8, used: CGFloat = 0
            if name {
                let author = message.overrideSenderName ?? message.sender.displayName
                let color = Self.peerColor(id: message.sender.id, coreColor: message.sender.color, style: style)
                let block = add(author, font: Self.nameFont, color: color, width: width, at: CGPoint(x: x, y: y))
                y += block.size.height + 2
                used = block.size.width
            }
            let accent = isOutgoing ? style.outgoingAccent : style.accent
            if isOutgoing { gradient = style.outgoingGradient }
            if message.isForwarded == true {
                let title = add(
                    String(localized: "Forwarded message"), font: .systemFont(ofSize: 11, weight: .medium),
                    color: accent, width: width, at: CGPoint(x: x, y: y))
                y += title.size.height + 3
                used = max(used, title.size.width)
            }
            if let quote = message.quote {
                let content = MessageMarkup.preview(quote.text).replacingOccurrences(of: "\n", with: " ")
                let author = quote.overrideSenderName ?? quote.authorDisplayName ?? String(localized: "Reply")
                let tint =
                    if isGroupColumn, let color = quote.authorDisplayColor {
                        Self.peerColor(id: 0, coreColor: color, style: style)
                    } else { accent }
                let picture = quote.image.map { ChatRowOptions.QuotedMedia(file: $0, isVideo: false) } ?? options.quotedMedia
                let media: CGFloat = picture == nil ? 0 : 36
                let textWidth = max(1, width - 14 - media)
                let title = ChatTextLayout(Self.string(author, Self.nameFont, tint), width: textWidth, truncated: true)
                let excerpt = ChatTextLayout(Self.string(content, Self.replyFont, ink), width: textWidth, truncated: true)
                let height = max(38, title.size.height + excerpt.size.height + 4)
                let top = y + floor((height - title.size.height - excerpt.size.height) / 2)
                parts.append(TextPart(layout: title, origin: CGPoint(x: x + 8 + media, y: top)))
                parts.append(TextPart(layout: excerpt, origin: CGPoint(x: x + 8 + media, y: top + title.size.height)))
                let box = CGRect(
                    x: x, y: y, width: max(title.size.width, excerpt.size.width) + 14 + media, height: height)
                if let picture {
                    quoteImage = (picture, CGRect(x: x + 8, y: y + floor((height - 30) / 2), width: 30, height: 30))
                }
                self.quote = (box, tint)
                y += height + 8
                used = max(used, box.width)
            }
            let kind = BubbleContentKind(message, showsLargeEmoji: options.largeEmoji)
            var caption = message.text
            let download = message.downloadState ?? "Done"
            let ready = message.file != nil && download == "Done"
            let icon = download == "InProgress" ? "ellipsis" : "arrow.down"
            switch kind {
            case .media, .sticker:
                var dims = CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight)
                if dims.width <= 0 || dims.height <= 0, let file = message.file, let size = BubbleImageCache.pixelSize(file) {
                    dims = size
                }
                let inset = DiguesMetrics.Bubble.backgroundInset + 2
                mediaInset = kind == .media ? 11 - inset : 0
                let mediaWidth = width + 2 * mediaInset
                if kind == .media && parts.isEmpty { y = inset }
                var dimensions =
                    kind == .sticker
                    ? MediaSizing.stickerSize(for: dims)
                    : MediaSizing.size(for: dims, isVideo: message.viewType == "Video", maxWidth: mediaWidth)
                if dimensions.width > mediaWidth {
                    dimensions.height *= mediaWidth / dimensions.width; dimensions.width = mediaWidth
                }
                if kind == .media { dimensions.width = max(dimensions.width, used + 2 * mediaInset) }
                let box = CGRect(origin: CGPoint(x: x - mediaInset, y: y), size: dimensions)
                imageRect = box
                if kind == .sticker { fill = nil; gradient = [] }
                if ready || download != "InProgress" { targets.append((box, ready ? .media : .download)) }
                if !ready || message.viewType == "Video" {
                    symbol = (
                        ready ? "play.fill" : icon, CGRect(x: box.midX - 9, y: box.midY - 9, width: 18, height: 18),
                        .white
                    )
                }
                used = max(used, box.width - 2 * mediaInset)
                y = box.maxY + 3
            case .file, .voice, .call:
                let boxWidth = min(width, kind == .voice ? 204 : 245)
                let start = y
                let symbolName: String
                let title: String, detail: String
                switch kind {
                case .voice:
                    title = String(localized: "Voice message")
                    let envelope = message.file.flatMap { VoiceWaveforms.cached(URL(fileURLWithPath: $0)) }
                    detail = BubbleFormat.duration(seconds: envelope?.duration ?? Double(message.duration ?? 0) / 1000)
                    voiceRect = CGRect(x: x + 38, y: y + 3, width: boxWidth - 46, height: 18)
                    symbolName = ready ? "play.fill" : icon
                case .call:
                    title = CallInfo.summary(options.call, isOutgoing: isOutgoing, fallback: message.text).title
                    detail = CallInfo.subtitle(date: message.date, info: options.call)
                    symbolName = options.call?.hasVideo == true ? "video.fill" : "phone.fill"
                    caption = ""
                default:
                    title = message.fileName ?? String(localized: "File")
                    detail =
                        download == "InProgress"
                        ? String(localized: "Downloading…")
                        : download == "Failure" ? String(localized: "Retry") : BubbleFormat.fileSize(message.fileBytes) ?? ""
                    symbolName = ready ? "doc.fill" : icon
                }
                symbol = (symbolName, CGRect(x: x + 4, y: y + 6, width: 25, height: 25), accent)
                var extent = boxWidth
                if kind != .voice {
                    let label = add(
                        title, font: .systemFont(ofSize: 13, weight: .semibold), color: ink, width: max(1, boxWidth - 38),
                        at: CGPoint(x: x + 38, y: y))
                    y += label.size.height + 2
                    extent = 38 + label.size.width
                } else {
                    y += 23
                }
                let sub = add(
                    detail, font: .systemFont(ofSize: 11), color: secondary, width: max(1, boxWidth - 38),
                    at: CGPoint(x: x + 38, y: y))
                extent = max(extent, 38 + sub.size.width)
                y = max(start + 35, y + sub.size.height) + 2
                used = max(used, extent)
                if kind != .call, ready || download != "InProgress" {
                    targets.append(
                        (
                            CGRect(x: x, y: start, width: extent, height: y - start),
                            ready ? (kind == .voice ? .voice : .media) : .download
                        ))
                }
            case .emoji:
                fill = nil
                gradient = []
            case .text, .location: break
            }
            let attributed = ChatMessageText.format(
                caption, font: kind == .emoji ? .systemFont(ofSize: 40) : style.font,
                ink: ink, accent: accent, revealed: options.revealed, query: options.query, selected: options.selected)
            let captionWidth = imageRect.map { max(1, $0.width - 2 * mediaInset) } ?? width
            let body = ChatTextLayout(attributed, width: captionWidth)
            if !caption.isEmpty {
                bodyPart = parts.count
                parts.append(TextPart(layout: body, origin: CGPoint(x: x, y: y)))
            }
            used = max(used, body.size.width)
            y += body.size.height
            if let url = options.preview {
                let box = CGRect(x: x, y: y + 4, width: min(width, 265), height: 52)
                previewRect = box
                previewURL = url
                panels.append((box, accent.withAlphaComponent(0.1), 5))
                targets.append((box, .url(url)))
                used = max(used, box.width)
                y = box.maxY + 2
            }
            let reactions = message.reactions?.reactions ?? []
            var lastReaction: CGRect?
            if !reactions.isEmpty {
                let tint = isOutgoing ? secondary : accent
                let idle = isOutgoing ? secondary : style.isDark ? ink : accent
                let inverted = isOutgoing ? (style.outgoingGradient.first ?? style.outgoing) : tint.reactionCountColor
                var rx: CGFloat = 0
                y += 7
                for reaction in reactions {
                    let emoji = ChatTextLayout(Self.string(reaction.emoji, Self.reactionFont, ink), width: 100)
                    let count = ChatTextLayout(
                        Self.string(
                            BubbleFormat.compactCount(reaction.count), MacTypography.body,
                            reaction.isFromSelf ? inverted : idle), width: 100)
                    let size = CGSize(width: max(34, 10 + 16 + 5 + count.size.width + 10), height: 26)
                    if rx > 0, rx + size.width > captionWidth { y += 31; rx = 0 }
                    let box = CGRect(origin: CGPoint(x: x + rx, y: y), size: size)
                    lastReaction = box
                    panels.append((box, reaction.isFromSelf ? tint : tint.withAlphaComponent(0.15), 13))
                    parts.append(
                        TextPart(
                            layout: emoji,
                            origin: CGPoint(
                                x: box.minX + 10 + floor((16 - emoji.size.width) / 2),
                                y: box.midY - emoji.size.height / 2)))
                    parts.append(
                        TextPart(layout: count, origin: CGPoint(x: box.minX + 31, y: box.midY - count.size.height / 2)))
                    targets.append((box, .react(reaction.isFromSelf ? nil : reaction.emoji)))
                    used = max(used, rx + size.width)
                    rx += size.width + 5
                }
                y += 26
            }
            if kind != .call {
                let stamp = message.date.formatted(date: .omitted, time: .shortened)
                let status = isOutgoing ? MessageDeliveryStatus(coreState: message.state) : nil
                let receiptSize = MacTypography.bubbleTime.pointSize
                let receiptWidth = status.map { ReceiptGlyph.width($0, context: .bubble, size: receiptSize) + 3 } ?? 0
                let edited = message.isEdited == true ? String(localized: "edited") + " " : ""
                let meta = ChatTextLayout(Self.string(edited + stamp, MacTypography.bubbleTime, secondary), width: width)
                let metaWidth = meta.size.width + receiptWidth
                let lastWidth = lastReaction.map { $0.maxX - x } ?? body.lines.last?.width
                let combined = (lastWidth ?? 0) + 10 + metaWidth
                let inline =
                    lastWidth != nil && combined <= captionWidth
                    && (lastReaction != nil || options.preview == nil && kind != .emoji)
                used = max(used, inline ? ceil(combined) : ceil(metaWidth))
                if !inline { y += meta.size.height }
                let metaY = if inline, let lastReaction { lastReaction.midY - meta.size.height / 2 } else { y - meta.size.height }
                let metaX = x + used - metaWidth
                parts.append(TextPart(layout: meta, origin: CGPoint(x: metaX, y: metaY)))
                if let status {
                    receipt = (
                        status,
                        CGRect(
                            x: metaX + meta.size.width + 3, y: metaY, width: receiptWidth - 3, height: meta.size.height),
                        style.outgoingCheck, secondary, style.failed
                    )
                }
            }
            if fill == nil { selectionColor = style.plainSelection }
            if var panel = quote {
                panel.rect.size.width = used
                quote = panel
                if let source = message.quote, let id = source.messageId, source.chatId == nil || source.chatId == message.chatId
                {
                    targets.append((panel.rect, .quote(id)))
                }
            }
            size = CGSize(width: used + 28, height: y + 8)
            height = max(gap + size.height + 2, self.avatar == nil ? 0 : Self.avatarSize + gap + 2)
        }
    }

    private static let nameFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let replyFont = NSFont.systemFont(ofSize: 13)
    private static let reactionFont = NSFont.systemFont(ofSize: 16)

    func mediaClip(in rect: CGRect) -> CGPath {
        guard mediaInset > 0 else { return CGPath(rect: rect, transform: nil) }
        let radii = BubbleCornerRadii.resolve(
            direction: isOutgoing ? .outgoing : .incoming, position: position, mainRadius: corner)
        let path = CGMutablePath()
        let corners = [
            (CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), radii.topRight),
            (CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY), radii.bottomRight),
            (CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY), radii.bottomLeft),
            (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), radii.topLeft),
        ]
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        for (corner, next, radius) in corners {
            path.addArc(tangent1End: corner, tangent2End: next, radius: min(max(0, radius - 2), rect.width / 2, rect.height / 2))
        }
        path.closeSubpath()
        return path
    }

    private static func string(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    @discardableResult
    private mutating func add(_ text: String, font: NSFont, color: NSColor, width: CGFloat, at point: CGPoint) -> ChatTextLayout {
        let layout = ChatTextLayout(Self.string(text, font, color), width: width)
        parts.append(TextPart(layout: layout, origin: point))
        return layout
    }

    private mutating func pill(_ text: String, width: CGFloat, style: ChatRowStyle) {
        isPill = true
        fill = style.pill
        // A capsule of text + 16 by text + 6, centred in a 30 pt row.
        let label = add(text, font: MacTypography.datePill, color: style.pillText, width: width, at: CGPoint(x: 8, y: 3))
        size = CGSize(width: label.size.width + 16, height: label.size.height + 6)
        height = max(30, size.height + 8)
        gap = floor((height - size.height) / 2)
    }

    func origin(in rowWidth: CGFloat) -> CGPoint {
        let margin = Self.margin
        let x =
            isBar
            ? 10
            : isPill
                ? (rowWidth - size.width) / 2
                : isOutgoing ? rowWidth - margin - size.width : isGroupColumn ? margin + Self.avatarSize : margin
        return CGPoint(x: floor(x), y: gap)
    }

    /// The drawn background: the bubble, or for the unread bar the row's width less 10 at each side.
    func backgroundSize(in rowWidth: CGFloat) -> CGSize {
        isBar ? CGSize(width: max(0, rowWidth - 20), height: size.height) : size
    }
}
