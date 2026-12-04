import SwiftUI

/// Reactions ranked by how often this device sent them, then the defaults.
enum ReactionUsage {
    static let key = "reactionUsage"
    static let defaults = ["👍", "👎", "❤️", "🔥", "🥰", "👏", "😁"]

    static func top(_ store: UserDefaults = .standard) -> [String] {
        let counts = store.dictionary(forKey: key) as? [String: Int] ?? [:]
        let rank = { (emoji: String) in defaults.firstIndex(of: emoji) ?? defaults.count }
        let used = counts.keys.sorted {
            (counts[$0] ?? 0, rank($1), $1) > (counts[$1] ?? 0, rank($0), $0)
        }
        return used + defaults.filter { !used.contains($0) }
    }

    static func noteUsed(_ emoji: String, _ store: UserDefaults = .standard) {
        var counts = store.dictionary(forKey: key) as? [String: Int] ?? [:]
        counts[emoji, default: 0] += 1
        store.set(counts, forKey: key)
    }
}

/// The reaction bar opened in place: the most used reactions, then Unicode's categories, eight a row.
struct ReactionPanel: View {
    let top: [String]
    let isOwn: (String) -> Bool
    let onSelect: (String) -> Void
    @State private var mood: EmojiCatalog.Mood?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                PanelSearchRow(mood: $mood)
                if let mood {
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
