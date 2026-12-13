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
        case .stickers: StickerPage(flight: stickerFlight, chatStickers: chatStickers, onSend: onSend)
        case .emoji: EmojiPage(onInsert: onInsert)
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
    var stripIcon: Color {
        isDark ? Color(white: 0.573) : Color(red: 0.522, green: 0.557, blue: 0.6)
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
        .font(.system(size: 17))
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

/// The icons over a page: one per section, the visible one highlighted; a tap scrolls to it.
struct PanelSectionStrip<Icon: View>: View {
    let ids: [String]
    let selected: String?
    var roundSelection: (String) -> Bool = { _ in false }
    let onSelect: (String) -> Void
    @ViewBuilder let icon: (String) -> Icon
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let selectionFill = PanelPalette(colorScheme).selectionFill
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(ids, id: \.self) { id in
                        let isSelected = id == selected
                        let isRound = roundSelection(id)
                        Button {
                            onSelect(id)
                        } label: {
                            icon(id)
                                .frame(width: 26, height: 26)
                                .frame(width: 28, height: 28)
                                .background {
                                    if isSelected {
                                        if isRound {
                                            Circle().fill(selectionFill)
                                        } else {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selectionFill)
                                        }
                                    }
                                }
                                .contentShape(Rectangle().inset(by: -4))
                        }
                        .buttonStyle(.pressDim)
                        .id(id)
                    }
                }
                .frame(height: 28)
                .padding(.horizontal, 12)
                .padding(.top, 11)
            }
            .scrollIndicators(.hidden)
            .frame(height: 48, alignment: .top)
            .onChange(of: selected) { _, next in
                guard let next else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(next, anchor: .center)
                }
            }
        }
    }
}

/// Recently used stickers, each pack in Settings' order, then the stickers seen in chats, five a row. A tap sends; a
/// long press previews with Send, and Remove for kept ones.
struct StickerPage: View {
    var flight: StickerFlight?
    var addingToPhoto = false
    let chatStickers: [String]
    let onSend: (URL, String) -> Void
    private let library = StickerLibrary.shared
    @State private var section: String?
    @State private var mood: EmojiCatalog.Mood?
    @State private var openings = 0
    @State private var peek = StickerPeek()
    @Environment(\.colorScheme) private var colorScheme

    private static let recentID = "recent"
    private static let chatsID = "chats"
    private static func packID(_ name: String) -> String { "pack:" + name }

    private var ids: [String] {
        (library.recentStickers.isEmpty ? [] : [Self.recentID]) + library.packs.map { Self.packID($0.name) }
            + (chatStickers.isEmpty ? [] : [Self.chatsID])
    }

    var body: some View {
        let palette = PanelPalette(colorScheme)
        let activeID = section ?? ids.first
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !ids.isEmpty {
                    PanelSectionStrip(
                        ids: ids, selected: activeID, roundSelection: { $0 == Self.recentID || $0 == Self.chatsID }
                    ) { id in
                        select(id, proxy: proxy)
                    } icon: { id in
                        if id == Self.recentID || id == Self.chatsID {
                            Image(systemName: id == Self.recentID ? "clock" : "bubble.left.and.bubble.right")
                                .font(.system(size: 20))
                                .foregroundStyle(id == activeID ? palette.stripIconSelected : palette.stripIcon)
                                .accessibilityLabel(id == Self.recentID ? Text("Recently Used") : Text("From Chats"))
                        } else {
                            let pack = library.packs.first { Self.packID($0.name) == id }
                            StickerThumbnail(path: pack?.stickers.first.map(library.path), motion: .strip)
                                .accessibilityLabel(pack?.name ?? "")
                        }
                    }
                }
                GeometryReader { geometry in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            PanelSearchRow(mood: $mood)
                            if let mood {
                                let matches = library.packs.flatMap(\.stickers).filter { EmojiCatalog.matches($0.emoji, mood) }
                                grid(matches, width: geometry.size.width)
                            } else {
                                // Explicit ids and exact grid heights let ScrollViewReader jump cleanly past unbuilt packs.
                                ForEach(ids, id: \.self) { id in
                                    section(id, width: geometry.size.width)
                                        .id(id)
                                }
                            }
                            if library.packs.isEmpty, chatStickers.isEmpty {
                                Text("To keep a sticker, touch and hold it in a chat and choose Add to Stickers.")
                                    .font(DiguesTypography.listSectionFooter)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(32)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.bottom, bottomBarClearance)
                    }
                    .scrollPosition(id: $section, anchor: .top)
                    .scrollIndicators(.hidden)
                    // The composer reuses one panel, so a new ScrollView per opening starts it at the top every time.
                    .id(openings)
                }
            }
        }
        .onAppear { library.applyStoredOrder() }
        .onDisappear {
            peek.close()
            section = nil
            openings += 1
        }
    }

    private func section(_ id: String, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            if id == Self.recentID {
                PanelSectionHeader(title: Text("Recently Used")) { library.clearRecent() }
                grid(library.recentStickers, width: width)
            } else if id == Self.chatsID {
                PanelSectionHeader(title: Text("From Chats"))
                chatGrid(width: width)
            } else if let pack = library.packs.first(where: { Self.packID($0.name) == id }) {
                PanelSectionHeader(title: Text(verbatim: pack.name))
                grid(pack.stickers, width: width)
            }
        }
    }

    private func select(_ id: String, proxy: ScrollViewProxy) {
        let hadMood = mood != nil
        mood = nil
        if hadMood {
            Task { @MainActor in
                withAnimation(.easeInOut(duration: 0.25)) {
                    section = id
                    proxy.scrollTo(id, anchor: .top)
                }
            }
        } else {
            withAnimation(.easeInOut(duration: 0.25)) {
                section = id
                proxy.scrollTo(id, anchor: .top)
            }
        }
    }

    private static func gridHeight(count: Int, width: CGFloat) -> CGFloat {
        guard count > 0, width > 12 else { return 0 }
        let rows = (count + 4) / 5
        return CGFloat(rows) * ((width - 12) / 5)
    }

    private func grid(_ stickers: [Sticker], width: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
            ForEach(stickers) { sticker in
                cell(sticker)
            }
        }
        .padding(.horizontal, 6)
        .frame(minHeight: Self.gridHeight(count: stickers.count, width: width), alignment: .top)
    }

    private func chatGrid(width: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
            ForEach(chatStickers, id: \.self) { path in
                StickerButton(path: path, flight: flight) {
                    let file = URL(fileURLWithPath: path)
                    onSend(file, file.lastPathComponent)
                }
                .accessibilityLabel("Sticker")
            }
        }
        .padding(.horizontal, 6)
        .frame(minHeight: Self.gridHeight(count: chatStickers.count, width: width), alignment: .top)
    }

    private func cell(_ sticker: Sticker) -> some View {
        StickerButton(
            path: library.path(sticker), flight: flight, peek: peek, sticker: sticker, addingToPhoto: addingToPhoto
        ) {
            send(sticker)
        }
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
    let onInsert: (String) -> Void
    @State private var recent = EmojiCatalog.recent()
    @State private var section: String?
    @State private var mood: EmojiCatalog.Mood?
    @State private var openings = 0
    @Environment(\.colorScheme) private var colorScheme

    private static let recentID = "recent"
    private var ids: [String] { (recent.isEmpty ? [] : [Self.recentID]) + EmojiCatalog.categories.map(\.id) }

    var body: some View {
        let palette = PanelPalette(colorScheme)
        let activeID = section ?? ids.first
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                PanelSectionStrip(ids: ids, selected: activeID, roundSelection: { _ in true }) { id in
                    select(id, proxy: proxy)
                } icon: { id in
                    let category = EmojiCatalog.categories.first { $0.id == id }
                    Image(systemName: category?.symbol ?? "clock")
                        .font(.system(size: 20))
                        .foregroundStyle(id == activeID ? palette.stripIconSelected : palette.stripIcon)
                        .accessibilityLabel(category.map { Text($0.title) } ?? Text("Recently Used"))
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        PanelSearchRow(mood: $mood)
                        if let mood {
                            grid(EmojiCatalog.categories.flatMap(\.emoji).filter { EmojiCatalog.matches($0, mood) })
                        } else {
                            if !recent.isEmpty {
                                VStack(spacing: 0) {
                                    PanelSectionHeader(title: Text("Recently Used")) {
                                        EmojiCatalog.clearRecent()
                                        recent = []
                                    }
                                    grid(recent)
                                }
                                .id(Self.recentID)
                            }
                            ForEach(EmojiCatalog.categories) { category in
                                VStack(spacing: 0) {
                                    PanelSectionHeader(title: Text(category.title))
                                    grid(category.emoji)
                                }
                                .id(category.id)
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.bottom, bottomBarClearance)
                }
                .scrollPosition(id: $section, anchor: .top)
                .scrollIndicators(.hidden)
                // Like the sticker page: a new ScrollView per opening starts at the top.
                .id(openings)
            }
        }
        // Read when the panel opens, so a tap never reshuffles the grid under the finger.
        .onAppear { recent = EmojiCatalog.recent() }
        .onDisappear {
            section = nil
            openings += 1
        }
    }

    private func select(_ id: String, proxy: ScrollViewProxy) {
        let hadMood = mood != nil
        mood = nil
        if hadMood {
            Task { @MainActor in
                withAnimation(.easeInOut(duration: 0.25)) {
                    section = id
                    proxy.scrollTo(id, anchor: .top)
                }
            }
        } else {
            withAnimation(.easeInOut(duration: 0.25)) {
                section = id
                proxy.scrollTo(id, anchor: .top)
            }
        }
    }

    private func grid(_ emoji: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 0) {
            ForEach(emoji, id: \.self) { item in
                Button {
                    EmojiCatalog.noteUsed(item)
                    onInsert(item)
                } label: {
                    Text(item)
                        .font(DiguesTypography.panelEmoji)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressDim)
            }
        }
        .padding(.horizontal, 4)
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

/// Each occurrence has its own anchor, including duplicates in Recents and the original pack.
private struct StickerButton: View {
    let path: String
    let flight: StickerFlight?
    var peek: StickerPeek?
    var sticker: Sticker?
    var addingToPhoto = false
    let send: () -> Void
    @State private var anchor = Anchor()
    @State private var cellKey = UUID().uuidString

    private final class Anchor {
        weak var view: UIView?
    }

    private struct Marker: UIViewRepresentable {
        let anchor: Anchor
        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            anchor.view = view
            return view
        }
        func updateUIView(_ view: UIView, context: Context) {}
    }

    var body: some View {
        if let sticker, let peek {
            thumbnail
                .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
                .stickerPeek(
                    peek, id: cellKey,
                    onTap: { activate() },
                    sticker: {
                        let primaryAction = StickerPeek.Action(
                            id: "primary",
                            title: addingToPhoto ? String(localized: "Add") : String(localized: "Send"),
                            systemImage: addingToPhoto ? "plus" : "paperplane",
                            run: { activate() }
                        )
                        let removeAction = StickerPeek.Action(
                            id: "remove",
                            title: String(localized: "Remove from Stickers"),
                            systemImage: "trash",
                            isDestructive: true,
                            run: { Task { await StickerLibrary.shared.remove(sticker) } }
                        )
                        return StickerPeek.Sticker(
                            id: cellKey,
                            emoji: sticker.emoji,
                            view: AnyView(StickerThumbnail(path: path)),
                            send: { activate() },
                            actions: [primaryAction, removeAction]
                        )
                    })
        } else {
            Button(action: activate) { thumbnail }
                .buttonStyle(.pressDim)
        }
    }

    private func activate() {
        if !addingToPhoto, let view = anchor.view, let window = view.window {
            flight?.launch(path: path, frame: view.convert(view.bounds, to: window))
        }
        send()
    }

    private var thumbnail: some View {
        StickerThumbnail(path: path)
            .aspectRatio(1, contentMode: .fit)
            .background { Marker(anchor: anchor) }
            .padding(6)
            .contentShape(Rectangle())
    }
}

/// A single window-level stand-in carries a sent sticker from the panel to its slot while the real row stays hidden.
@MainActor final class StickerFlight {
    private struct Origin {
        let frame: CGRect
        let path: String
        let id = UUID()
        let at = ContinuousClock.now
    }
    private struct Flight {
        let copy: UIView
        let id: String
        var row: HistoryMessageCell
        let task: Task<Void, Never>
    }
    private static let hiddenKey = "sticker.hidden"
    private static let pillFadeDuration: TimeInterval = 0.12
    private var origins: [Origin] = []
    private var flights: [Flight] = []

    func latestLaunch(for path: String) -> UUID? {
        origins.last(where: { $0.path == path })?.id
    }

    func cancel(_ id: UUID) {
        origins.removeAll { $0.id == id }
    }

    func configure(_ cell: HistoryMessageCell, id: String) {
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
        for flight in flights {
            flight.copy.center.y -= shift
            flight.copy.layer.add(
                DiguesHistoryMotion.curve(
                    keyPath: "position.y", from: shift, duration: remaining,
                    timing: DiguesHistoryMotion.sendVertical), forKey: "glide.\(CACurrentMediaTime())")
        }
    }

    func reset() {
        origins.removeAll()
        let active = flights
        flights.removeAll()
        for flight in active {
            flight.task.cancel()
            flight.copy.removeFromSuperview()
            flight.row.layer.removeAnimation(forKey: Self.hiddenKey)
            setMetaHidden(false, on: flight.row, animated: false)
        }
    }

    func launch(path: String, frame: CGRect) {
        guard !frame.isEmpty else { return }
        origins.removeAll { .now - $0.at >= .seconds(2) }
        origins.append(Origin(frame: frame, path: path))
    }

    func takeOrigin(named name: String) -> (frame: CGRect, path: String)? {
        origins.removeAll { .now - $0.at >= .seconds(2) }
        guard let index = origins.firstIndex(where: { URL(fileURLWithPath: $0.path).lastPathComponent == name }) else {
            return nil
        }
        let origin = origins.remove(at: index)
        return (origin.frame, origin.path)
    }

    func fly(cell: HistoryMessageCell, frame: CGRect) -> Bool {
        guard !UIAccessibility.isReduceMotionEnabled, PowerSaving.shared.allows(.interfaceEffects),
            let id = cell.item?.id, let window = cell.window, let message = cell.message, message.isOutgoing,
            BubbleContentKind(message) == .sticker, let name = message.fileName,
            !frame.isEmpty, let origin = takeOrigin(named: name)
        else { return false }
        let target = cell.contentView.convert(frame, to: window)
        guard target.width > 0, target.height > 0,
            let copy = makeStandIn(isLottie: message.isLottieSticker, file: message.file, originPath: origin.path, frame: target)
        else { return false }
        let scale = min(origin.frame.width / target.width, origin.frame.height / target.height)
        let duration = DiguesHistoryMotion.sendDuration
        let horizontal = DiguesHistoryMotion.sendHorizontal
        let vertical = DiguesHistoryMotion.sendVertical
        let dx = origin.frame.midX - target.midX
        let dy = origin.frame.midY - target.midY

        hide(cell)
        copy.isUserInteractionEnabled = false
        window.addSubview(copy)
        let zoom = CABasicAnimation(keyPath: "transform.scale")
        zoom.fromValue = scale
        zoom.toValue = 1
        zoom.duration = duration
        zoom.timingFunction = horizontal
        copy.layer.add(zoom, forKey: "scale")
        copy.layer.add(
            DiguesHistoryMotion.curve(keyPath: "position.x", from: dx, duration: duration, timing: horizontal), forKey: "x")
        copy.layer.add(
            DiguesHistoryMotion.curve(keyPath: "position.y", from: dy, duration: duration, timing: vertical), forKey: "y")

        let task = Task { [weak self, weak copy] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            guard let self else {
                copy?.removeFromSuperview()
                return
            }
            guard let copy else { return }
            self.land(id: id, copy: copy)
        }
        flights.append(Flight(copy: copy, id: id, row: cell, task: task))
        return true
    }

    private func makeStandIn(isLottie: Bool, file: String?, originPath: String, frame: CGRect) -> UIView? {
        if isLottie {
            let key = file ?? originPath
            if let animation = file.flatMap(LottieSticker.cached) ?? LottieSticker.cached(originPath) {
                let player = LottieFramesPlayer(frame: frame)
                let playback: LottieFramesPlayer.Playback = PowerSaving.shared.allows(.stickerAnimations) ? .loop : .once
                player.show(animation, key: key, playback: playback, tier: .chat)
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

    private func land(id: String, copy: UIView) {
        guard let index = flights.firstIndex(where: { $0.id == id && $0.copy === copy }) else { return }
        let flight = flights.remove(at: index)
        flight.copy.removeFromSuperview()
        if !flights.contains(where: { $0.row === flight.row }) {
            flight.row.layer.removeAnimation(forKey: Self.hiddenKey)
            setMetaHidden(false, on: flight.row, animated: true)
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
