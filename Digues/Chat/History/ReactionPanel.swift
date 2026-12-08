import SwiftUI

/// Reactions ranked by how often this device sent them, the most recent first on a tie, then the defaults.
enum ReactionUsage {
    static let key = "reactionUsage"
    static let recentKey = "reactionRecent"
    static let defaults = ["👍", "👎", "❤️", "🔥", "🥰", "👏", "😁"]

    static func top(_ store: UserDefaults = .standard) -> [String] {
        let counts = store.dictionary(forKey: key) as? [String: Int] ?? [:]
        let recent = store.stringArray(forKey: recentKey) ?? []
        let rank = { (emoji: String) in
            recent.firstIndex(of: emoji) ?? recent.count + (defaults.firstIndex(of: emoji) ?? defaults.count)
        }
        let used = counts.keys.sorted {
            (counts[$0] ?? 0, rank($1), $1) > (counts[$1] ?? 0, rank($0), $0)
        }
        return used + defaults.filter { !used.contains($0) }
    }

    static func noteUsed(_ emoji: String, _ store: UserDefaults = .standard) {
        var counts = store.dictionary(forKey: key) as? [String: Int] ?? [:]
        counts[emoji, default: 0] += 1
        store.set(counts, forKey: key)
        store.set([emoji] + (store.stringArray(forKey: recentKey) ?? []).filter { $0 != emoji }, forKey: recentKey)
    }
}

/// The reaction bar opened in place: the most used reactions, then Unicode's categories, eight a row.
struct ReactionPanel: View {
    let top: [String]
    let isOwn: (String) -> Bool
    let onSelect: (String) -> Void
    @State private var mood: EmojiCatalog.Mood?
    @State private var searching = false
    @State private var query = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if searching { searchField }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !searching {
                        PanelSearchRow(mood: $mood) {
                            mood = nil
                            withAnimation(.easeInOut(duration: 0.2)) { searching = true }
                        }
                    }
                    if !query.isEmpty {
                        let results = EmojiCatalog.search(query)
                        if results.isEmpty {
                            Text("No Results").font(DiguesTypography.listSectionFooter).foregroundStyle(.secondary).padding(32)
                        } else {
                            grid(results)
                        }
                    } else if let mood {
                        grid(EmojiCatalog.categories.flatMap(\.emoji).filter { EmojiCatalog.matches($0, mood) })
                    } else {
                        grid(top)
                        ForEach(EmojiCatalog.categories) { category in
                            PanelSectionHeader(title: Text(category.title))
                            grid(category.emoji)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $query)
                    .focused($fieldFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onAppear { fieldFocused = true }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(Text("Clear"))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(Color.primary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            Button("Cancel") {
                fieldFocused = false
                query = ""
                withAnimation(.easeInOut(duration: 0.2)) { searching = false }
            }
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.pressDim)
        .font(.system(size: 17))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func grid(_ emoji: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 0) {
            ForEach(emoji, id: \.self) { item in
                Button {
                    onSelect(item)
                } label: {
                    Text(item)
                        .font(DiguesTypography.panelEmoji)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background {
                            if isOwn(item) { Circle().fill(Color.accentColor.opacity(0.22)).frame(width: 40, height: 40) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressDim)
                .accessibilityAddTraits(isOwn(item) ? .isSelected : [])
            }
        }
        .padding(.horizontal, 5)
    }
}
