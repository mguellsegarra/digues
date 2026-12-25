// Adapted from Telegram for iOS (GPL-2.0-or-later), see NOTICE
import Chatmail
import SwiftUI

/// The composer panel's pages, in tab order.
enum ComposerPanelTab: String, CaseIterable, Identifiable {
    case gifs, stickers, emoji
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .gifs: "GIFs"
        case .stickers: "Stickers"
        case .emoji: "Emoji"
        }
    }

    static let storageKey = "composerPanelTab"
    /// The page the panel opens on: the last one picked.
    static var saved: Self { UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init) ?? .stickers }
}

/// The panel that takes the keyboard's place: GIFs, stickers and emoji side by side, swiped or picked in the glass tab
/// bar at the bottom. Stickers has the settings button beside the bar; Emoji has the keyboard and delete keys.
struct StickerPanel: View {
    let theme: DiguesTheme
    /// While editing only emoji can go in, so there is one page and no tabs.
    let stickerFlight: StickerFlight?
    let emojiOnly: Bool
    let chatStickers: [String]
    let onSend: (URL, String) -> Void
    let onSendGif: (InlineResult) -> Void
    let onSearchGifs: () -> Void
    let onSettings: () -> Void
    let onKeyboard: () -> Void
    /// Set by the text view: an emoji goes in at the caret, and delete removes what is before it.
    var onInsert: (String) -> Void = { _ in }
    var onDelete: () -> Void = {}
    /// One page, or the tab bar over them: hosted apart so the bar stays put while the panel grows or shrinks.
    var part = Part.bar
    /// Incremented each time the panel opens so pages reset to the top without tearing down on tab swipes.
    var resetToken = 0
    /// A tab picked in the bar, for the pager to scroll to.
    var onTab: (ComposerPanelTab) -> Void = { _ in }
    /// Shared by the two parts through the saved choice.
    @AppStorage(ComposerPanelTab.storageKey) private var tab = ComposerPanelTab.stickers
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var selection

    init(
        theme: DiguesTheme, stickerFlight: StickerFlight? = nil, emojiOnly: Bool, chatStickers: [String],
        onSend: @escaping (URL, String) -> Void,
        onSendGif: @escaping (InlineResult) -> Void, onSearchGifs: @escaping () -> Void,
        onSettings: @escaping () -> Void, onKeyboard: @escaping () -> Void
    ) {
        self.theme = theme
        self.stickerFlight = stickerFlight
        self.emojiOnly = emojiOnly
        self.chatStickers = chatStickers
        self.onSend = onSend
        self.onSendGif = onSendGif
        self.onSearchGifs = onSearchGifs
        self.onSettings = onSettings
        self.onKeyboard = onKeyboard
    }

    enum Part { case page(ComposerPanelTab), bar }

    private var current: ComposerPanelTab { emojiOnly ? .emoji : tab }

    var body: some View {
        Group {
            switch part {
            case .page(let page): content(page)
            case .bar: bottomBar
            }
        }
        // The panel's host reports no safe area, so the bar keeps the home indicator's room itself and the pages
        // scroll under it, like the keyboard they replace.
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.diguesTheme, theme)
        .tint(theme.accent)
    }

    @ViewBuilder private func content(_ page: ComposerPanelTab) -> some View {
        switch page {
        case .gifs: GifPage(onSend: onSendGif, onSearch: onSearchGifs)
        case .stickers: StickerPage(flight: stickerFlight, chatStickers: chatStickers, resetToken: resetToken, onSend: onSend)
        case .emoji: EmojiPage(resetToken: resetToken, onInsert: onInsert)
        }
    }

    private var bottomBar: some View {
        tabs
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                if current == .emoji { roundButton("globe", label: "Show keyboard", action: onKeyboard) }
            }
            .overlay(alignment: .trailing) {
                switch current {
                case .stickers: roundButton("gearshape", label: "Sticker settings", action: onSettings)
                case .emoji: roundButton("delete.left", label: "Delete", action: onDelete)
                case .gifs: EmptyView()
                }
            }
            .animation(.easeInOut(duration: 0.2), value: current)
            .padding(.horizontal, PanelMetrics.barInset)
            .padding(.bottom, PanelMetrics.homeIndicator)
            .background(alignment: .bottom) {
                let tint = PanelPalette(colorScheme).edgeTint
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: tint.opacity(0.3), location: 0.625),
                        .init(color: tint.opacity(0.3), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 80)
                .allowsHitTesting(false)
            }
    }

    @ViewBuilder private var tabs: some View {
        if !emojiOnly {
            let palette = PanelPalette(colorScheme)
            HStack(spacing: 0) {
                ForEach(ComposerPanelTab.allCases) { page in
                    Button {
                        withAnimation(.snappy(duration: 0.3)) { tab = page }
                        onTab(page)
                    } label: {
                        Text(page.title)
                            .font(DiguesTypography.panelTab)
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 9)
                            .frame(height: 34)
                            .background {
                                if page == current {
                                    Capsule().fill(palette.selectedTabFill)
                                        .matchedGeometryEffect(id: "selection", in: selection)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressDim)
                    .accessibilityAddTraits(page == current ? .isSelected : [])
                }
            }
            .padding(3)
            .diguesGlassPill()
        }
    }

    private func roundButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 23))
                .foregroundStyle(Color.primary)
                .frame(width: 40, height: 40)
                .diguesGlassCircle(interactive: true)
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(label)
        .transition(.opacity)
    }
}

private struct PanelPalette {
    let isDark: Bool
    init(_ scheme: ColorScheme) { isDark = scheme == .dark }

    var edgeTint: Color { isDark ? Color(white: 0.14) : .white }
    var selectedTabFill: Color { Color.black.opacity(isDark ? 0.5 : 0.075) }
    var selectionFill: Color {
        isDark
            ? Color(red: 0.5, green: 0.5, blue: 0.5, opacity: 0.25)
            : Color(red: 0.522, green: 0.557, blue: 0.6, opacity: 0.2)
    }
    var stripIconSelected: Color {
        isDark ? Color(white: 0.627) : Color(red: 0.302, green: 0.333, blue: 0.38)
    }
    var searchSecondary: Color {
        isDark ? Color(white: 0.502) : Color(red: 0.557, green: 0.557, blue: 0.576)
    }
    var headerText: Color {
        isDark ? Color(white: 0.553) : Color(red: 0.565, green: 0.6, blue: 0.635)
    }
}

@MainActor private enum PanelMetrics {
    /// The bar sits on the home indicator's safe area, and its side buttons this far from the edges.
    static var homeIndicator: CGFloat { UIApplication.shared.activeWindow?.safeAreaInsets.bottom ?? 0 }
    static let barInset: CGFloat = 34
}

/// Room under the last row for the tab bar floating over it.
@MainActor private var bottomBarClearance: CGFloat { 56 + PanelMetrics.homeIndicator }

/// The search row on top of each page: Search, then mood filters that narrow the page. Only GIFs search by text, in the
/// composer's `@gif` search; on the other pages Search clears the filter.
struct PanelSearchRow: View {
    @Binding var mood: EmojiCatalog.Mood?
    var onSearch: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = PanelPalette(colorScheme)
        ScrollView(.horizontal) {
            HStack(spacing: 11) {
                Button {
                    if let onSearch { onSearch() } else { withAnimation(.easeInOut(duration: 0.2)) { mood = nil } }
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                        .labelStyle(PanelSearchLabelStyle())
                        .padding(.trailing, 4)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                ForEach(EmojiCatalog.moods) { item in
                    let selected = mood == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { mood = selected ? nil : item }
                    } label: {
                        Image(systemName: item.symbol)
                            .font(.system(size: 18))
                            .foregroundStyle(selected ? palette.stripIconSelected : palette.searchSecondary)
                            .frame(width: 24, height: 36)
                            .background {
                                if selected { Circle().fill(palette.selectionFill).frame(width: 28, height: 28) }
                            }
                            .contentShape(Rectangle().inset(by: -5.5))
                    }
                    .accessibilityLabel(Text(item.name))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
        }
        .scrollIndicators(.hidden)
        .buttonStyle(.pressDim)
        .font(DiguesSystemFont.font(size: 17))
        .foregroundStyle(palette.searchSecondary)
        .background(Color.primary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct PanelSearchLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.frame(width: 24)
            configuration.title
        }
    }
}

/// A centred title over a page's section, with a clear button for Recently Used.
struct PanelSectionHeader: View {
    let title: Text
    var onClear: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let color = PanelPalette(colorScheme).headerText
        title
            .textCase(.uppercase)
            .font(DiguesTypography.panelSectionHeader)
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .overlay(alignment: .trailing) {
                if let onClear {
                    Button(action: onClear) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(color)
                            .frame(width: 40, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                    .accessibilityLabel("Clear Recently Used")
                }
            }
            .accessibilityAddTraits(.isHeader)
    }
}

/// Recently used stickers, each pack in Settings' order, then the stickers seen in chats, five a row. A tap sends; a
/// long press previews with Send, and Remove for kept ones.
struct StickerPage: View {
    var flight: StickerFlight?
    var addingToPhoto = false
    let chatStickers: [String]
    var resetToken = 0
    let onSend: (URL, String) -> Void
    private let library = StickerLibrary.shared
    @State private var mood: EmojiCatalog.Mood?
    @State private var peek = StickerPeek()
    @Environment(\.self) private var environment

    private static let recentID = "recent"
    private static let chatsID = "chats"
    private static func packID(_ name: String) -> String { "pack:" + name }

    var body: some View {
        let stripItems = buildStripItems()
        let sections = buildSections()
        let emptyMessage: String? =
            (library.packs.isEmpty && chatStickers.isEmpty && mood == nil)
            ? String(localized: "To keep a sticker, touch and hold it in a chat and choose Add to Stickers.")
            : nil
        PanelPageRepresentable(
            mode: .stickers(columns: 5, horizontalInset: 6),
            stripItems: stripItems,
            sections: sections,
            hasMoodFilter: mood != nil,
            bottomInset: bottomBarClearance,
            emptyMessage: emptyMessage,
            resetToken: resetToken,
            searchView: AnyView(PanelSearchRow(mood: $mood)),
            onTapSticker: { cell, path, sticker in
                if !addingToPhoto, let window = cell.window {
                    flight?.launch(
                        path: path,
                        frame: cell.mediaFrame(in: window),
                        sourceView: cell,
                        snapshot: cell.makeFlightSnapshot(),
                        lottieElapsed: cell.currentLottieElapsed)
                }
                if let sticker {
                    send(sticker)
                } else {
                    let file = URL(fileURLWithPath: path)
                    onSend(file, file.lastPathComponent)
                }
            },
            onTapEmoji: { _ in },
            onClearSection: { id in
                if id == Self.recentID { library.clearRecent() }
            },
            onClearMood: { mood = nil },
            onLongPressSticker: { cell, path, sticker, state in
                switch state {
                case .began:
                    guard let window = cell.window else { return }
                    let source = cell.mediaFrame(in: window)
                    let primaryAction = StickerPeek.Action(
                        id: "primary",
                        title: addingToPhoto ? String(localized: "Add") : String(localized: "Send"),
                        systemImage: addingToPhoto ? "plus" : "paperplane",
                        run: {
                            if !addingToPhoto, let window = cell.window {
                                flight?.launch(
                                    path: path,
                                    frame: cell.mediaFrame(in: window),
                                    sourceView: cell,
                                    snapshot: cell.makeFlightSnapshot(),
                                    lottieElapsed: cell.currentLottieElapsed)
                            }
                            send(sticker)
                        }
                    )
                    let removeAction = StickerPeek.Action(
                        id: "remove",
                        title: String(localized: "Remove from Stickers"),
                        systemImage: "trash",
                        isDestructive: true,
                        run: { Task { await StickerLibrary.shared.remove(sticker) } }
                    )
                    let peekSticker = StickerPeek.Sticker(
                        id: "grid:\(sticker.id)",
                        emoji: sticker.emoji,
                        view: AnyView(StickerThumbnail(path: path)),
                        send: { send(sticker) },
                        actions: [primaryAction, removeAction]
                    )
                    peek.beginLongPress(peekSticker, source: source, environment: environment)
                case .ended, .cancelled, .failed:
                    peek.endLongPress()
                default:
                    break
                }
            }
        )
        .onAppear { library.applyStoredOrder() }
        .onDisappear { peek.close() }
    }

    private func buildStripItems() -> [PanelSectionStripView.Item] {
        var items: [PanelSectionStripView.Item] = []
        if !library.recentStickers.isEmpty {
            items.append(
                PanelSectionStripView.Item(
                    id: Self.recentID, content: .symbol("clock"), isRound: true,
                    accessibilityLabel: String(localized: "Recently Used")))
        }
        for pack in library.packs {
            items.append(
                PanelSectionStripView.Item(
                    id: Self.packID(pack.name),
                    content: .sticker(path: pack.stickers.first.map(library.path)),
                    isRound: false,
                    accessibilityLabel: pack.name))
        }
        if !chatStickers.isEmpty {
            items.append(
                PanelSectionStripView.Item(
                    id: Self.chatsID, content: .symbol("bubble.left.and.bubble.right"), isRound: true,
                    accessibilityLabel: String(localized: "From Chats")))
        }
        return items
    }

    private func buildSections() -> [PanelPageContainerView.Section] {
        if let mood {
            let matches = library.packs.flatMap(\.stickers).filter { EmojiCatalog.matches($0.emoji, mood) }
            guard !matches.isEmpty else { return [] }
            return [
                PanelPageContainerView.Section(
                    id: "mood:\(mood.id)", title: nil, hasClearButton: false,
                    items: matches.map {
                        .sticker(key: $0.id, path: library.path($0), sticker: $0, emoji: $0.emoji)
                    })
            ]
        }
        var sections: [PanelPageContainerView.Section] = []
        let recent = library.recentStickers
        if !recent.isEmpty {
            sections.append(
                PanelPageContainerView.Section(
                    id: Self.recentID, title: String(localized: "Recently Used"), hasClearButton: true,
                    items: recent.map {
                        .sticker(key: "recent:\($0.id)", path: library.path($0), sticker: $0, emoji: $0.emoji)
                    }))
        }
        for pack in library.packs {
            sections.append(
                PanelPageContainerView.Section(
                    id: Self.packID(pack.name), title: pack.name, hasClearButton: false,
                    items: pack.stickers.map {
                        .sticker(key: $0.id, path: library.path($0), sticker: $0, emoji: $0.emoji)
                    }))
        }
        if !chatStickers.isEmpty {
            sections.append(
                PanelPageContainerView.Section(
                    id: Self.chatsID, title: String(localized: "From Chats"), hasClearButton: false,
                    items: chatStickers.map {
                        .sticker(key: "chat:\($0)", path: $0, sticker: nil, emoji: "")
                    }))
        }
        return sections
    }

    private func send(_ sticker: Sticker) {
        if !addingToPhoto {
            library.noteSent(sticker)
        }
        // The library name carries the pack, so a receiver without it can add the sticker to a pack of that name.
        onSend(URL(fileURLWithPath: library.path(sticker)), sticker.fileName)
    }
}

/// Recently used emoji, then Unicode's categories, eight a row; a tap types the emoji at the caret.
struct EmojiPage: View {
    var resetToken = 0
    let onInsert: (String) -> Void
    @State private var recent = EmojiCatalog.recent()
    @State private var mood: EmojiCatalog.Mood?

    private static let recentID = "recent"

    var body: some View {
        let stripItems = buildStripItems()
        let sections = buildSections()
        PanelPageRepresentable(
            mode: .emoji(columns: 8, horizontalInset: 4, rowHeight: 46),
            stripItems: stripItems,
            sections: sections,
            hasMoodFilter: mood != nil,
            bottomInset: bottomBarClearance,
            emptyMessage: nil,
            resetToken: resetToken,
            searchView: AnyView(PanelSearchRow(mood: $mood)),
            onTapSticker: { _, _, _ in },
            onTapEmoji: { item in
                EmojiCatalog.noteUsed(item)
                onInsert(item)
            },
            onClearSection: { id in
                if id == Self.recentID {
                    EmojiCatalog.clearRecent()
                    recent = []
                }
            },
            onClearMood: { mood = nil },
            onLongPressSticker: { _, _, _, _ in }
        )
        // Read when the panel opens, so a tap never reshuffles the grid under the finger.
        .onAppear { recent = EmojiCatalog.recent() }
    }

    private func buildStripItems() -> [PanelSectionStripView.Item] {
        var items: [PanelSectionStripView.Item] = []
        if !recent.isEmpty {
            items.append(
                PanelSectionStripView.Item(
                    id: Self.recentID, content: .symbol("clock"), isRound: true,
                    accessibilityLabel: String(localized: "Recently Used")))
        }
        for category in EmojiCatalog.categories {
            items.append(
                PanelSectionStripView.Item(
                    id: category.id, content: .symbol(category.symbol), isRound: true,
                    accessibilityLabel: String(localized: category.title)))
        }
        return items
    }

    private func buildSections() -> [PanelPageContainerView.Section] {
        if let mood {
            let matches = EmojiCatalog.categories.flatMap(\.emoji).filter { EmojiCatalog.matches($0, mood) }
            guard !matches.isEmpty else { return [] }
            return [
                PanelPageContainerView.Section(
                    id: "mood:\(mood.id)", title: nil, hasClearButton: false,
                    items: matches.map { .emoji($0) })
            ]
        }
        var sections: [PanelPageContainerView.Section] = []
        if !recent.isEmpty {
            sections.append(
                PanelPageContainerView.Section(
                    id: Self.recentID, title: String(localized: "Recently Used"), hasClearButton: true,
                    items: recent.map { .emoji($0) }))
        }
        for category in EmojiCatalog.categories {
            sections.append(
                PanelPageContainerView.Section(
                    id: category.id, title: String(localized: category.title), hasClearButton: false,
                    items: category.emoji.map { .emoji($0) }))
        }
        return sections
    }
}

private struct PanelPageRepresentable: UIViewRepresentable {
    let mode: PanelPageContainerView.Mode
    let stripItems: [PanelSectionStripView.Item]
    let sections: [PanelPageContainerView.Section]
    let hasMoodFilter: Bool
    let bottomInset: CGFloat
    let emptyMessage: String?
    let resetToken: Int
    let searchView: AnyView
    let onTapSticker: (StickerGridCellView, String, Sticker?) -> Void
    let onTapEmoji: (String) -> Void
    let onClearSection: (String) -> Void
    let onClearMood: () -> Void
    let onLongPressSticker: (StickerGridCellView, String, Sticker, UIGestureRecognizer.State) -> Void

    final class Coordinator {
        var lastResetToken = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PanelPageContainerView {
        context.coordinator.lastResetToken = resetToken
        let view = PanelPageContainerView()
        apply(to: view)
        return view
    }

    func updateUIView(_ view: PanelPageContainerView, context: Context) {
        apply(to: view)
        if context.coordinator.lastResetToken != resetToken {
            context.coordinator.lastResetToken = resetToken
            view.resetToTop()
        }
    }

    private func apply(to view: PanelPageContainerView) {
        view.onTapSticker = onTapSticker
        view.onTapEmoji = onTapEmoji
        view.onClearSection = onClearSection
        view.onClearMood = onClearMood
        view.onLongPressSticker = onLongPressSticker
        view.update(
            mode: mode, stripItems: stripItems, sections: sections, hasMoodFilter: hasMoodFilter,
            bottomInset: bottomInset, emptyMessage: emptyMessage, searchView: searchView)
    }
}

/// Trending GIFs, or GIFs for the picked mood, three a row; a tap sends. Search opens the composer's `@gif` search.
private struct GifPage: View {
    let onSend: (InlineResult) -> Void
    let onSearch: () -> Void
    @State private var mood: EmojiCatalog.Mood?
    @State private var results: [InlineResult] = []
    @State private var loaded: InlineQuery?
    @State private var next: Int?
    @State private var failed = false
    @State private var loadingMore: Task<Void, Never>?

    private var query: InlineQuery { InlineQuery(kind: .gif, query: mood?.gifQuery ?? "") }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                PanelSearchRow(mood: $mood, onSearch: onSearch)
                if InlineSearch.provider(for: .gif) == nil || (failed && results.isEmpty) {
                    Text(failed ? String(localized: "GIFs couldn't load.") : InlineSearch.placeholder(for: .gif))
                        .font(DiguesTypography.listSectionFooter)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(32)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(results) { result in
                        Button {
                            onSend(result)
                        } label: {
                            // The square takes the column's width; the cell fills it whatever its preview's size.
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay { InlineResultCell(result: result, animated: true, fills: true) }
                        }
                        .buttonStyle(.pressDim)
                        .accessibilityLabel("GIF")
                        .onAppear { if result.id == results.last?.id { loadMore() } }
                    }
                }
            }
            .padding(.bottom, bottomBarClearance)
        }
        .scrollIndicators(.hidden)
        .task(id: mood) { await load() }
    }

    /// The first page for the current mood; kept while the panel closes and opens again.
    private func load() async {
        let query = query
        guard loaded != query else { return }
        loadingMore?.cancel()
        do {
            let page = try await InlineSearch.search(query, page: InlineSearch.firstPage(for: .gif))
            guard !Task.isCancelled, query == self.query else { return }
            results = InlineResultsStrip.unique(page.results)
            next = page.next
            loaded = query
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func loadMore() {
        guard loadingMore == nil, let next, let loaded else { return }
        loadingMore = Task {
            defer { loadingMore = nil }
            guard let page = try? await InlineSearch.search(loaded, page: next), !Task.isCancelled, loaded == self.loaded
            else { return }
            results = InlineResultsStrip.unique(results + page.results)
            self.next = page.next
        }
    }
}

/// A single window-level stand-in carries a sent sticker from the panel to its slot while the real row stays hidden.
@MainActor final class StickerFlight {
    private struct Origin {
        let frame: CGRect
        let path: String
        weak var sourceView: StickerGridCellView?
        let snapshot: UIView?
        let lottieElapsed: CFTimeInterval?
        let isHeldInWindow: Bool
        var expiryTask: Task<Void, Never>?
        let id = UUID()
        let at = ContinuousClock.now
    }
    private struct Flight {
        let copy: UIView
        let snapshot: UIView?
        let id: String
        let key: String
        let generation: Int
        var row: HistoryMessageCell
    }
    private static let hiddenKey = "sticker.hidden"
    private static let pillFadeDuration: TimeInterval = 0.15
    private var origins: [Origin] = []
    private var flights: [Flight] = []
    private var generation = 0

    func latestLaunch(for path: String) -> UUID? {
        origins.last(where: { $0.path == path })?.id
    }

    func cancel(_ id: UUID) {
        let removed = origins.filter { $0.id == id }
        origins.removeAll { $0.id == id }
        for origin in removed { releaseHeldOrigin(origin) }
    }

    func configure(_ cell: HistoryMessageCell, id: String) {
        // Bridge caches before the cell builds its SwiftUI sticker content so the first layout pass already has the
        // exact aspect ratio and warm Lottie poster instead of a 184x184 fallback or skeleton.
        if let message = cell.message, message.isOutgoing, BubbleContentKind(message) == .sticker,
            let file = message.file, let name = message.fileName,
            let origin = origins.first(where: { URL(fileURLWithPath: $0.path).lastPathComponent == name })
        {
            bridgeCache(isLottie: message.isLottieSticker, from: origin.path, to: file)
        }
        var owns = false
        var detached: [HistoryMessageCell] = []
        for index in flights.indices where flights[index].id == id {
            let previous = flights[index].row
            if previous !== cell { detached.append(previous) }
            flights[index].row = cell
            owns = true
        }
        for previous in detached where !flights.contains(where: { $0.row === previous }) {
            previous.layer.removeAnimation(forKey: Self.hiddenKey)
            setMetaHidden(false, on: previous, animated: false)
        }
        if owns {
            hide(cell)
        } else {
            cell.layer.removeAnimation(forKey: Self.hiddenKey)
            setMetaHidden(false, on: cell, animated: false)
        }
    }

    func glide(by shift: CGFloat, remaining: CFTimeInterval) {
        let key = "glide.\(CACurrentMediaTime())"
        for flight in flights {
            flight.copy.center.y -= shift
            flight.copy.layer.add(
                DiguesHistoryMotion.curve(
                    keyPath: "position.y", from: shift, duration: remaining,
                    timing: DiguesHistoryMotion.sendVertical), forKey: key)
            if let snap = flight.snapshot {
                snap.center.y -= shift
                snap.layer.add(
                    DiguesHistoryMotion.curve(
                        keyPath: "position.y", from: shift, duration: remaining,
                        timing: DiguesHistoryMotion.sendVertical), forKey: key)
            }
        }
    }

    func reset() {
        let staleOrigins = origins
        origins.removeAll()
        for origin in staleOrigins { releaseHeldOrigin(origin) }
        let active = flights
        flights.removeAll()
        for flight in active {
            flight.snapshot?.layer.removeAllAnimations()
            flight.snapshot?.removeFromSuperview()
            flight.copy.layer.removeAllAnimations()
            flight.copy.removeFromSuperview()
            flight.row.layer.removeAnimation(forKey: Self.hiddenKey)
            setMetaHidden(false, on: flight.row, animated: false)
        }
    }

    func launch(
        path: String, frame: CGRect, sourceView: StickerGridCellView? = nil, snapshot: UIView? = nil,
        lottieElapsed: CFTimeInterval? = nil, holdInWindow: UIWindow? = nil
    ) {
        guard !frame.isEmpty else { return }
        pruneExpiredOrigins()
        let shouldHold =
            holdInWindow != nil && snapshot != nil
            && !UIAccessibility.isReduceMotionEnabled && PowerSaving.shared.allows(.interfaceEffects)
        var origin = Origin(
            frame: frame, path: path, sourceView: sourceView, snapshot: snapshot, lottieElapsed: lottieElapsed,
            isHeldInWindow: shouldHold)
        if shouldHold, let window = holdInWindow, let snap = snapshot {
            snap.frame = frame
            snap.isUserInteractionEnabled = false
            window.addSubview(snap)
            sourceView?.mediaContainer.isHidden = true
            let originId = origin.id
            origin.expiryTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.cancel(originId)
            }
        }
        origins.append(origin)
    }

    func takeOrigin(named name: String) -> (frame: CGRect, path: String)? {
        guard let origin = takeFullOrigin(named: name) else { return nil }
        releaseHeldOrigin(origin)
        return (origin.frame, origin.path)
    }

    private func pruneExpiredOrigins() {
        let now = ContinuousClock.now
        let expired = origins.filter { now - $0.at >= .seconds(2) }
        guard !expired.isEmpty else { return }
        origins.removeAll { now - $0.at >= .seconds(2) }
        for origin in expired { releaseHeldOrigin(origin) }
    }

    private func releaseHeldOrigin(_ origin: Origin) {
        origin.expiryTask?.cancel()
        if origin.isHeldInWindow {
            origin.snapshot?.removeFromSuperview()
            origin.sourceView?.mediaContainer.isHidden = false
        }
    }

    private func takeFullOrigin(named name: String) -> Origin? {
        pruneExpiredOrigins()
        guard let index = origins.firstIndex(where: { URL(fileURLWithPath: $0.path).lastPathComponent == name }) else {
            return nil
        }
        let origin = origins.remove(at: index)
        origin.expiryTask?.cancel()
        return origin
    }

    func fly(cell: HistoryMessageCell, frame: CGRect?) -> Bool {
        let bounds = cell.contentView.bounds
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects),
            let id = cell.item?.id, let window = cell.window, let message = cell.message, message.isOutgoing,
            BubbleContentKind(message) == .sticker, let name = message.fileName,
            let origin = takeFullOrigin(named: name)
        else { return false }

        if let file = message.file {
            bridgeCache(isLottie: message.isLottieSticker, from: origin.path, to: file)
        }

        let expectedSize = Self.expectedStickerSize(for: message, originPath: origin.path)
        let resolvedFrame: CGRect? = {
            if let frame, !frame.isEmpty, bounds.insetBy(dx: -1, dy: -1).contains(frame),
                abs(frame.width - expectedSize.width) <= 2, abs(frame.height - expectedSize.height) <= 2
            {
                return frame
            }
            return Self.fallbackStickerFrame(for: cell, expectedSize: expectedSize)
        }()

        guard let resolvedFrame, !resolvedFrame.isEmpty, bounds.insetBy(dx: -1, dy: -1).contains(resolvedFrame) else {
            releaseHeldOrigin(origin)
            return false
        }

        let liveOriginFrame: CGRect = {
            if !origin.isHeldInWindow, let sourceView = origin.sourceView, sourceView.window === window {
                let live = sourceView.mediaFrame(in: window)
                if !live.isEmpty { return live }
            }
            return origin.frame
        }()

        let target = cell.contentView.convert(resolvedFrame, to: window)
        let key = message.file ?? origin.path
        guard target.width > 0, target.height > 0,
            let copy = makeStandIn(
                isLottie: message.isLottieSticker, file: message.file, originPath: origin.path,
                startingElapsed: origin.lottieElapsed, frame: target)
        else {
            releaseHeldOrigin(origin)
            return false
        }
        if message.isLottieSticker, let snapContents = origin.snapshot?.layer.contents {
            copy.layer.contents = snapContents
        }

        let scale = min(liveOriginFrame.width / target.width, liveOriginFrame.height / target.height)
        let duration = DiguesHistoryMotion.sendDuration
        let horizontal = DiguesHistoryMotion.sendHorizontal
        let vertical = DiguesHistoryMotion.sendVertical
        let dx = liveOriginFrame.midX - target.midX
        let dy = liveOriginFrame.midY - target.midY

        hide(cell)
        if !origin.isHeldInWindow {
            origin.sourceView?.playPopBack()
        }
        copy.isUserInteractionEnabled = false

        var snapshotOverlay: UIView?
        if let snap = origin.snapshot {
            if snap.superview === window {
                window.insertSubview(copy, belowSubview: snap)
            } else {
                window.addSubview(copy)
                window.addSubview(snap)
            }
            snap.bounds = CGRect(origin: .zero, size: liveOriginFrame.size)
            snap.center = CGPoint(x: target.midX, y: target.midY)
            snap.isUserInteractionEnabled = false
            snapshotOverlay = snap
        } else {
            window.addSubview(copy)
        }

        generation += 1
        let flightGeneration = generation

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak copy] in
            guard let self, let copy else { return }
            self.land(id: id, copy: copy, generation: flightGeneration)
        }

        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = scale
        zoom.toValue = 1
        zoom.duration = duration
        zoom.timingFunction = horizontal
        zoom.fillMode = .both
        zoom.isRemovedOnCompletion = false
        copy.layer.add(zoom, forKey: "scale")

        let moveX = DiguesHistoryMotion.curve(keyPath: "position.x", from: dx, duration: duration, timing: horizontal)
        moveX.fillMode = .both
        moveX.isRemovedOnCompletion = false
        copy.layer.add(moveX, forKey: "x")

        let moveY = DiguesHistoryMotion.curve(keyPath: "position.y", from: dy, duration: duration, timing: vertical)
        moveY.fillMode = .both
        moveY.isRemovedOnCompletion = false
        copy.layer.add(moveY, forKey: "y")

        if let snap = snapshotOverlay {
            let inverseScale = scale > 0 ? 1 / scale : 1
            let snapFadeDuration: CFTimeInterval = message.isLottieSticker ? 0.08 : 0.06
            let targetFadeDuration: CFTimeInterval = message.isLottieSticker ? 0.05 : 0.03

            let snapScale = CABasicAnimation(keyPath: "transform.scale")
            snapScale.fromValue = 1
            snapScale.toValue = inverseScale
            snapScale.duration = duration
            snapScale.timingFunction = horizontal
            snapScale.fillMode = .both
            snapScale.isRemovedOnCompletion = false
            snap.layer.add(snapScale, forKey: "scale")

            let snapX = DiguesHistoryMotion.curve(keyPath: "position.x", from: dx, duration: duration, timing: horizontal)
            snapX.fillMode = .both
            snapX.isRemovedOnCompletion = false
            snap.layer.add(snapX, forKey: "x")

            let snapY = DiguesHistoryMotion.curve(keyPath: "position.y", from: dy, duration: duration, timing: vertical)
            snapY.fillMode = .both
            snapY.isRemovedOnCompletion = false
            snap.layer.add(snapY, forKey: "y")

            let snapFade = CABasicAnimation(keyPath: "opacity")
            snapFade.fromValue = 1
            snapFade.toValue = 0
            snapFade.duration = snapFadeDuration
            snapFade.fillMode = .both
            snapFade.isRemovedOnCompletion = false
            snap.layer.add(snapFade, forKey: "alpha")

            // Keep an already-painted stand-in opaque underneath so crossfading the snapshot never dips translucent.
            if copy.layer.contents == nil && !(copy is UIImageView) {
                let targetFade = CABasicAnimation(keyPath: "opacity")
                targetFade.fromValue = 0
                targetFade.toValue = 1
                targetFade.duration = targetFadeDuration
                targetFade.fillMode = .both
                targetFade.isRemovedOnCompletion = false
                copy.layer.add(targetFade, forKey: "alpha")
            }
        }

        CATransaction.commit()

        flights.append(Flight(copy: copy, snapshot: snapshotOverlay, id: id, key: key, generation: flightGeneration, row: cell))
        return true
    }

    private func bridgeCache(isLottie: Bool, from sourcePath: String, to destinationPath: String) {
        if isLottie {
            LottieSticker.alias(from: sourcePath, to: destinationPath)
            LottieSticker.aliasPoster(from: sourcePath, to: destinationPath)
        } else {
            BubbleImageCache.alias(from: sourcePath, to: destinationPath)
        }
    }

    private static func expectedStickerSize(for message: ChatMessage, originPath: String) -> CGSize {
        let dims: CGSize = {
            if message.dimensionsWidth > 0, message.dimensionsHeight > 0 {
                return CGSize(width: message.dimensionsWidth, height: message.dimensionsHeight)
            }
            if !message.isLottieSticker {
                if let file = message.file, let pixels = BubbleImageCache.pixelSize(file) { return pixels }
                if let pixels = BubbleImageCache.pixelSize(originPath) { return pixels }
                if let size = (message.file.flatMap(BubbleImageCache.cached) ?? BubbleImageCache.cached(originPath))?.image.size {
                    return size
                }
            }
            return .zero
        }()
        return MediaSizing.stickerSize(for: dims)
    }

    /// Deterministic outgoing sticker rect inside `cell.contentView` when `HistoryBubbleMarker` has not committed its
    /// SwiftUI layout yet (e.g. a newly hosted `UIViewRepresentable` reporting a 20×20 placeholder frame).
    static func fallbackStickerFrame(for cell: HistoryMessageCell, expectedSize: CGSize) -> CGRect? {
        guard case let .message(message, _, _, _, groupColumn, _, _, burstPosition, _)? = cell.item,
            message.isOutgoing
        else { return nil }
        let bounds = cell.contentView.bounds
        guard bounds.width >= expectedSize.width, bounds.height >= expectedSize.height else { return nil }
        let horizontalInset: CGFloat = groupColumn ? 12 : 16
        let failedColumn: CGFloat = message.isFailed ? 29 : 0
        let topInset: CGFloat =
            (burstPosition == .first || burstPosition == .standalone ? 5 : 0) + DiguesMetrics.Bubble.backgroundInset
        let isRTL = cell.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let x =
            isRTL
            ? horizontalInset + failedColumn
            : bounds.width - horizontalInset - failedColumn - expectedSize.width
        return CGRect(x: x, y: topInset, width: expectedSize.width, height: expectedSize.height)
    }

    private func makeStandIn(
        isLottie: Bool, file: String?, originPath: String, startingElapsed: CFTimeInterval?, frame: CGRect
    ) -> UIView? {
        if isLottie {
            let key = file ?? originPath
            if let animation = file.flatMap(LottieSticker.cached) ?? LottieSticker.cached(originPath) {
                let player = LottieFramesPlayer(frame: frame)
                let playback: LottieFramesPlayer.Playback = PowerSaving.shared.allows(.stickerAnimations) ? .loop : .once
                player.show(animation, key: key, playback: playback, tier: .chat, startingElapsed: startingElapsed)
                if player.layer.contents == nil, let poster = LottieSticker.poster(originPath)?.cgImage {
                    player.layer.contents = poster
                }
                return player
            }
            if let image = LottieSticker.poster(originPath) {
                let view = UIImageView(image: image)
                view.contentMode = .scaleAspectFit
                view.frame = frame
                return view
            }
            return nil
        }
        guard let image = (file.flatMap(BubbleImageCache.cached) ?? BubbleImageCache.cached(originPath))?.image else {
            return nil
        }
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.frame = frame
        return view
    }

    /// A held animation, not alpha: layout passes and reconfigures set the cell's alpha back mid-flight.
    private func hide(_ cell: HistoryMessageCell) {
        setMetaHidden(true, on: cell, animated: false)
        let hidden = CABasicAnimation(keyPath: "opacity")
        hidden.fromValue = 0
        hidden.toValue = 0
        hidden.duration = DiguesHistoryMotion.sendDuration + 1
        cell.layer.add(hidden, forKey: Self.hiddenKey)
    }

    private func land(id: String, copy: UIView, generation: Int) {
        guard let index = flights.firstIndex(where: { $0.id == id && $0.copy === copy && $0.generation == generation }) else {
            return
        }
        let flight = flights.remove(at: index)
        if let player = flight.copy as? LottieFramesPlayer {
            LottieFramesPlayer.recordHandoff(from: player, for: flight.key)
            adoptStandIn(player, in: flight.row.contentView)
            player.stop()
        }
        flight.snapshot?.layer.removeAllAnimations()
        flight.snapshot?.removeFromSuperview()
        flight.copy.layer.removeAllAnimations()
        flight.copy.removeFromSuperview()
        if !flights.contains(where: { $0.row === flight.row }) {
            flight.row.layer.removeAnimation(forKey: Self.hiddenKey)
            setMetaHidden(false, on: flight.row, animated: true)
        }
    }

    private func adoptStandIn(_ standIn: LottieFramesPlayer, in view: UIView) {
        (view as? LottieFramesPlayer)?.adopt(standIn)
        for child in view.subviews {
            adoptStandIn(standIn, in: child)
        }
    }

    private func setMetaHidden(_ hidden: Bool, on cell: HistoryMessageCell, animated: Bool) {
        guard cell.entrance.metaHidden != hidden else { return }
        if animated {
            withAnimation(.easeOut(duration: Self.pillFadeDuration)) { cell.entrance.metaHidden = hidden }
        } else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { cell.entrance.metaHidden = hidden }
        }
    }
}

/// A sticker's first frame, fitted; warm entries show in the first frame.
struct StickerThumbnail: View {
    let path: String?
    var motion = LottieStickerView.Motion.grid
    @State private var entry: BubbleImageCache.Entry?

    init(path: String?, motion: LottieStickerView.Motion = .grid) {
        self.path = path
        self.motion = motion
        _entry = State(initialValue: path.flatMap(BubbleImageCache.cached))
    }

    var body: some View {
        ZStack {
            if let path, path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") {
                LottieStickerView(path: path, motion: motion)
            } else if let image = BubbleImageCache.entry(entry, for: path)?.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if path != nil {
                StickerSkeletonView()
                    .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .task(id: path) {
            guard let path, entry?.file != path, !path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") else {
                return
            }
            let loaded = await BubbleImageCache.load(path, isVideo: false)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.2)) { entry = loaded }
            }
        }
    }
}

/// The composer's sticker icon: a smiling sticker with its corner peeled, drawn on a 24pt grid.
struct StickerGlyph: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        var outline = Path()
        outline.move(to: CGPoint(x: 8, y: 3))
        outline.addLine(to: CGPoint(x: 16, y: 3))
        outline.addQuadCurve(to: CGPoint(x: 21, y: 8), control: CGPoint(x: 21, y: 3))
        outline.addLine(to: CGPoint(x: 21, y: 13))
        outline.addQuadCurve(to: CGPoint(x: 13, y: 21), control: CGPoint(x: 19, y: 19))
        outline.addLine(to: CGPoint(x: 8, y: 21))
        outline.addQuadCurve(to: CGPoint(x: 3, y: 16), control: CGPoint(x: 3, y: 21))
        outline.addLine(to: CGPoint(x: 3, y: 8))
        outline.addQuadCurve(to: CGPoint(x: 8, y: 3), control: CGPoint(x: 3, y: 3))
        outline.closeSubpath()
        // The fold, and the smile.
        outline.move(to: CGPoint(x: 21, y: 13))
        outline.addLine(to: CGPoint(x: 17, y: 13))
        outline.addQuadCurve(to: CGPoint(x: 13, y: 17), control: CGPoint(x: 13, y: 13))
        outline.addLine(to: CGPoint(x: 13, y: 21))
        outline.move(to: CGPoint(x: 8, y: 13.5))
        outline.addQuadCurve(to: CGPoint(x: 11.5, y: 15.6), control: CGPoint(x: 9.5, y: 15.6))
        var glyph = outline.strokedPath(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        glyph.addEllipse(in: CGRect(x: 8.1, y: 8.1, width: 2.4, height: 2.4))
        glyph.addEllipse(in: CGRect(x: 13.5, y: 8.1, width: 2.4, height: 2.4))
        let scale = min(rect.width, rect.height) / 24
        return glyph.applying(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: rect.minX / scale, y: rect.minY / scale))
    }
}
