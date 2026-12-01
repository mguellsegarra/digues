import SwiftUI

/// Keys of the local media switches under Appearance, stored in UserDefaults. All start on.
enum MediaPreferences {
    static let largeEmoji = "largeEmoji"
    static let tapToShowNextMedia = "tapToShowNextMedia"

    /// For code outside a view; views use `@AppStorage`.
    static var showsLargeEmoji: Bool { UserDefaults.standard.object(forKey: largeEmoji) as? Bool ?? true }
}

/// Appearance's two media rows; place inside a `Section`.
struct AppearanceMediaRows: View {
    var body: some View {
        TabNavigationLink {
            AnimationSettingsView()
        } label: {
            Text("Animations")
        }
        TabNavigationLink {
            StickerSettingsView()
        } label: {
            Text("Stickers and Emoji")
        }
        // Scanned before the screen opens, so its first frame has the packs.
        .onAppear { StickerLibrary.shared.reload() }
    }
}

/// Appearance → Stickers and Emoji: large emoji and the sticker packs on this iPhone.
struct StickerSettingsView: View {
    @AppStorage(MediaPreferences.largeEmoji) private var largeEmoji = true
    @Environment(\.diguesTheme) private var theme
    @State private var deleting: StickerPack?
    @State private var importing = false
    @State private var imported: Int?
    private let library = StickerLibrary.shared

    var body: some View {
        List {
            Section {
                Toggle("Large Emoji", isOn: $largeEmoji)
                    .tint(theme.list.switchOn)
            } footer: {
                Text("Messages with one to three emoji show them large, without a bubble.")
                    .font(DiguesTypography.listSectionFooter)
            }
            Section {
                ForEach(library.packs) { pack in
                    TabNavigationLink {
                        StickerPackView(pack: pack)
                    } label: {
                        row(pack)
                    }
                }
                Button("Import Stickers…") { importing = true }
                    .font(DiguesTypography.listRowTitle)
                    .foregroundStyle(theme.accent)
            } header: {
                Text("My Stickers")
            } footer: {
                Text(
                    "To keep a sticker, touch and hold it in a chat and choose Add to Stickers. To import a download, unzip it in Files and pick its folder."
                )
                .font(DiguesTypography.listSectionFooter)
            }
        }
        .appearanceList()
        .navigationTitle("Stickers and Emoji")
        .onAppear { library.reload() }
        .importingStickers(isPresented: $importing) { imported = $0 }
        .alert("Import Stickers", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
            Button("OK") { imported = nil }
        } message: {
            Text("^[\(imported ?? 0) sticker](inflect: true) added.")
        }
        .confirmationDialog(
            "Delete Sticker Pack?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { pack in
            Button("Delete Pack", role: .destructive) {
                Task { await library.remove(pack) }
            }
        } message: { pack in
            Text("\(pack.name) and its stickers are removed from this iPhone.")
        }
    }

    private func row(_ pack: StickerPack) -> some View {
        HStack(spacing: 12) {
            StickerThumbnail(path: pack.stickers.first.map(library.path))
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(pack.name).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText).lineLimit(1)
                Text("^[\(pack.stickers.count) sticker](inflect: true)")
                    .font(DiguesTypography.contactSubtitle)
                    .foregroundStyle(theme.list.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        // Not the destructive role: that removes the row before the question is answered.
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash") { deleting = pack }
                .tint(theme.list.destructive)
        }
    }
}
