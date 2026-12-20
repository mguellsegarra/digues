import SwiftUI
import UIKit

/// Fonts for each inline style, in SwiftUI for drawing and in UIKit for the CoreText measuring that has to match it.
enum MessageTextStyle {
    static func size(_ style: MessageMarkup.Style, base: CGFloat) -> CGFloat {
        if style.contains(.heading1) { return (base * 1.44).rounded() }
        if style.contains(.heading2) { return (base * 1.2).rounded() }
        if style.contains(.code) { return base - 1 }
        return base
    }

    private static func weight(_ style: MessageMarkup.Style) -> (Font.Weight, UIFont.Weight) {
        let bold = style.contains(.bold) || !style.isDisjoint(with: .headings)
        if bold, style.contains(.italic) { return (.semibold, .semibold) }
        return bold ? (.bold, .bold) : (.regular, .regular)
    }

    /// Table cells draw monospaced at the code block size, like a terminal table; the header row semibold.
    enum Cell { case header, body }

    static func cellSize(base: CGFloat) -> CGFloat { (base * 0.82).rounded() }

    static func font(
        _ style: MessageMarkup.Style, base: CGFloat, cell: Cell? = nil, family: ModernFontFamily? = nil
    ) -> Font {
        if let cell {
            let font = Font.system(
                size: cellSize(base: base), weight: cell == .header ? .semibold : weight(style).0, design: .monospaced)
            return style.contains(.italic) ? font.italic() : font
        }
        if style.contains(.code) {
            let font = Font.system(size: size(style, base: base), weight: weight(style).0, design: .monospaced)
            return style.contains(.italic) ? font.italic() : font
        }
        guard let family else {
            let font = Font.system(size: size(style, base: base), weight: weight(style).0, design: .default)
            return style.contains(.italic) ? font.italic() : font
        }
        return Font(uiFont(style, base: base, cell: nil, family: family))
    }

    static func uiFont(
        _ style: MessageMarkup.Style, base: CGFloat, cell: Cell? = nil, family: ModernFontFamily? = nil
    ) -> UIFont {
        let size = cell == nil ? size(style, base: base) : cellSize(base: base)
        let weight = cell == .header ? .semibold : weight(style).1
        if cell != nil || style.contains(.code) {
            var font = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
            if style.contains(.italic), let descriptor = font.fontDescriptor.withSymbolicTraits(.traitItalic) {
                font = UIFont(descriptor: descriptor, size: size)
            }
            return font
        }
        guard let family else {
            var font = UIFont.systemFont(ofSize: size, weight: weight)
            if style.contains(.italic), let descriptor = font.fontDescriptor.withSymbolicTraits(.traitItalic) {
                font = UIFont(descriptor: descriptor, size: size)
            }
            return font
        }
        return ModernFont.uiFont(size: size, weight: weight, family: family, italic: style.contains(.italic))
    }

    static func mentionFont(base: CGFloat, cell: Cell? = nil, family: ModernFontFamily? = nil) -> Font {
        if cell != nil {
            return Font.system(size: cellSize(base: base), weight: .semibold, design: .monospaced)
        }
        guard let family else {
            return Font.system(size: size([], base: base), weight: .semibold)
        }
        return Font(mentionUIFont(base: base, cell: nil, family: family))
    }

    static func mentionUIFont(base: CGFloat, cell: Cell? = nil, family: ModernFontFamily? = nil) -> UIFont {
        let fontSize = cell == nil ? size([], base: base) : cellSize(base: base)
        if cell != nil {
            return UIFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
        }
        guard let family else {
            return UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        }
        return ModernFont.uiFont(size: fontSize, weight: .semibold, family: family)
    }

    /// True when no styled markup run overlaps `range`, so a mention takes its semibold weight without overriding markup.
    static func isPlain(_ range: NSRange, in inline: MessageMarkup.Inline) -> Bool {
        !inline.runs.contains { !$0.style.isEmpty && NSIntersectionRange($0.range, range).length > 0 }
    }

    /// The same text and fonts as the drawn Text, for BubbleTimestampLayout and the long-press link lookup.
    static func measure(
        _ inline: MessageMarkup.Inline, base: CGFloat, cell: Cell? = nil, mentions: MentionRoster = MentionRoster(),
        linksCommands: Bool = false, family: ModernFontFamily? = nil
    ) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: inline.text, attributes: [.font: uiFont([], base: base, cell: cell, family: family)])
        for run in inline.runs {
            if !run.style.isEmpty {
                result.addAttribute(
                    .font, value: uiFont(run.style, base: base, cell: cell, family: family), range: run.range)
            }
            if let link = run.link { result.addAttribute(.link, value: link, range: run.range) }
        }
        for mention in mentions.spans(in: inline.text) where isPlain(mention.range, in: inline) {
            result.addAttribute(.font, value: mentionUIFont(base: base, cell: cell, family: family), range: mention.range)
        }
        for span in linksCommands && cell == nil ? BotCommands.spans(in: inline.text) : []
        where isPlain(span.range, in: inline) {
            result.addAttribute(.font, value: mentionUIFont(base: base, cell: cell, family: family), range: span.range)
        }
        return result
    }
}

/// Message text with its markup applied: paragraphs, `>` quotes and code blocks stacked in the bubble column.
struct FormattedMessageText: View {
    let formatted: MessageMarkup.Formatted
    let isOutgoing: Bool
    var base: CGFloat = DiguesTypography.defaultBaseSize
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline
    @State private var revealed = false

    var body: some View {
        BubbleColumnLayout(spacing: 6) {
            ForEach(Array(formatted.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let inline):
                    InlineMarkupText(inline: inline, base: base, textColor: textColor, linkColor: accent, revealed: $revealed)
                case .quote(let inline):
                    InlineMarkupText(inline: inline, base: base - 1, textColor: textColor, linkColor: accent, revealed: $revealed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 9)
                        .padding(.trailing, 20)
                        .padding(.vertical, 4)
                        .background(InlineBlockBackground(color: accent))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "quote.closing")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(accent)
                                .padding(5)
                                .accessibilityHidden(true)
                        }
                        .fillsBubbleColumn()
                case .code(let language, let text, let highlights):
                    CodeBlockView(
                        language: language, code: text, highlights: highlights, base: base,
                        textColor: textColor, accent: accent
                    )
                    .fillsBubbleColumn()
                case .table(let table):
                    MessageTableView(table: table, base: base, textColor: textColor, linkColor: accent, revealed: $revealed)
                case .divider:
                    // Half the column, centred; the column spacing gives it a paragraph gap on each side.
                    textColor.opacity(0.25)
                        .frame(height: hairline)
                        .scaleEffect(x: 0.5)
                        .accessibilityHidden(true)
                        .fillsBubbleColumn()
                case .list(let items):
                    MessageListView(items: items, base: base, textColor: textColor, linkColor: accent, revealed: $revealed)
                }
            }
        }
    }

    private var textColor: Color { isOutgoing ? theme.bubbles.outgoingText : theme.bubbles.incomingText }
    private var accent: Color { isOutgoing ? theme.bubbles.outgoingAccentText : theme.bubbles.incomingAccentText }

    /// What BubbleTimestampLayout needs: the last paragraph's text, or none when a block ends the message.
    static func timestampMeasure(
        _ formatted: MessageMarkup.Formatted,
        base: CGFloat = DiguesTypography.defaultBaseSize,
        mentions: MentionRoster = MentionRoster(),
        linksCommands: Bool = false,
        family: ModernFontFamily? = nil
    ) -> BubbleTextMeasure {
        guard case .paragraph(let last) = formatted.blocks.last else { return BubbleTextMeasure(last: nil, blocksAbove: true) }
        return BubbleTextMeasure(
            last: MessageTextStyle.measure(
                last, base: base, mentions: mentions, linksCommands: linksCommands, family: family),
            blocksAbove: formatted.blocks.count > 1)
    }
}

/// One paragraph: styled runs in a single Text, spoilers drawn as moving dust until tapped.
struct InlineMarkupText: View {
    let inline: MessageMarkup.Inline
    let base: CGFloat
    let textColor: Color
    let linkColor: Color
    @Binding var revealed: Bool
    /// Set for a table cell, which draws monospaced.
    var cell: MessageTextStyle.Cell?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.modernFontFamily) private var modernFontFamily
    @Environment(\.historySearchQuery) private var searchQuery
    @Environment(\.historyMentions) private var mentions
    @Environment(\.historyLinksCommands) private var linksCommands
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    private var reduceMotion: Bool { systemReducesMotion || !PowerSaving.shared.allows(.interfaceEffects) }

    var body: some View {
        let lineSpacing = DiguesTypography.messageLineSpacing(for: base, family: cell == nil ? modernFontFamily : nil)
        let text = Self.text(
            inline, base: base, textColor: textColor, linkColor: linkColor, hidingSpoilers: inline.hasSpoiler && !revealed,
            query: searchQuery, mentions: mentions, linksCommands: linksCommands, cell: cell, family: modernFontFamily
        )
        .font(MessageTextStyle.font([], base: base, cell: cell, family: modernFontFamily))
        .lineSpacing(lineSpacing)
        .foregroundStyle(textColor)
        // The history finds links under a long press from this frame (MessageLinks.link(at:)). Table cells have none:
        // a preview cuts them, and their links stay reachable full screen.
        .background {
            if cell == nil {
                HistoryTextMarker(
                    measure: MessageTextStyle.measure(
                        inline, base: base, mentions: mentions, linksCommands: linksCommands, family: modernFontFamily),
                    lineSpacing: lineSpacing)
            }
        }
        if inline.hasSpoiler {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: revealed || reduceMotion)) { timeline in
                text.textRenderer(
                    SpoilerRenderer(
                        progress: revealed ? 1 : 0,
                        time: timeline.date.timeIntervalSinceReferenceDate,
                        dust: textColor,
                        search: searchQuery.isEmpty ? nil : SearchMatchRenderer(isDark: theme.isDark)))
            }
            .gesture(TapGesture().onEnded { withAnimation(.easeOut(duration: 0.4)) { revealed = true } }, isEnabled: !revealed)
            .accessibilityAction(named: "Reveal Spoiler") { revealed = true }
        } else if !searchQuery.isEmpty {
            text.textRenderer(SearchMatchRenderer(isDark: theme.isDark))
        } else {
            text
        }
    }

    static func text(
        _ inline: MessageMarkup.Inline, base: CGFloat, textColor: Color, linkColor: Color,
        hidingSpoilers: Bool, query: String, mentions: MentionRoster = MentionRoster(), linksCommands: Bool = false,
        cell: MessageTextStyle.Cell? = nil, family: ModernFontFamily? = nil
    ) -> Text {
        let source = inline.text as NSString
        guard inline.hasSpoiler else {
            // One AttributedString draws faster than a chain of Texts.
            var styled = inline.runs.reduce(into: AttributedString()) {
                $0 += piece(
                    $1, source: source, base: base, linkColor: linkColor, textColor: textColor, hidden: false,
                    cell: cell, family: family)
            }
            // shortcut: mentions inside a spoiler paragraph stay plain; mark them there too if anyone notices.
            for mention in mentions.spans(in: inline.text) {
                guard let range = Range(mention.range, in: styled) else { continue }
                styled[range].link = MessageTextAction.url(mentioning: mention.contactId)
                styled[range].foregroundColor = linkColor
                if MessageTextStyle.isPlain(mention.range, in: inline) {
                    styled[range].font = MessageTextStyle.mentionFont(base: base, cell: cell, family: family)
                }
            }
            // No link in `measure`, so a long press keeps the message menu; `measure` still gets the semibold font.
            for span in linksCommands && cell == nil ? BotCommands.spans(in: inline.text) : []
            where MessageTextStyle.isPlain(span.range, in: inline) {
                guard let range = Range(span.range, in: styled) else { continue }
                styled[range].link = MessageTextAction.url(command: span.command)
                styled[range].foregroundColor = linkColor
                styled[range].font = MessageTextStyle.mentionFont(base: base, cell: cell, family: family)
            }
            return styled.markingSearch(query)
        }
        return inline.runs.reduce(Text(verbatim: "")) { result, run in
            let spoiler = run.style.contains(.spoiler)
            let styled = piece(
                run, source: source, base: base, linkColor: linkColor, textColor: textColor,
                hidden: spoiler && hidingSpoilers, cell: cell, family: family)
            let text = spoiler && hidingSpoilers ? Text(styled) : styled.markingSearch(query)
            return Text("\(result)\(spoiler ? text.customAttribute(SpoilerMark()) : text)")
        }
    }

    /// A hidden spoiler keeps no link, so a tap on it only reveals.
    private static func piece(
        _ run: MessageMarkup.Run, source: NSString, base: CGFloat, linkColor: Color,
        textColor: Color, hidden: Bool, cell: MessageTextStyle.Cell?, family: ModernFontFamily?
    ) -> AttributedString {
        let raw = source.substring(with: run.range)
        var string = AttributedString(raw)
        if !run.style.isEmpty { string.font = MessageTextStyle.font(run.style, base: base, cell: cell, family: family) }
        if run.style.contains(.strike) { string.strikethroughStyle = .single }
        guard !hidden else { return string }
        if run.style.contains(.code) {
            string.link = MessageTextAction.url(copying: raw)
            // A link takes the tint unless it has its own colour; code keeps the text colour.
            string.foregroundColor = textColor
        } else if let link = run.link {
            string.link = run.hidesURL ? MessageTextAction.url(confirming: link) : link
            string.foregroundColor = linkColor
            string.underlineStyle = .single
        }
        return string
    }
}

struct SpoilerMark: TextAttribute {}

extension EnvironmentValues {
    /// The chat's members, so the history can turn `@name` into a link.
    @Entry var historyMentions = MentionRoster()
    /// The chat has a bot, so `/command` in the history sends it on tap.
    @Entry var historyLinksCommands = false
}

/// Draws spoiler runs as flickering dust in the text colour; `progress` 0 → 1 fades the dust out and the words in.
struct SpoilerRenderer: TextRenderer {
    var progress: Double
    var time: Double
    var dust: Color
    var search: SearchMatchRenderer?

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            search?.drawBackground(for: line, in: &context)
            for run in line {
                guard run[SpoilerMark.self] != nil else {
                    context.draw(run)
                    continue
                }
                if progress > 0 {
                    var shown = context
                    shown.opacity = progress
                    shown.draw(run)
                }
                if progress < 1 { drawDust(in: run.typographicBounds.rect, context: context) }
            }
        }
    }

    private func drawDust(in rect: CGRect, context: GraphicsContext) {
        guard rect.width > 0, rect.height > 0 else { return }
        func noise(_ x: Double) -> Double { let v = sin(x) * 43758.5453; return v - v.rounded(.down) }
        let seed = Double(rect.minX * 0.37 + rect.minY * 1.91)
        let count = min(1500, Int(rect.width * rect.height * 0.3))
        // Four alpha levels, one fill each: a fill per particle is too slow for long spoilers.
        var paths = [Path](repeating: Path(), count: 4)
        for i in 0..<count {
            let s = Double(i) + seed
            let rx = noise(s * 12.9898), ry = noise(s * 78.233), phase = noise(s * 3.17) * 2 * .pi
            let speed = 0.6 + rx * 0.8
            let x = rect.minX + rx * rect.width + cos(time * speed + phase) * 1.6
            let y = rect.minY + ry * rect.height + sin(time * speed * 1.3 + phase) * 1.6
            let level = min(3, Int(abs(sin(time * 1.7 * speed + phase)) * 4))
            paths[level].addEllipse(in: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2))
        }
        for (level, path) in paths.enumerated() {
            context.fill(path, with: .color(dust.opacity((0.3 + 0.7 * Double(level) / 3) * (1 - progress))))
        }
    }
}

/// A fenced block, or a table too large to lay out: monospaced, wrapped, on the tinted block background. A tap copies it.
private struct CodeBlockView: View {
    let language: String?
    let code: String
    let highlights: Bool
    let base: CGFloat
    let textColor: Color
    let accent: Color
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @State private var copied = false
    @Environment(\.historySearchQuery) private var searchQuery

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let language {
                Text(language.capitalized)
                    .font(.system(size: (base * 0.82).rounded(), weight: .semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            highlighted.markingSearch(searchQuery)
                .textRenderer(SearchMatchRenderer(isDark: theme.isDark))
                .font(.system(size: (base * 0.82).rounded(), design: .monospaced))
                .foregroundStyle(textColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 9)
        // Room for the code mark; a table has none.
        .padding(.trailing, highlights ? 20 : 9)
        .padding(.vertical, 5)
        .background(InlineBlockBackground(color: accent))
        .overlay(alignment: .topTrailing) {
            ZStack(alignment: .topTrailing) {
                if highlights {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .padding(5)
                        .opacity(copied ? 0 : 1)
                }
                Text("Copied")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.15)))
                    .padding(3)
                    .opacity(copied ? 1 : 0)
            }
            .foregroundStyle(accent)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { copy() }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Copy") { copy() }
    }

    private func copy() {
        UIPasteboard.general.string = code
        DiguesHaptics.tap()
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.easeOut(duration: 0.25)) { copied = false }
        }
    }

    private var highlighted: AttributedString {
        var string = AttributedString(code)
        guard highlights else { return string }
        // Light words on a dark bubble take the dark palette, whatever the system appearance.
        let resolved = UIColor(textColor).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light))
        var white: CGFloat = 0
        resolved.getWhite(&white, alpha: nil)
        let palette = white > 0.5 ? CodeHighlighter.Palette.dark : .light
        for (range, token) in CodeHighlighter.tokens(in: code, language: language) {
            guard let swiftRange = Range(range, in: code),
                let lower = AttributedString.Index(swiftRange.lowerBound, within: string),
                let upper = AttributedString.Index(swiftRange.upperBound, within: string)
            else { continue }
            string[lower..<upper].foregroundColor = palette.colors[token]
            if token == .comment {
                string[lower..<upper].font = .system(size: (base * 0.82).rounded(), design: .monospaced).italic()
            }
        }
        return string
    }
}

// MARK: - Copy and composer

extension MessageMarkup {
    /// Pasteboard type with the text and its markup, so a paste into the composer keeps the formatting while other
    /// apps get clean text.
    static let pasteboardType = "dev.ondori.Digues.markup"

    static func copy(_ text: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": plainText(text), pasteboardType: text]])
    }

    /// The copied text with its markup, while the pasteboard still holds what Digues put there.
    static func pastedMarkup() -> String? {
        UIPasteboard.general.data(forPasteboardType: pasteboardType).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Composer styling: the markers stay, dimmed, and the text between them takes its style.
    static func style(
        _ storage: NSTextStorage, base: CGFloat, textColor: UIColor, paragraph: NSParagraphStyle,
        family: ModernFontFamily? = nil
    ) {
        let text = storage.string
        let length = (text as NSString).length
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.setAttributes(
            [
                .font: MessageTextStyle.uiFont([], base: base, family: family), .foregroundColor: textColor,
                .paragraphStyle: paragraph,
            ], range: NSRange(location: 0, length: length))
        // Restyled on every keystroke, so a huge paste stays plain rather than stalling typing.
        guard length > 0, length <= 16_000, text.rangeOfCharacter(from: CharacterSet(charactersIn: "*_~`|[#\\")) != nil
        else { return }
        let parsed = sourceStyles(text)
        var styles = [Style](repeating: [], count: length)
        for (range, style) in parsed.styles where NSMaxRange(range) <= length {
            for k in range.location..<NSMaxRange(range) { styles[k].formUnion(style) }
        }
        var start = 0
        for k in 1...length where k == length || styles[k] != styles[start] {
            var style = styles[start]
            if !style.isDisjoint(with: .headings) { style.subtract(.headings); style.insert(.bold) }
            let range = NSRange(location: start, length: k - start)
            if !style.isEmpty {
                storage.addAttribute(
                    .font, value: MessageTextStyle.uiFont(style, base: base, family: family), range: range)
            }
            if style.contains(.strike) {
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            if style.contains(.spoiler) {
                storage.addAttribute(.backgroundColor, value: textColor.withAlphaComponent(0.15), range: range)
            }
            start = k
        }
        for marker in parsed.markers where NSMaxRange(marker) <= length {
            storage.addAttribute(.foregroundColor, value: textColor.withAlphaComponent(0.4), range: marker)
        }
    }
}
