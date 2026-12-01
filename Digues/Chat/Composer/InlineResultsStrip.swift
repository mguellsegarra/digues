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
                .diguesGlassCard(cornerRadius: 16)
                .overlay(alignment: .bottomTrailing) {
                    // GIPHY requires its mark wherever its results show.
                    if case .giphy = InlineSearch.provider(for: query.kind) {
                        Text(verbatim: "Powered by GIPHY")
                            .font(.caption2.weight(.semibold))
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
            guard !Task.isCancelled else { return }
            Log.warning("Inline \(query.kind.rawValue) search failed: \(error.localizedDescription)")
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
                Log.warning("Inline \(query.kind.rawValue) page failed: \(error.localizedDescription)")
                self.next = nil
            }
        }
    }

    /// Providers repeat items across pages; `ForEach` needs unique ids.
    private static func unique(_ results: [InlineResult]) -> [InlineResult] {
        var seen = Set<String>()
        return results.filter { seen.insert($0.id).inserted }
    }
}

/// One result: aspect-fitted to the strip's height, at most 4:3 wide, on a placeholder until its preview loads.
private struct InlineResultCell: View {
    let result: InlineResult
    let animated: Bool
    @Environment(\.diguesTheme) private var theme
    @State private var image: UIImage?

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
            if let image {
                AnimatedImageView(image: PowerSaving.shared.allows(.autoplayGifs) ? image : image.images?.first ?? image)
            }
        }
        .frame(width: width, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: result.preview) { await loadPreview() }
    }

    private func loadPreview() async {
        let url = result.preview
        if let hit = Self.cache.object(forKey: url as NSURL) {
            image = hit
            return
        }
        image = nil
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
            guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
            let scale = min(1, 300 / max(image.size.width, image.size.height))
            return image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("inline-\(UUID().uuidString).gif")
        guard (try? data.write(to: file)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        return UIImage.gallery(contentsOfFile: file.path, maxFrameSide: 240)
    }
}
