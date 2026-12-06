import CoreText
import SwiftUI
import UIKit
import os

/// Column widths and row heights of a message table, measured with the UIKit fonts its cells are drawn with.
struct TableMetrics: Equatable, Sendable {
    let widths: [CGFloat]
    /// The header row first.
    let heights: [CGFloat]
    /// Horizontal and vertical cell padding.
    let padding: CGSize
    /// The last header cell's trailing inset when it makes room for the expand mark, otherwise 0.
    var markInset: CGFloat = 0

    var width: CGFloat { widths.reduce(0, +) }
    var height: CGFloat { heights.reduce(0, +) }

    /// The code block's insets at the default text size, growing with the body size up to a third more.
    static func padding(base: CGFloat) -> CGSize {
        let scale = min(1.35, base / DiguesTypography.defaultBaseSize)
        return CGSize(width: (9 * scale).rounded(), height: (5 * scale).rounded())
    }

    /// The last header cell's trailing inset in the bubble, which keeps its text clear of the expand mark.
    static func markInset(_ padding: CGSize) -> CGFloat { max(padding.width, 20) }

    /// Columns for a table `available` points wide, every column at most 40 characters. A finite width wraps cells
    /// between words instead of scrolling (see `fit`). `.infinity` gives the full-screen viewer's natural widths.
    /// `marked` reserves the expand mark's room in the last header cell.
    static func make(_ table: MessageMarkup.Table, base: CGFloat, available: CGFloat, marked: Bool = false) -> TableMetrics {
        let key = Key(base: base, available: available, marked: marked, table: table)
        if let hit = recent.withLock({ $0.first { $0.key == key }?.metrics }) { return hit }
        let padding = padding(base: base)
        let last = table.header.count - 1
        /// Horizontal padding of a cell, both sides together.
        func inset(_ row: Int, _ column: Int) -> CGFloat {
            marked && row == 0 && column == last ? padding.width + markInset(padding) : 2 * padding.width
        }
        let lineSpacing = DiguesTypography.messageLineSpacing(size: base)
        let character = NSAttributedString(string: "0", attributes: [.font: MessageTextStyle.uiFont([], base: base, cell: .body)])
            .size().width
        let cap = (40 * character).rounded(.up) + 2 * padding.width
        let texts = ([table.header] + table.rows).enumerated().map { index, row in
            row.map { MessageTextStyle.measure($0, base: base, cell: index == 0 ? .header : .body) }
        }
        var natural = [CGFloat](repeating: 0, count: table.header.count)
        var unbreakable = natural
        for (index, row) in texts.enumerated() {
            for (column, text) in row.enumerated() where column < natural.count {
                natural[column] = min(cap, max(natural[column], lineWidth(text) + inset(index, column)))
                unbreakable[column] = min(cap, max(unbreakable[column], widestSegment(text) + inset(index, column)))
            }
        }
        var widths = fit(
            natural: natural, unbreakable: unbreakable, minimum: (6 * character).rounded(.up) + 2 * padding.width,
            available: available)
        let total = widths.reduce(0, +)
        if available.isFinite, total > 0, total < available {
            widths = widths.map { $0 * available / total }
        }
        let lineHeight = MessageTextStyle.uiFont([], base: base, cell: .body).lineHeight
        let heights: [CGFloat] = texts.enumerated().map { index, row in
            let tallest =
                row.enumerated().map { column, text in
                    let width = widths[min(column, widths.count - 1)] - inset(index, column)
                    return textHeight(text, width: width, lineSpacing: lineSpacing)
                }.max() ?? 0
            return max(tallest, lineHeight) + 2 * padding.height
        }
        let metrics = TableMetrics(widths: widths, heights: heights, padding: padding, markInset: marked ? markInset(padding) : 0)
        recent.withLock { entries in
            entries.insert((key, metrics), at: 0)
            if entries.count > 24 { entries.removeLast() }
        }
        return metrics
    }

    /// Widths for `available` points that never break inside a word. Columns that fit keep their natural width;
    /// otherwise they shrink in proportion to it, none below its floor: its longest word (at most half the width, so a
    /// URL still wraps) or `minimum`. When the floors alone overflow, every column takes its floor and the table runs
    /// past the trailing edge, where the preview fades it out.
    nonisolated static func fit(natural: [CGFloat], unbreakable: [CGFloat], minimum: CGFloat, available: CGFloat) -> [CGFloat] {
        guard !natural.isEmpty, natural.reduce(0, +) > available else { return natural }
        let floors = natural.indices.map { min(natural[$0], max(minimum, min(unbreakable[$0], available / 2))) }
        guard floors.reduce(0, +) < available else { return floors }
        var pinned = Set<Int>()
        while true {
            let fixed = pinned.reduce(CGFloat(0)) { $0 + floors[$1] }
            let scalable = natural.indices.filter { !pinned.contains($0) }.reduce(CGFloat(0)) { $0 + natural[$1] }
            let scale = scalable > 0 ? (available - fixed) / scalable : 0
            let newlyPinned = natural.indices.filter { !pinned.contains($0) && natural[$0] * scale < floors[$0] }
            guard newlyPinned.isEmpty else {
                pinned.formUnion(newlyPinned)
                continue
            }
            // Whole points rounded down, never below the floor; the points left go one each to the shrinking columns
            // that lost the most.
            var widths = natural.indices.map {
                pinned.contains($0) ? floors[$0] : max(floors[$0], (natural[$0] * scale).rounded(.down))
            }
            let shrinking = natural.indices.filter { !pinned.contains($0) }
                .sorted { natural[$0] * scale - widths[$0] > natural[$1] * scale - widths[$1] }
            var left = available - widths.reduce(0, +)
            for column in shrinking where left >= 1 {
                widths[column] += 1
                left -= 1
            }
            if let last = shrinking.last { widths[last] += left }
            return widths
        }
    }

    /// What the bubble shows of a table: at most `previewLines` cell lines of it, faded where it is cut, with a
    /// "Show Table" footer under a cut table.
    struct Preview: Equatable, Sendable {
        let metrics: TableMetrics
        /// The grid's visible height.
        let visible: CGFloat
        let cutBottom: Bool
        let cutSide: Bool
        /// The footer row's height, 0 for a table shown whole.
        let footer: CGFloat

        var height: CGFloat { visible + footer }
    }

    static let previewLines: CGFloat = 10

    /// "Show Table", like the code block's language label.
    static func footerFont(base: CGFloat) -> UIFont {
        .systemFont(ofSize: MessageTextStyle.cellSize(base: base), weight: .semibold)
    }

    static func preview(_ table: MessageMarkup.Table, base: CGFloat, available: CGFloat) -> Preview {
        let marked = preview(make(table, base: base, available: available, marked: true), base: base, available: available)
        guard marked.footer > 0 else { return marked }
        // A cut table has its footer instead of the mark, so its header needs no room for it, unless that room was
        // all that cut it.
        let plain = preview(make(table, base: base, available: available), base: base, available: available)
        return plain.footer > 0 ? plain : marked
    }

    private static func preview(_ metrics: TableMetrics, base: CGFloat, available: CGFloat) -> Preview {
        let line =
            MessageTextStyle.uiFont([], base: base, cell: .body).lineHeight + DiguesTypography.messageLineSpacing(size: base)
        let limit = (previewLines * line).rounded()
        let cutBottom = metrics.height > limit
        let cutSide = available.isFinite && metrics.width > available + 0.5
        let label = footerFont(base: base).lineHeight + 2 * metrics.padding.height
        let footer = cutBottom || cutSide ? max(44, label.rounded(.up)) : 0
        return Preview(
            metrics: metrics, visible: cutBottom ? limit : metrics.height, cutBottom: cutBottom, cutSide: cutSide, footer: footer)
    }

    /// The cheap fields first: `==` compares in declaration order.
    private struct Key: Equatable, Sendable {
        let base: CGFloat
        let available: CGFloat
        let marked: Bool
        let table: MessageMarkup.Table
    }

    /// Every layout pass asks again; the visible tables stay measured.
    private static let recent = OSAllocatedUnfairLock<[(key: Key, metrics: TableMetrics)]>(initialState: [])

    /// The text on one line, rounded up so the same width never wraps it.
    nonisolated static func lineWidth(_ text: NSAttributedString) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let line = CTLineCreateWithAttributedString(text)
        return (CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)).rounded(.up)
    }

    /// The widest piece the text can't break inside: a word, or a single CJK character.
    nonisolated static func widestSegment(_ text: NSAttributedString) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let string = text.string as CFString
        let tokenizer = CFStringTokenizerCreate(
            nil, string, CFRange(location: 0, length: text.length), kCFStringTokenizerUnitLineBreak, nil)
        var widest: CGFloat = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let piece = text.attributedSubstring(from: NSRange(location: range.location, length: range.length))
            widest = max(widest, lineWidth(piece))
        }
        return widest
    }

    /// The wrapped height as SwiftUI draws it: CoreText lines with `lineSpacing` between them.
    nonisolated static func textHeight(_ text: NSAttributedString, width: CGFloat, lineSpacing: CGFloat) -> CGFloat {
        guard text.length > 0, width > 0 else { return 0 }
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(
            setter, CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil), nil)
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        let heights = lines.map { line in
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            // SwiftUI keeps the line height of the fonts it was given when glyphs fall back to another (CJK).
            let range = CTLineGetStringRange(line)
            var given: CGFloat = 0
            text.enumerateAttribute(.font, in: NSRange(location: range.location, length: range.length)) { font, _, _ in
                given = max(given, (font as? UIFont)?.lineHeight ?? 0)
            }
            return max(ascent + descent + leading, given)
        }
        return heights.reduce(0, +) + lineSpacing * CGFloat(max(0, heights.count - 1))
    }
}

/// A markdown table: a bordered monospaced grid with a tinted header row, wrapped to fit the bubble. A tap opens it
/// full screen.
struct MessageTableView: View {
    let table: MessageMarkup.Table
    let base: CGFloat
    let textColor: Color
    let linkColor: Color
    @Binding var revealed: Bool
    /// Off in the full-screen viewer itself.
    var expands = true
    @Environment(\.hairline) private var hairline
    @Environment(\.diguesTheme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        // The bubble's inline blocks round 4 pt; the viewer has room for more.
        let shape = RoundedRectangle(cornerRadius: expands ? 4 : 10, style: .continuous)
        let frame = TableFrameLayout(table: table, base: base, limited: expands) {
            GeometryReader { proxy in
                content(proxy.size.width)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(textColor.opacity(Self.lineOpacity), lineWidth: 2 * hairline) }
        if expands {
            frame
                .contentShape(shape)
                .onTapGesture(perform: expand)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    Text(verbatim: table.header.map { Self.spoken($0, revealed: revealed) }.joined(separator: ", "))
                )
                .accessibilityValue(Text("\(table.rows.count) rows"))
                .accessibilityAction(named: "Show Table", expand)
        } else {
            frame
        }
    }

    /// Grid lines and border.
    static let lineOpacity = 0.35

    /// The cell's text for VoiceOver, an unrevealed spoiler said as "Spoiler".
    static func spoken(_ inline: MessageMarkup.Inline, revealed: Bool) -> String {
        guard inline.hasSpoiler, !revealed else { return inline.text }
        let source = inline.text as NSString
        return inline.runs.map { run in
            run.style.contains(.spoiler) ? String(localized: "Spoiler") : source.substring(with: run.range)
        }.joined()
    }

    /// The whole table in the viewer; in the bubble its first lines, faded where cut, over a "Show Table" footer.
    @ViewBuilder private func content(_ width: CGFloat) -> some View {
        if expands {
            let preview = TableMetrics.preview(table, base: base, available: width)
            let fade = (2 * MessageTextStyle.uiFont([], base: base, cell: .body).lineHeight).rounded()
            VStack(spacing: 0) {
                grid(preview.metrics, height: preview.visible, width: width)
                    .frame(width: width, height: preview.visible, alignment: .topLeading)
                    .clipped()
                    .mask { Self.fade(preview.cutBottom, fade / preview.visible, from: .top, to: .bottom) }
                    .mask { Self.fade(preview.cutSide, fade / width, from: .leading, to: .trailing) }
                    .overlay(alignment: .topTrailing) {
                        // A cut table has its footer instead.
                        if preview.footer == 0 { expandMark }
                    }
                if preview.footer > 0 {
                    Button(action: expand) {
                        Text("Show Table")
                            .font(Font(TableMetrics.footerFont(base: base)))
                            // The plain accent is too faint on light bubbles (2.96:1 on the default green one).
                            .foregroundStyle(linkColor.mix(with: textColor, by: 0.25))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                    .frame(height: preview.footer)
                    .overlay(alignment: .top) { textColor.opacity(Self.lineOpacity).frame(height: hairline) }
                }
            }
        } else {
            grid(TableMetrics.make(table, base: base, available: width))
        }
    }

    /// Inside the last header cell's reserved inset, like the code block's mark. The whole table opens on a tap.
    private var expandMark: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 8, weight: .bold))
            .padding(5)
            .foregroundStyle(linkColor)
            .accessibilityHidden(true)
    }

    /// Opaque, or fading out over the last `fraction` when cut.
    private static func fade(_ cut: Bool, _ fraction: CGFloat, from start: UnitPoint, to end: UnitPoint) -> LinearGradient {
        // A zero-sized frame gives an infinite or NaN fraction.
        let fraction = fraction.isFinite ? min(1, max(0, fraction)) : 0
        return LinearGradient(
            stops: [
                .init(color: .black, location: 0), .init(color: .black, location: cut ? 1 - fraction : 1),
                .init(color: cut ? .clear : .black, location: 1),
            ], startPoint: start, endPoint: end)
    }

    private func expand() {
        MessageTableViewer.present(table, base: base, theme: theme, openURL: openURL)
    }

    /// The bubble builds only the cells that start inside `height` × `width`; the viewer builds them all.
    private func grid(_ metrics: TableMetrics, height: CGFloat = .infinity, width: CGFloat = .infinity) -> some View {
        let columns = table.header.count
        let rows = [table.header] + table.rows
        let shownRows = Self.starts(metrics.heights).prefix { $0 < height }.count
        let shownColumns = Self.starts(metrics.widths).prefix { $0 < width }.count
        let cells = (0..<shownRows).flatMap { row in (0..<shownColumns).map { (row * columns + $0, row, $0) } }
        return TableCellsLayout(metrics: metrics, columns: shownColumns, alignments: table.alignments) {
            ForEach(cells, id: \.0) { _, row, column in
                let cell = InlineMarkupText(
                    inline: rows[row][column], base: base, textColor: textColor, linkColor: linkColor, revealed: $revealed,
                    cell: row == 0 ? .header : .body
                )
                .multilineTextAlignment(Self.textAlignment(table.alignments[column]))
                if expands {
                    cell
                } else if row == 0 {
                    cell.accessibilityAddTraits(.isHeader)
                } else {
                    cell.accessibilityLabel(
                        Text(
                            verbatim: Self.spoken(table.header[column], revealed: revealed) + ": "
                                + Self.spoken(rows[row][column], revealed: revealed)))
                }
            }
        }
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                textColor.opacity(0.07).frame(width: metrics.width, height: metrics.heights.first ?? 0)
                Self.gridLines(metrics).stroke(textColor.opacity(Self.lineOpacity), lineWidth: hairline)
            }
        }
    }

    /// Where each row or column starts.
    private static func starts(_ sizes: [CGFloat]) -> [CGFloat] {
        var start: CGFloat = 0
        return sizes.map { size in
            defer { start += size }
            return start
        }
    }

    private static func gridLines(_ metrics: TableMetrics) -> Path {
        Path { path in
            var x: CGFloat = 0
            for width in metrics.widths.dropLast() {
                x += width
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: metrics.height))
            }
            var y: CGFloat = 0
            for height in metrics.heights.dropLast() {
                y += height
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: metrics.width, y: y))
            }
        }
    }

    private static func textAlignment(_ alignment: MessageMarkup.Table.Alignment) -> TextAlignment {
        switch alignment {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }
}

/// The table's frame: the full proposed width (or its natural width unconstrained); its rows' height, or the preview's
/// in the bubble.
private struct TableFrameLayout: Layout {
    let table: MessageMarkup.Table
    let base: CGFloat
    let limited: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let available = proposal.width ?? .infinity
        if limited, available.isFinite {
            return CGSize(width: available, height: TableMetrics.preview(table, base: base, available: available).height)
        }
        let metrics = TableMetrics.make(table, base: base, available: available)
        return CGSize(width: proposal.width ?? metrics.width, height: metrics.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Places the cells row by row in the first `columns` measured columns, each inset by the padding and aligned in its
/// column.
private struct TableCellsLayout: Layout {
    let metrics: TableMetrics
    let columns: Int
    let alignments: [MessageMarkup.Table.Alignment]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: metrics.width, height: metrics.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard columns > 0 else { return }
        var xs: [CGFloat] = [], ys: [CGFloat] = []
        _ = metrics.widths.reduce(bounds.minX) {
            xs.append($0); return $0 + $1
        }
        _ = metrics.heights.reduce(bounds.minY) {
            ys.append($0); return $0 + $1
        }
        for (index, subview) in subviews.enumerated() {
            let row = index / columns, column = index % columns
            guard row < ys.count, column < xs.count else { continue }
            let marked = row == 0 && column == metrics.widths.count - 1 && metrics.markInset > 0
            let trailing = marked ? metrics.markInset : metrics.padding.width
            let width = max(0, metrics.widths[column] - metrics.padding.width - trailing)
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let gap = max(0, width - size.width)
            let shift: CGFloat =
                switch alignments[column] {
                case .left: 0
                case .center: gap / 2
                case .right: gap
                }
            subview.place(
                at: CGPoint(x: xs[column] + metrics.padding.width + shift, y: ys[row] + metrics.padding.height),
                proposal: ProposedViewSize(width: width, height: size.height))
        }
    }
}

/// Lists: each marker in a gutter as wide as the widest marker of its kind (`9.` and `10.` end at the same x), item
/// text in a hanging indent, nested items starting under their parent's text.
struct MessageListView: View {
    let items: [MessageMarkup.ListItem]
    let base: CGFloat
    let textColor: Color
    let linkColor: Color
    @Binding var revealed: Bool

    var body: some View {
        let layout = Self.layout(items, base: base)
        VStack(alignment: .leading, spacing: DiguesTypography.messageLineSpacing(size: base)) {
            ForEach(Array(zip(items, layout).enumerated()), id: \.offset) { _, pair in
                let (item, place) = pair
                HStack(alignment: .firstTextBaseline, spacing: place.gap) {
                    Text(verbatim: Self.label(item.marker))
                        .font(MessageTextStyle.font([], base: base))
                        .foregroundStyle(textColor)
                        .frame(width: place.marker, alignment: Self.kind(item.marker) == 1 ? .trailing : .leading)
                        .accessibilityHidden(item.marker == .bullet)
                    InlineMarkupText(
                        inline: item.content, base: base, textColor: textColor, linkColor: linkColor, revealed: $revealed)
                }
                .padding(.leading, place.indent)
            }
        }
    }

    static func label(_ marker: MessageMarkup.ListItem.Marker) -> String {
        switch marker {
        case .ordered(let number): "\(number)."
        default: marker.prefix.trimmingCharacters(in: .whitespaces)
        }
    }

    /// 0 bullet, 1 number, 2 task box.
    private static func kind(_ marker: MessageMarkup.ListItem.Marker) -> Int {
        switch marker {
        case .bullet: 0
        case .ordered: 1
        case .task: 2
        }
    }

    /// Per item: its indent, its marker column width and the gap before the text.
    static func layout(_ items: [MessageMarkup.ListItem], base: CGFloat) -> [(indent: CGFloat, marker: CGFloat, gap: CGFloat)] {
        let font = MessageTextStyle.uiFont([], base: base)
        var widest = [CGFloat](repeating: 0, count: 3)
        for item in items {
            let width = TableMetrics.lineWidth(NSAttributedString(string: label(item.marker), attributes: [.font: font]))
            widest[kind(item.marker)] = max(widest[kind(item.marker)], width)
        }
        let gap = (base * 0.35).rounded()
        // Where each level's text starts, so a nested item lines up under its parent's words.
        var textStart = [CGFloat](repeating: 0, count: 5)
        return items.map { item in
            let level = min(max(item.level, 0), 3)
            let indent = level == 0 ? 0 : textStart[level]
            let marker = widest[kind(item.marker)]
            textStart[level + 1] = indent + marker + gap
            return (indent, marker, gap)
        }
    }
}

/// A table full screen: columns at their natural width (up to 40 characters), scrolling both ways, pinch to zoom out.
final class MessageTableViewer: UIViewController, UIScrollViewDelegate {
    private let table: MessageMarkup.Table
    private let base: CGFloat
    private let theme: DiguesTheme
    private let openURL: OpenURLAction
    private let scroll = UIScrollView()
    private var content: UIView?
    private var placed = false
    private var copiedReset: Task<Void, Never>?
    private static let margin: CGFloat = 16

    static func present(_ table: MessageMarkup.Table, base: CGFloat, theme: DiguesTheme, openURL: OpenURLAction) {
        let navigation = UINavigationController(
            rootViewController: MessageTableViewer(table: table, base: base, theme: theme, openURL: openURL))
        navigation.modalPresentationStyle = .fullScreen
        navigation.overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        let top = UIApplication.shared.topViewController
        // A second tap lands while the first viewer is already presented.
        if let shown = top as? UINavigationController, shown.viewControllers.first is MessageTableViewer { return }
        UIApplication.shared.dismissKeyboard()
        top?.present(navigation, animated: true)
    }

    private init(table: MessageMarkup.Table, base: CGFloat, theme: DiguesTheme, openURL: OpenURLAction) {
        self.table = table
        self.base = base
        self.theme = theme
        self.openURL = openURL
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(theme.list.plainBackground)
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        let copy = UIBarButtonItem(image: UIImage(systemName: "doc.on.doc"))
        copy.primaryAction = UIAction(image: copy.image) { [weak self, weak copy, table] _ in
            UIPasteboard.general.string =
                ([table.header] + table.rows).map { $0.map(\.text).joined(separator: "\t") }.joined(separator: "\n")
            DiguesHaptics.tap()
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Copied"))
            copy?.image = UIImage(systemName: "checkmark")
            self?.copiedReset?.cancel()
            self?.copiedReset = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(1.2)) } catch { return }
                copy?.image = UIImage(systemName: "doc.on.doc")
            }
        }
        copy.accessibilityLabel = String(localized: "Copy Table")
        navigationItem.rightBarButtonItem = copy

        let metrics = TableMetrics.make(table, base: base, available: .infinity)
        let host = UIHostingController(
            rootView: TableViewerContent(table: table, base: base, theme: theme)
                .environment(\.diguesTheme, theme)
                .environment(\.openURL, openURL))
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        host.view.frame = CGRect(x: 0, y: 0, width: metrics.width, height: metrics.height)
        addChild(host)
        scroll.addSubview(host.view)
        host.didMove(toParent: self)
        content = host.view
        scroll.contentSize = host.view.frame.size
        scroll.delegate = self
        scroll.maximumZoomScale = 2
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scroll)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let content else { return }
        let unzoomed = content.bounds.width
        let room = scroll.bounds.inset(by: scroll.safeAreaInsets).width - 2 * Self.margin
        // Not laid out yet.
        guard room > 0 else { return }
        scroll.minimumZoomScale = unzoomed > 0 ? min(1, room / unzoomed) : 1
        if scroll.zoomScale < scroll.minimumZoomScale { scroll.zoomScale = scroll.minimumZoomScale }
        center()
        guard !placed else { return }
        placed = true
        scroll.contentOffset = CGPoint(x: -scroll.adjustedContentInset.left, y: -scroll.adjustedContentInset.top)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    /// The table hangs from the top bar; one narrower than the screen is centred across, a wider one keeps the margin at
    /// both ends.
    private func center() {
        let visible = scroll.bounds.inset(by: scroll.safeAreaInsets)
        let horizontal = max(Self.margin, (visible.width - scroll.contentSize.width) / 2)
        scroll.contentInset = UIEdgeInsets(top: Self.margin, left: horizontal, bottom: Self.margin, right: horizontal)
    }
}

/// The viewer's table, with its own spoiler state.
private struct TableViewerContent: View {
    let table: MessageMarkup.Table
    let base: CGFloat
    let theme: DiguesTheme
    @State private var revealed = false

    var body: some View {
        MessageTableView(
            table: table, base: base, textColor: theme.list.primaryText, linkColor: theme.accent, revealed: $revealed,
            expands: false)
    }
}
