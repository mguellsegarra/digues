import SwiftUI

/// Keys of the local media switches under Appearance, stored in UserDefaults. All start on.
enum MediaPreferences {
    static let largeEmoji = "largeEmoji"
    static let tapToShowNextMedia = "tapToShowNextMedia"

    /// For code outside a view; views use `@AppStorage`.
    static var showsLargeEmoji: Bool { UserDefaults.standard.object(forKey: largeEmoji) as? Bool ?? true }
}

/// Appearance's media row; place inside a `Section`.
struct AppearanceMediaRows: View {
    var body: some View {
        TabNavigationLink {
            AnimationSettingsView()
        } label: {
            Text("Animations")
        }
    }
}

/// Settings → Stickers and Emoji, also opened as a sheet from the composer panel's settings button: large emoji, pack
/// order, the sticker packs on this iPhone (Edit selects, reorders, deletes and shares them) and the GIF search keys.
struct StickerSettingsView: View {
    /// In the panel's sheet: a close button, and packs open inside the sheet.
    var isSheet = false
    @AppStorage(MediaPreferences.largeEmoji) private var largeEmoji = true
    @AppStorage(StickerLibrary.dynamicOrderKey) private var dynamicOrder = true
    @AppStorage(InlineSearch.klipyKeyKey) private var klipyKey = ""
    @AppStorage(InlineSearch.giphyKeyKey) private var giphyKey = ""
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    @State private var deleting: [StickerPack] = []
    @State private var importing = false
    @State private var imported: Int?
    private let library = StickerLibrary.shared

    private var selectedPacks: [StickerPack] { library.packs.filter { selection.contains($0.name) } }

    var body: some View {
        List(selection: $selection) {
            Section {
                Toggle("Large Emoji", isOn: $largeEmoji)
                    .tint(theme.list.switchOn)
                Toggle("Dynamic Pack Order", isOn: $dynamicOrder)
                    .tint(theme.list.switchOn)
            } footer: {
                Text("Recently used sticker sets will be displayed above the older ones.")
                    .font(DiguesTypography.listSectionFooter)
            }
            Section {
                ForEach(library.packs) { pack in
                    if editMode.isEditing {
                        row(pack)
                    } else if isSheet {
                        NavigationLink {
                            StickerPackView(pack: pack)
                        } label: {
                            row(pack)
                        }
                    } else {
                        TabNavigationLink {
                            StickerPackView(pack: pack)
                        } label: {
                            row(pack)
                        }
                    }
                }
                .onMove { library.movePacks(fromOffsets: $0, toOffset: $1) }
                if !editMode.isEditing {
                    Button("Import Stickers…") { importing = true }
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
            } header: {
                Text("My Stickers")
            } footer: {
                Text(
                    "To keep a sticker, touch and hold it in a chat and choose Add to Stickers. To import a download, unzip it in Files and pick its folder."
                )
                .font(DiguesTypography.listSectionFooter)
            }
            if !editMode.isEditing {
                Section {
                    TextField("KLIPY API Key", text: $klipyKey)
                        .font(DiguesTypography.listRowTitle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("GIPHY API Key", text: $giphyKey)
                        .font(DiguesTypography.listRowTitle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("GIF Search")
                } footer: {
                    Text(
                        "Type @gif or @pic and a search in a chat. GIF searches go from this device to KLIPY or GIPHY, using the key you add here instead of the built-in one; picture searches go to Openverse."
                    )
                    .font(DiguesTypography.listSectionFooter)
                }
            }
        }
        .appearanceList()
        .environment(\.editMode, $editMode)
        .navigationTitle("Stickers and Emoji")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            if !library.packs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editMode.isEditing ? "Done" : "Edit") {
                        withAnimation {
                            editMode = editMode.isEditing ? .inactive : .active
                            selection = []
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editMode.isEditing { selectionActions }
        }
        .onChange(of: library.packs.isEmpty) { _, empty in if empty { editMode = .inactive } }
        .onAppear { library.reload() }
        .importingStickers(isPresented: $importing) { imported = $0 }
        .alert("Import Stickers", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
            Button("OK") { imported = nil }
        } message: {
            Text("^[\(imported ?? 0) sticker](inflect: true) added.")
        }
        .confirmationDialog(
            "Delete Sticker Packs?", isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
            titleVisibility: .visible, presenting: deleting
        ) { packs in
            Button("Delete", role: .destructive) {
                selection = []
                Task { for pack in packs { await library.remove(pack) } }
            }
        } message: { _ in
            Text("The selected packs and their stickers are removed from this iPhone.")
        }
    }

    /// Delete and Share for the selected packs, floating over the list.
    private var selectionActions: some View {
        HStack {
            Button("Delete") { deleting = selectedPacks }
                .foregroundStyle(theme.list.destructive)
                .padding(.horizontal, 20)
                .frame(height: 48)
                .diguesGlassPill(interactive: true)
            Spacer()
            ShareLink(items: selectedPacks.flatMap(\.stickers).map { URL(fileURLWithPath: library.path($0)) }) {
                Text("Share")
                    .padding(.horizontal, 20)
                    .frame(height: 48)
                    .diguesGlassPill(interactive: true)
            }
        }
        .font(DiguesTypography.listRowTitle)
        .disabled(selection.isEmpty)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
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
            Button("Delete", systemImage: "trash") { deleting = [pack] }
                .tint(theme.list.destructive)
        }
    }
}
