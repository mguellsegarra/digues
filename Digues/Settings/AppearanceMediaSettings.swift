import SwiftUI

/// Settings → Stickers and GIFs, also opened as a sheet from the composer panel's settings button: large emoji,
/// sticker packs on this iPhone (which Edit selects, reorders, deletes and shares), and GIF search keys.
struct StickerSettingsView: View {
    /// In the panel's sheet: a close button, and packs open inside the sheet.
    var isSheet = false
    @AppStorage(MediaPreferences.largeEmoji) private var largeEmoji = true
    @AppStorage(ReactionUsage.quickReactionEnabledKey) private var quickReactionEnabled = true
    @AppStorage(ReactionUsage.quickReactionKey) private var quickReactionEmoji = ReactionUsage.quickDefault
    @State private var klipyKey = PrivacyPreferences.klipyKey()
    @State private var giphyKey = PrivacyPreferences.giphyKey()
    @State private var keySaveFailed = false
    /// The keys as last read or written, so a save only touches the one that changed.
    @State private var savedKeys: (klipy: String, giphy: String)?
    @State private var keySave: Task<Void, Never>?
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<String>()
    private enum DeletePrompt {
        case single(StickerPack)
        case bulk([StickerPack])
    }

    @State private var deletePrompt: DeletePrompt?
    @State private var importing = false
    @State private var imported: Int?
    private let library = StickerLibrary.shared

    private var selectedPacks: [StickerPack] { library.packs.filter { selection.contains($0.name) } }

    var body: some View {
        List(selection: $selection) {
            Section {
                Toggle(isOn: $largeEmoji) {
                    SettingsRowText("Large Emoji", detail: "Show emoji-only messages bigger")
                }
                .tint(theme.list.switchOn)
                Group {
                    if isSheet {
                        NavigationLink {
                            AnimatedEmojiChoiceView()
                        } label: {
                            animatedEmojiRow
                        }
                    } else {
                        TabNavigationLink {
                            AnimatedEmojiChoiceView()
                        } label: {
                            animatedEmojiRow
                        }
                    }
                }
                .disabled(!largeEmoji)
            } footer: {
                Text(
                    "Single-emoji messages show as a sticker from the pack you choose. Other people still receive the regular emoji"
                )
                .font(DiguesTypography.listSectionFooter)
            }
            if !editMode.isEditing {
                Section {
                    if isSheet {
                        NavigationLink {
                            QuickReactionSettingsView()
                        } label: {
                            quickReactionRow
                        }
                    } else {
                        TabNavigationLink {
                            QuickReactionSettingsView()
                        } label: {
                            quickReactionRow
                        }
                    }
                }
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
                    "To keep a sticker, touch and hold it in a chat and choose Add to Stickers. To import a download, unzip it in Files and pick its folder"
                )
                .font(DiguesTypography.listSectionFooter)
            }
            if !editMode.isEditing {
                Section {
                    keyField("KLIPY", text: $klipyKey, label: "KLIPY API Key")
                        .onChange(of: klipyKey) { saveKeys(after: .milliseconds(600)) }
                    keyField("GIPHY", text: $giphyKey, label: "GIPHY API Key")
                        .onChange(of: giphyKey) { saveKeys(after: .milliseconds(600)) }
                } header: {
                    Text("GIF Search")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if keySaveFailed {
                            Text("Couldn't save the key to Keychain").foregroundStyle(.red)
                        }
                        Text(
                            "Type @gif or @pic and a search in a chat. GIFs come from KLIPY or GIPHY, pictures from Openverse. Searches go straight from this iPhone to them"
                        )
                    }
                    .font(DiguesTypography.listSectionFooter)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .appearanceList()
        .environment(\.editMode, $editMode)
        .navigationTitle("Stickers and GIFs")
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
        .onAppear {
            library.reload()
            if savedKeys == nil { savedKeys = (klipyKey, giphyKey) }
        }
        .onDisappear { saveKeys(after: .zero) }
        .importingStickers(isPresented: $importing) { imported = $0 }
        .alert("Import Stickers", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
            Button("OK") { imported = nil }
        } message: {
            Text("^[\(imported ?? 0) sticker](inflect: true) added.")
        }
        .diguesAlert(item: $deletePrompt) { prompt in
            deleteAlertModel(for: prompt)
        }
    }

    private func deleteAlertModel(for prompt: DeletePrompt) -> DiguesAlertModel {
        let title: String
        let message: String
        let packs: [StickerPack]
        let isBulk: Bool

        switch prompt {
        case .single(let pack):
            title = pack.name
            message = String(localized: "This pack and its stickers will be removed from this iPhone.")
            packs = [pack]
            isBulk = false
        case .bulk(let selected):
            title =
                selected.count == 1
                ? String(localized: "Delete Sticker Pack?")
                : String(localized: "Delete \(selected.count) Sticker Packs?")
            message =
                selected.count == 1
                ? String(localized: "This pack and its stickers will be removed from this iPhone.")
                : String(localized: "These packs and their stickers will be removed from this iPhone.")
            packs = selected
            isBulk = true
        }

        return DiguesAlertModel(
            title: title,
            message: message,
            layout: .automatic,
            actions: [
                .cancel(),
                DiguesAlertAction("Delete", style: .defaultDestructive) {
                    selection = []
                    if isBulk, !isSheet {
                        withAnimation { editMode = .inactive }
                    }
                    Task {
                        for pack in packs {
                            await library.remove(pack)
                            StickerPackInstall.shared.removed(packNamed: pack.name)
                        }
                    }
                },
            ]
        )
    }

    /// Delete and Share for the selected packs, floating over the list.
    private var selectionActions: some View {
        HStack {
            Button("Delete") {
                let packs = selectedPacks
                if !packs.isEmpty { deletePrompt = .bulk(packs) }
            }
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

    /// A key for a GIF service; empty uses the built-in one.
    /// Writes the keys that changed once typing pauses; each save waits for the one before so the newest key wins.
    private func saveKeys(after delay: Duration) {
        let previous = keySave
        previous?.cancel()
        let klipy = klipyKey
        let giphy = giphyKey
        keySave = Task {
            await previous?.value
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let saved = savedKeys, klipy != saved.klipy || giphy != saved.giphy else { return }
            let result = await Self.writeKeys(
                klipy: klipy == saved.klipy ? nil : klipy, giphy: giphy == saved.giphy ? nil : giphy)
            if result.klipy { savedKeys?.klipy = klipy }
            if result.giphy { savedKeys?.giphy = giphy }
            keySaveFailed = !(result.klipy && result.giphy)
        }
    }

    /// Nil means unchanged; a skipped key counts as saved.
    @concurrent private static func writeKeys(klipy: String?, giphy: String?) async -> (klipy: Bool, giphy: Bool) {
        (klipy.map { PrivacyPreferences.setKlipyKey($0) } ?? true, giphy.map { PrivacyPreferences.setGiphyKey($0) } ?? true)
    }

    private func keyField(_ service: String, text: Binding<String>, label: LocalizedStringKey) -> some View {
        HStack(spacing: 16) {
            // Both names are laid out so the two fields start at the same place at any text size.
            ZStack(alignment: .leading) {
                ForEach(["KLIPY", "GIPHY"], id: \.self) { name in
                    Text(verbatim: name).opacity(name == service ? 1 : 0)
                }
            }
            .foregroundStyle(theme.list.primaryText)
            .accessibilityHidden(true)
            SecureField("Built-In", text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(Text(label))
        }
        .font(DiguesTypography.listRowTitle)
    }

    private var quickReactionRow: some View {
        let value =
            quickReactionEnabled
            ? (quickReactionEmoji.isEmpty ? ReactionUsage.quickDefault : quickReactionEmoji)
            : String(localized: "Off")
        return SettingsValueRow(title: "Quick Reaction", value: value)
    }

    private var animatedEmojiRow: some View {
        let name = library.animatedEmojiPack
        return SettingsValueRow(
            title: "Animated Emoji", value: largeEmoji ? name ?? String(localized: "Off") : String(localized: "Off"))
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
            Button("Delete") { deletePrompt = .single(pack) }
                .tint(theme.list.destructive)
        }
    }
}

/// Reads the library in `body`, so packs that finish loading after the push still appear.
private struct AnimatedEmojiChoiceView: View {
    private let library = StickerLibrary.shared

    var body: some View {
        // The chosen pack stays listed even if it no longer qualifies, so the checkmark matches what chats show.
        let packs = library.packs.filter { StickerLibrary.isAnimatedEmojiPack($0) || $0.name == library.animatedEmojiPack }
            .map(\.name)
        SettingsChoiceView(
            title: "Animated Emoji", choices: Array(0...packs.count),
            selected: { library.animatedEmojiPack.flatMap { packs.firstIndex(of: $0) }.map { $0 + 1 } ?? 0 },
            label: { $0 == 0 ? String(localized: "Off") : packs[$0 - 1] },
            footer: packs.isEmpty ? "No sticker pack supports animated emoji yet. Compatible packs appear here" : nil,
            pick: { library.setAnimatedEmojiPack($0 == 0 ? nil : packs[$0 - 1]) })
    }
}
