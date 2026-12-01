import SwiftUI

/// CLDR keyboard order, including composed emoji, flags and skin tone sequences.
struct HistoryEmojiPicker: View {
    let onSelect: (String) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private struct Entry {
        let emoji: String
        let name: String
    }

    private struct Group {
        let title: String
        var entries: [Entry]
    }

    private static let groups: [Group] = {
        guard let url = Bundle.main.url(forResource: "HistoryEmoji", withExtension: "txt"),
            let source = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        var groups: [Group] = []
        for line in source.split(separator: "\n") {
            if line.hasPrefix("[") {
                groups.append(Group(title: String(line.dropFirst().dropLast()), entries: []))
            } else if !line.hasPrefix("#"), let tab = line.firstIndex(of: "\t"), !groups.isEmpty {
                groups[groups.count - 1].entries.append(
                    Entry(emoji: String(line[..<tab]), name: String(line.suffix(from: line.index(after: tab)))))
            }
        }
        return groups.filter { !$0.entries.isEmpty }
    }()

    /// The resource names groups in English; one it adds later shows as written.
    private static func heading(_ title: String) -> String {
        switch title {
        case "Smileys & Emotion": String(localized: "Smileys & Emotion")
        case "People & Body": String(localized: "People & Body")
        case "Animals & Nature": String(localized: "Animals & Nature")
        case "Food & Drink": String(localized: "Food & Drink")
        case "Travel & Places": String(localized: "Travel & Places")
        case "Activities": String(localized: "Activities")
        case "Objects": String(localized: "Objects")
        case "Symbols": String(localized: "Symbols")
        case "Flags": String(localized: "Flags")
        default: title
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 0)], spacing: 0) {
                    ForEach(Self.groups, id: \.title) { group in
                        let entries =
                            query.isEmpty
                            ? group.entries
                            : group.entries.filter {
                                $0.name.localizedCaseInsensitiveContains(query) || $0.emoji == query
                            }
                        if !entries.isEmpty {
                            Section {
                                ForEach(entries, id: \.emoji) { entry in
                                    Button {
                                        onSelect(entry.emoji)
                                    } label: {
                                        Text(entry.emoji).font(.system(size: 31)).frame(maxWidth: .infinity, minHeight: 44)
                                    }
                                    .accessibilityLabel(entry.name)
                                }
                            } header: {
                                Text(Self.heading(group.title)).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 12)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search emoji")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }
}
