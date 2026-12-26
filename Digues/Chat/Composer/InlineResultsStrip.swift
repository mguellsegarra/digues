import ImageIO
import SwiftUI

/// Results of an `@gif` / `@pic` query in a horizontal strip over the composer, 105pt tall. The previous results stay
/// while the next query loads; the strip hides when a query has none.
struct InlineResultsStrip: View {
    let query: InlineQuery
    let onSend: (InlineResult) -> Void

    static let height: CGFloat = 105
    static let inset: CGFloat = 4

    @State private var lastQuery: InlineQuery?
    @State private var results: [InlineResult] = []
    @State private var next: Int?
    @State private var moreTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            if !results.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Self.inset) {
                        ForEach(results) { result in
                            Button {
                                onSend(result)
                            } label: {
                                InlineResultCell(result: result, animated: query.kind == .gif)
                            }
                            .buttonStyle(.pressDim)
                            .accessibilityLabel(query.kind == .gif ? "GIF" : "Photo")
                            .onAppear {
                                if results.suffix(10).contains(where: { $0.id == result.id }) { loadMore() }
                            }
                        }
                    }
                    .padding(Self.inset)
                }
                .scrollIndicators(.hidden)
                .frame(height: Self.height)
                .diguesGlassCard(cornerRadius: 8)
                .overlay(alignment: .bottomTrailing) {
                    // GIPHY requires its mark wherever its results show.
                    if case .giphy = InlineSearch.provider(for: query.kind) {
                        Text(verbatim: "Powered by GIPHY")
                            .font(DiguesSystemFont.font(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: results.isEmpty)
        .task(id: query) { await load() }
        .onDisappear { moreTask?.cancel() }
    }

    /// Waits 0.4 s while the query is typed; a switch to another kind, or clearing the query, loads at once.
    private func load() async {
        let previous = lastQuery
        lastQuery = query
        moreTask?.cancel()
        moreTask = nil
        if let previous, previous.kind != query.kind {
            results = []
            next = nil
        }
        let cleared = previous?.kind == query.kind && query.query.isEmpty && previous?.query.isEmpty == false
        if previous == nil || (previous?.kind == query.kind && !cleared) {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        }
        do {
            let page = try await InlineSearch.search(query, page: InlineSearch.firstPage(for: query.kind))
            guard !Task.isCancelled else { return }
            results = Self.unique(page.results)
            next = page.next
        } catch {
            // A failed search keeps the previous results.
        }
    }

    /// Next page, when one of the last 10 results comes on screen.
    private func loadMore() {
        guard moreTask == nil, let next else { return }
        let query = query
        moreTask = Task {
            defer { if self.query == query { moreTask = nil } }
            do {
                let page = try await InlineSearch.search(query, page: next)
                guard !Task.isCancelled, lastQuery == query, self.next == next else { return }
                results = Self.unique(results + page.results)
                self.next = page.next
            } catch {
                guard !Task.isCancelled else { return }
                self.next = nil
            }
        }
    }

    /// Providers repeat items across pages; `ForEach` needs unique ids.
    static func unique(_ results: [InlineResult]) -> [InlineResult] {
        var seen = Set<String>()
        return results.filter { seen.insert($0.id).inserted }
    }
}

/// One result: aspect-fitted to the strip's height, at most 4:3 wide, on a placeholder until its preview loads. With
/// `fills`, it fills whatever frame it gets, as in the panel's GIF grid.
struct InlineResultCell: View {
    let result: InlineResult
    let animated: Bool
    var fills = false
    @Environment(\.diguesTheme) private var theme
    @State private var image: UIImage?
    @State private var placeholder: UIImage?

    private static let side = InlineResultsStrip.height - InlineResultsStrip.inset * 2
    /// Decoded previews of this session; animated ones are the heavy part.
    nonisolated(unsafe) private static let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    private var width: CGFloat {
        guard result.size.width > 0, result.size.height > 0 else { return Self.side }
        return min(max(Self.side * result.size.width / result.size.height, Self.side / 2), (Self.side * 4 / 3).rounded())
    }

    var body: some View {
        ZStack {
            theme.composer.placeholderText.opacity(0.15)
            if image == nil, let placeholder {
                Color.clear.overlay { Image(uiImage: placeholder).resizable().scaledToFill().blur(radius: 6, opaque: true) }
            }
            if let image {
                AnimatedImageView(image: PowerSaving.shared.allows(.autoplayGifs) ? image : image.images?.first ?? image)
            }
        }
        .frame(width: fills ? nil : width, height: fills ? nil : Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .task(id: result.preview) { await loadPreview() }
    }

    private func loadPreview() async {
        let url = result.preview
        if let hit = Self.cache.object(forKey: url as NSURL) {
            image = hit
            return
        }
        image = nil
        // A few hundred bytes, decoded once per result.
        placeholder = result.placeholder.flatMap(UIImage.init(data:))
        guard let data = try? await InlineSearch.previewData(url), !Task.isCancelled,
            let decoded = await Self.decode(data, animated: animated), !Task.isCancelled, result.preview == url
        else { return }
        let cost =
            (decoded.images?.count ?? 1) * Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale) * 4
        Self.cache.setObject(decoded, forKey: url as NSURL, cost: cost)
        image = decoded
    }

    /// GIF frames are decoded at most 240 px on a side; stills as a thumbnail of the same size.
    @concurrent private nonisolated static func decode(_ data: Data, animated: Bool) async -> UIImage? {
        guard animated else {
            // Decoded straight to a thumbnail: a huge picture never lands in memory at full size.
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 300,
                    ] as CFDictionary)
            else { return nil }
            return UIImage(cgImage: thumbnail)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("inline-\(UUID().uuidString).gif")
        guard (try? data.write(to: file)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        return UIImage.gallery(contentsOfFile: file.path, maxFrameSide: 240)
    }
}

/// The searches after `@`, rising out of the composer card. Its glass reaches under the card's rounded top so the field
/// sits inside it; the rows are cut at the card's top edge so they never show through the field while they rise.
struct InlineSuggestionPanel: View {
    let items: [ComposerSuggestion]
    let onPick: (ComposerSuggestion) -> Void
    let onFill: (BotCommand) -> Void

    private static let tuck: CGFloat = 20
    /// At most three and a half rows, so a longer list shows it scrolls.
    private var height: CGFloat { InlineSuggestionList.rowHeight * min(CGFloat(items.count), 3.5) }
    private var rise: AnyTransition { .asymmetric(insertion: .offset(y: height + Self.tuck), removal: .opacity) }

    var body: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                if !items.isEmpty {
                    Color.clear.frame(height: height + Self.tuck)
                        .diguesGlassCard(cornerRadius: 20)
                        .offset(y: -height)
                        .transition(rise)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .mask { Rectangle().padding(.top, -400) }
            ZStack(alignment: .top) {
                if !items.isEmpty {
                    InlineSuggestionList(items: items, onPick: onPick, onFill: onFill)
                        .frame(height: height)
                        .composerTouchArea()
                        .offset(y: -height)
                        .transition(rise)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .mask(alignment: .top) { Rectangle().frame(height: 400).offset(y: -400) }
        }
        .allowsHitTesting(!items.isEmpty)
    }
}

/// The suggestions after `@` or `/`, in the composer card above the field: 42pt rows, a 30pt badge or avatar and the name.
struct InlineSuggestionList: View {
    static let rowHeight: CGFloat = 42

    let items: [ComposerSuggestion]
    let onPick: (ComposerSuggestion) -> Void
    let onFill: (BotCommand) -> Void
    @Environment(\.diguesTheme) private var theme
    @Environment(\.hairline) private var hairline

    var body: some View {
        ScrollView {
            // Lazy: "@" offers every member, and each row decodes its avatar.
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    Button {
                        onPick(item)
                    } label: {
                        HStack(spacing: 13) {
                            switch item {
                            case .search(let kind):
                                InlineSearchBadge(kind: kind)
                                Text(
                                    "\(Text(kind.title).foregroundStyle(theme.composer.inputText))\(Text(verbatim: " @\(kind.rawValue)").foregroundStyle(theme.composer.placeholderText))"
                                )
                                .font(DiguesTypography.listRowTitle)
                                .lineLimit(1)
                            case .member(let member):
                                AvatarView(
                                    id: member.id, name: member.token, coreColor: member.color,
                                    image: member.avatarPath.flatMap {
                                        UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 90)
                                    },
                                    size: 30)
                                Text(
                                    "\(Text(verbatim: member.token).foregroundStyle(theme.composer.inputText))\(Text(verbatim: member.name.isEmpty ? "" : " \(member.address)").foregroundStyle(theme.composer.placeholderText))"
                                )
                                .font(DiguesTypography.listRowTitle)
                                .lineLimit(1)
                            case .command(let command):
                                if let bot = command.bot {
                                    AvatarView(
                                        id: bot.id, name: bot.token, coreColor: bot.color,
                                        image: bot.avatarPath.flatMap {
                                            UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 90)
                                        },
                                        size: 30)
                                }
                                Text(
                                    "\(Text(verbatim: "/\(command.name)").foregroundStyle(theme.composer.inputText))\(Text(verbatim: command.description.isEmpty ? "" : "  \(command.description)").foregroundStyle(theme.composer.placeholderText))"
                                )
                                .font(DiguesTypography.listRowTitle)
                                .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, isCommand(item) ? 44 : 12)
                        .frame(height: Self.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressDim)
                    .accessibilityLabel(label(item))
                    .overlay(alignment: .trailing) {
                        if case .command(let command) = item {
                            Button {
                                onFill(command)
                            } label: {
                                Image(systemName: "arrow.up.left")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(theme.composer.placeholderText)
                                    .frame(width: 44, height: Self.rowHeight)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.pressDim)
                            .accessibilityLabel("Insert command")
                        }
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(theme.list.separator).frame(height: hairline).padding(.leading, 55)
                    }
                }
            }
        }
        .scrollDisabled(items.count <= 3)
        .scrollIndicators(.hidden)
        // A new list starts at the top: a scrolled lazy stack goes blank when its items shrink.
        .id(items)
    }

    private func label(_ item: ComposerSuggestion) -> Text {
        switch item {
        case .search(let kind): Text(kind.title)
        case .member(let member): Text(verbatim: member.token)
        case .command(let command): Text(verbatim: "/\(command.name) \(command.description)")
        }
    }

    private func isCommand(_ item: ComposerSuggestion) -> Bool {
        if case .command = item { true } else { false }
    }
}

/// A round badge per search: "GIF" on blue, a sun over hills on a sunset.
private struct InlineSearchBadge: View {
    let kind: InlineQuery.Kind

    var body: some View {
        ZStack {
            switch kind {
            case .gif:
                Circle().fill(Color(red: 0.11, green: 0.47, blue: 0.85))
                Text(verbatim: "GIF").font(DiguesSystemFont.font(size: 12, weight: .heavy)).foregroundStyle(.white)
            case .pic:
                Circle().fill(
                    LinearGradient(
                        colors: [Color(red: 0.96, green: 0.62, blue: 0.58), Color(red: 0.88, green: 0.30, blue: 0.24)],
                        startPoint: .top, endPoint: .bottom))
                Circle().fill(.white).frame(width: 8, height: 8).offset(x: -3, y: -6)
                Hills().fill(.black).frame(width: 30, height: 12).offset(y: 9)
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private struct Hills: Shape {
        nonisolated func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.width * 0.35, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.width * 0.55, y: rect.height * 0.45))
                path.addLine(to: CGPoint(x: rect.width * 0.7, y: rect.height * 0.15))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}
