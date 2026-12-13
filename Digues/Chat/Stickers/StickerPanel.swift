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
    @Namespace private var selection

    init(
        theme: DiguesTheme, emojiOnly: Bool, chatStickers: [String], onSend: @escaping (URL, String) -> Void,
        onSendGif: @escaping (InlineResult) -> Void, onSearchGifs: @escaping () -> Void,
        onSettings: @escaping () -> Void, onKeyboard: @escaping () -> Void
    ) {
        self.theme = theme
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
        case .stickers: StickerPage(chatStickers: chatStickers, onSend: onSend)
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
    }

    @ViewBuilder private var tabs: some View {
        if !emojiOnly {
            HStack(spacing: 0) {
                ForEach(ComposerPanelTab.allCases) { page in
                    Button {
                        withAnimation(.snappy(duration: 0.3)) { tab = page }
                        onTab(page)
                    } label: {
                        Text(page.title)
                            .font(DiguesTypography.panelTab)
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background {
                                if page == current {
                                    Capsule().fill(Color.black.opacity(0.3))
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
                .font(.system(size: 21))
                .foregroundStyle(Color.primary)
                .frame(width: 40, height: 40)
                .diguesGlassCircle(interactive: true)
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(label)
        .transition(.opacity)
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
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                Button {
                    if let onSearch { onSearch() } else { withAnimation(.easeInOut(duration: 0.2)) { mood = nil } }
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                        .labelStyle(PanelSearchLabelStyle())
                        .padding(.trailing, 8)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                ForEach(EmojiCatalog.moods) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { mood = mood == item ? nil : item }
                    } label: {
                        Image(systemName: item.symbol)
                            .foregroundStyle(mood == item ? theme.accent : .secondary)
                            .frame(width: 32, height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(item.name))
                    .accessibilityAddTraits(mood == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, 10)
        }
        .scrollIndicators(.hidden)
        .buttonStyle(.pressDim)
        .font(.system(size: 17))
        .foregroundStyle(.secondary)
        .background(Color.primary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

private struct PanelSearchLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

/// A centred title over a page's section, with a clear button for Recently Used.
struct PanelSectionHeader: View {
    let title: Text
    var onClear: (() -> Void)?

    var body: some View {
        title
            .textCase(.uppercase)
            .font(DiguesTypography.panelSectionHeader)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .overlay(alignment: .trailing) {
                if let onClear {
                    Button(action: onClear) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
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
    let onSelect: (String) -> Void
    @ViewBuilder let icon: (String) -> Icon

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(ids, id: \.self) { id in
                    Button {
                        onSelect(id)
                    } label: {
                        icon(id)
                            .frame(width: 30, height: 30)
                            .padding(3)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(id == selected ? 0.1 : 0)))
                    }
                    .buttonStyle(.pressDim)
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .frame(height: 46)
    }
}

/// Recently used stickers, each pack in Settings' order, then the stickers seen in chats, five a row. A tap sends; a
/// long press previews with Send, and Remove for kept ones.
struct StickerPage: View {
    var addingToPhoto = false
    let chatStickers: [String]
    let onSend: (URL, String) -> Void
    private let library = StickerLibrary.shared
    @State private var section: String?
    @State private var mood: EmojiCatalog.Mood?
    @State private var openings = 0

    private static let recentID = "recent"
    private static let chatsID = "chats"
    private static func packID(_ name: String) -> String { "pack:" + name }

    private var ids: [String] {
        (library.recentStickers.isEmpty ? [] : [Self.recentID]) + library.packs.map { Self.packID($0.name) }
            + (chatStickers.isEmpty ? [] : [Self.chatsID])
    }

    var body: some View {
        VStack(spacing: 0) {
            if !ids.isEmpty {
                PanelSectionStrip(ids: ids, selected: section ?? ids.first, onSelect: select) { id in
                    if id == Self.recentID || id == Self.chatsID {
                        Image(systemName: id == Self.recentID ? "clock" : "bubble.left.and.bubble.right")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    } else {
                        let pack = library.packs.first { Self.packID($0.name) == id }
                        StickerThumbnail(path: pack?.stickers.first.map(library.path)).accessibilityLabel(pack?.name ?? "")
                    }
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    PanelSearchRow(mood: $mood)
                    if let mood {
                        let matches = library.packs.flatMap(\.stickers).filter { EmojiCatalog.matches($0.emoji, mood) }
                        grid(matches)
                    } else {
                        // One ForEach over the strip's ids: a lazy stack only finds unbuilt rows by ForEach identity.
                        ForEach(ids, id: \.self) { id in
                            section(id)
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
        .onAppear { library.applyStoredOrder() }
        .onDisappear {
            section = nil
            openings += 1
        }
    }

    private func section(_ id: String) -> some View {
        VStack(spacing: 0) {
            if id == Self.recentID {
                PanelSectionHeader(title: Text("Recently Used")) { library.clearRecent() }
                grid(library.recentStickers)
            } else if id == Self.chatsID {
                PanelSectionHeader(title: Text("From Chats"))
                chatGrid
            } else if let pack = library.packs.first(where: { Self.packID($0.name) == id }) {
                PanelSectionHeader(title: Text(verbatim: pack.name))
                grid(pack.stickers)
            }
        }
    }

    private func select(_ id: String) {
        mood = nil
        withAnimation(.easeInOut(duration: 0.25)) { section = id }
    }

    private func grid(_ stickers: [Sticker]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
            ForEach(stickers) { sticker in
                cell(sticker)
            }
        }
        .padding(.horizontal, 6)
    }

    private var chatGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
            ForEach(chatStickers, id: \.self) { path in
                Button {
                    StickerFlight.launch(id: path, path: path)
                    onSend(URL(fileURLWithPath: path), URL(fileURLWithPath: path).lastPathComponent)
                } label: {
                    thumbnail(id: path, path: path)
                }
                .buttonStyle(.pressDim)
                .accessibilityLabel("Sticker")
            }
        }
        .padding(.horizontal, 6)
    }

    private func thumbnail(id: String, path: String) -> some View {
        StickerThumbnail(path: path)
            .aspectRatio(1, contentMode: .fit)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                StickerFlight.frames[id] = $0
            }
            .padding(6)
            .contentShape(Rectangle())
    }

    private func cell(_ sticker: Sticker) -> some View {
        Button {
            send(sticker)
        } label: {
            thumbnail(id: sticker.id, path: library.path(sticker))
        }
        .buttonStyle(.pressDim)
        .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
        .contextMenu {
            if addingToPhoto {
                Button("Add", systemImage: "plus") { send(sticker) }
            } else {
                Button("Send", systemImage: "paperplane") { send(sticker) }
            }
            Button("Remove from Stickers", systemImage: "trash", role: .destructive) {
                Task { await library.remove(sticker) }
            }
        } preview: {
            VStack(spacing: 18) {
                if !sticker.emoji.isEmpty { Text(sticker.emoji).font(.system(size: 32)) }
                StickerThumbnail(path: library.path(sticker)).frame(width: 180, height: 180)
            }
            .padding(12)
        }
    }

    private func send(_ sticker: Sticker) {
        if !addingToPhoto {
            StickerFlight.launch(id: sticker.id, path: library.path(sticker))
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

    private static let recentID = "recent"
    private var ids: [String] { (recent.isEmpty ? [] : [Self.recentID]) + EmojiCatalog.categories.map(\.id) }

    var body: some View {
        VStack(spacing: 0) {
            PanelSectionStrip(ids: ids, selected: section ?? ids.first, onSelect: select) { id in
                let category = EmojiCatalog.categories.first { $0.id == id }
                Image(systemName: category?.symbol ?? "clock")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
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
        // Read when the panel opens, so a tap never reshuffles the grid under the finger.
        .onAppear { recent = EmojiCatalog.recent() }
        .onDisappear {
            section = nil
            openings += 1
        }
    }

    private func select(_ id: String) {
        mood = nil
        withAnimation(.easeInOut(duration: 0.25)) { section = id }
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

/// A sticker sent from the panel flies from its cell to its row. The keyboard window sits above the app, so the copy
/// flies in a window of its own above the keyboard, and the row shows when it lands.
@MainActor enum StickerFlight {
    /// Screen frames of the panel's cells, by cell id; not observed, so scrolling updates no view.
    static var frames: [String: CGRect] = [:]
    private static var origin: (frame: CGRect, path: String, at: ContinuousClock.Instant)?
    private static var window: UIWindow?
    /// The row the copy stands in for, hidden until it lands.
    private static var row: (id: String, cell: UIView)?
    private static let hiddenKey = "sticker.hidden"

    /// `id` names the cell whose frame the flight starts from.
    static func launch(id: String, path: String) {
        origin = frames[id].map { ($0, path, .now) }
    }

    /// Drops a take-off and a copy in the air: their chat is going away.
    static func cancel() {
        origin = nil
        land()
    }

    /// Keeps the flying row hidden in whichever cell draws it now, and shows any other row.
    static func configure(_ cell: UIView, id: String) {
        if row?.id == id {
            hideRow(cell)
            row?.cell = cell
        } else {
            cell.layer.removeAnimation(forKey: hiddenKey)
        }
    }

    /// The rows moved under the flight (the reply bar closed, the panel shrank): the copy lands in the moved slot.
    static func glide(by shift: CGFloat, remaining: CFTimeInterval) {
        for copy in window?.subviews ?? [] {
            copy.center.y -= shift
            copy.layer.add(
                DiguesHistoryMotion.curve(
                    keyPath: "position.y", from: shift, duration: remaining, timing: DiguesHistoryMotion.sendVertical),
                forKey: "glide.\(CACurrentMediaTime())")
        }
    }

    /// A held animation, not alpha: layout passes and reconfigures set the cell's alpha back mid-flight.
    private static func hideRow(_ cell: UIView) {
        guard cell.layer.animation(forKey: hiddenKey) == nil else { return }
        let hidden = CABasicAnimation(keyPath: "opacity")
        hidden.fromValue = 0
        hidden.toValue = 0
        hidden.duration = DiguesHistoryMotion.sendDuration + 1
        cell.layer.add(hidden, forKey: hiddenKey)
    }

    /// Shows the row and drops the copy; safe to call when nothing flies.
    private static func land() {
        row?.cell.layer.removeAnimation(forKey: hiddenKey)
        row = nil
        hide(window)
        window = nil
    }

    /// Emptied as well as hidden, so a copy's display link stops at once.
    private static func hide(_ window: UIWindow?) {
        for view in window?.subviews ?? [] { view.removeFromSuperview() }
        window?.isHidden = true
    }

    /// Flies the sticker sent within the last two seconds onto `target` (screen coordinates); false when there is none,
    /// and the row then shows as usual. Each take-off is used once.
    static func fly(to target: CGRect, id: String, row cell: UIView, over view: UIView) -> Bool {
        defer { origin = nil }
        guard let origin, ContinuousClock.now - origin.at < .seconds(2), let scene = view.window?.windowScene,
            let copy = copy(of: origin.path)
        else { return false }
        land()
        hideRow(cell)
        row = (id, cell)
        let overlay = UIWindow(windowScene: scene)
        // Just above the keyboard's window level.
        overlay.windowLevel = UIWindow.Level(rawValue: 10_000_001)
        overlay.isUserInteractionEnabled = false
        copy.contentMode = .scaleAspectFit
        copy.frame = target
        overlay.addSubview(copy)
        overlay.isHidden = false
        window = overlay
        // The copy sits in its slot and moves from the panel cell on the send curves: vertical and horizontal apart,
        // the size with the horizontal one.
        let duration = DiguesHistoryMotion.sendDuration
        copy.layer.add(
            DiguesHistoryMotion.curve(
                keyPath: "position.x", from: origin.frame.midX - target.midX, duration: duration,
                timing: DiguesHistoryMotion.sendHorizontal), forKey: "flight.x")
        copy.layer.add(
            DiguesHistoryMotion.curve(
                keyPath: "position.y", from: origin.frame.midY - target.midY, duration: duration,
                timing: DiguesHistoryMotion.sendVertical), forKey: "flight.y")
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = target.height > 0 ? origin.frame.height / target.height : 1
        scale.toValue = 1
        scale.duration = duration
        scale.timingFunction = DiguesHistoryMotion.sendHorizontal
        copy.layer.add(scale, forKey: "flight.scale")
        // A timer, not the animation's completion, lands it: completions can be dropped. The row under it shows the
        // same sticker in the same place, so the copy goes at once.
        Task {
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            if window === overlay { land() }
        }
        return true
    }

    /// The sticker as the row will draw it: an animation plays from its start, as the row's does.
    private static func copy(of path: String) -> UIView? {
        if let animation = LottieSticker.cached(path) {
            let view = LottieFramesPlayer()
            // The row plays once too, looping or not, so they match on landing.
            view.show(animation, key: path, playback: .once)
            return view
        }
        return BubbleImageCache.cached(path).map { UIImageView(image: $0.image) }
    }
}

/// A sticker's first frame, fitted; warm entries show in the first frame.
struct StickerThumbnail: View {
    let path: String?
    @State private var entry: BubbleImageCache.Entry?

    init(path: String?) {
        self.path = path
        _entry = State(initialValue: path.flatMap(BubbleImageCache.cached))
    }

    var body: some View {
        Group {
            if let path, path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") {
                LottieStickerView(path: path, motion: .grid)
            } else if let image = BubbleImageCache.entry(entry, for: path)?.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .task(id: path) {
            guard let path, entry?.file != path, !path.lowercased().hasSuffix(".\(StickerLibrary.lottieExtension)") else {
                return
            }
            let loaded = await BubbleImageCache.load(path, isVideo: false)
            if !Task.isCancelled { entry = loaded }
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
