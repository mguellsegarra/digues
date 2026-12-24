import Chatmail
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Personalization → Attachment Bar: the apps beside Gallery and File in the attachment sheet.
struct AttachmentBarSettingsView: View {
    let client: RPCClient
    let accountId: Int

    @Environment(\.diguesTheme) private var theme
    @State private var bar = AttachmentBar.shared
    @State private var editMode = EditMode.inactive

    var body: some View {
        List {
            Group {
                Section {
                    ForEach(bar.entries) { entry in
                        TabNavigationLink {
                            AttachmentBarEntryView(client: client, accountId: accountId, entryId: entry.id)
                        } label: {
                            HStack(spacing: 12) {
                                AttachmentBarEntryIcon(entry: entry, isOn: true).foregroundStyle(theme.accent)
                                Text(verbatim: entry.displayName)
                                    .font(DiguesTypography.listRowTitle)
                                    .foregroundStyle(theme.list.primaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .onDelete { bar.remove(atOffsets: $0) }
                    .onMove { bar.move(fromOffsets: $0, toOffset: $1) }
                    // Always listed, so a delete never inserts a row while the deleted one animates out.
                    let isFull = bar.entries.count >= AttachmentBar.maxEntries
                    TabNavigationLink {
                        AttachmentBarAddView(client: client, accountId: accountId)
                    } label: {
                        Text("Add App").font(DiguesTypography.listRowTitle)
                            .foregroundStyle(isFull ? theme.list.secondaryText : theme.accent)
                    }
                    .disabled(isFull)
                } footer: {
                    Text("Up to 3 apps")
                }
                Section {
                    TabNavigationLink {
                        AppCatalogSettingsView(client: client, accountId: accountId)
                    } label: {
                        SettingsValueRow(title: "App Catalog", value: appCatalogValue)
                    }
                }
                Section {
                    Button("Reset to Default") { bar.reset() }
                        .font(DiguesTypography.listRowTitle)
                        .disabled(bar.isDefault)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Attachment Bar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !bar.entries.isEmpty { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
        }
        .environment(\.editMode, $editMode)
        .onChange(of: bar.entries.isEmpty) { _, isEmpty in if isEmpty { editMode = .inactive } }
    }

    private var appCatalogValue: String {
        switch AppCatalogue.shared.source {
        case .digues: "Digues"
        case .store: "xdc store"
        case .custom: String(localized: "Custom")
        }
    }
}

/// A bar app's icon as its tab draws it: the app's own (quieter while another tab is selected), a symbol or an emoji.
struct AttachmentBarEntryIcon: View {
    let entry: AttachmentBar.Entry
    let isOn: Bool

    var body: some View {
        Group {
            switch entry.icon {
            case .symbol(let name): Image(systemName: name).font(.system(size: 22))
            case .emoji(let emoji): Text(verbatim: emoji).font(.system(size: 22))
            case .app:
                if entry.isPoll {
                    Image(systemName: "chart.bar.fill").font(.system(size: 22))
                } else {
                    WebxdcIcon(image: AttachmentBar.shared.iconImage(entry), name: entry.name, size: 24)
                        .opacity(isOn ? 1 : 0.6)
                }
            }
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}

/// One app of the bar: a preview of its tab, one grid for its icon (the app's own, an emoji or a symbol), which app
/// it is, and removing it.
private struct AttachmentBarEntryView: View {
    let client: RPCClient
    let accountId: Int
    /// Follows the entry when "Change App" puts another app in its place.
    @State private var entryId: UUID

    @Environment(\.diguesTheme) private var theme
    @Environment(\.tabRouter) private var router
    @State private var bar = AttachmentBar.shared
    @State private var picksEmoji = false
    /// The bar as it was before Remove from Bar, so the screen stays drawn while it slides away.
    @State private var frozen: [AttachmentBar.Entry]?

    /// The poll's own `chart.bar.fill` is left out: for the poll it is already the first cell.
    private static let symbols = [
        "checklist", "list.bullet", "calendar", "clock.fill", "star.fill", "heart.fill", "flag.fill", "bookmark.fill",
        "pencil", "paintbrush.fill", "book.fill", "graduationcap.fill", "lightbulb.fill", "puzzlepiece.fill",
        "gamecontroller.fill", "dice.fill", "music.note", "map.fill", "cart.fill", "bubble.left.and.bubble.right.fill",
        "person.2.fill", "trophy.fill",
    ]

    init(client: RPCClient, accountId: Int, entryId: UUID) {
        self.client = client
        self.accountId = accountId
        _entryId = State(initialValue: entryId)
    }

    private var entries: [AttachmentBar.Entry] { frozen ?? bar.entries }
    private var entry: AttachmentBar.Entry? { entries.first { $0.id == entryId } }

    var body: some View {
        List {
            Group {
                if let entry {
                    Section {
                        preview(entry)
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }
                    Section {
                        TabNavigationLink {
                            AttachmentBarAddView(client: client, accountId: accountId, replacing: entryId) { entryId = $0 }
                        } label: {
                            LabeledContent {
                                Text(verbatim: entry.displayName).lineLimit(1)
                            } label: {
                                Text("App").foregroundStyle(theme.list.primaryText)
                            }
                            .font(DiguesTypography.listRowTitle)
                        }
                    }
                    Section("Icon") {
                        iconGrid(entry)
                    }
                    Section {
                        Button("Remove from Bar", role: .destructive) {
                            if let index = bar.entries.firstIndex(where: { $0.id == entryId }) {
                                frozen = bar.entries
                                bar.remove(atOffsets: [index])
                            }
                            router?.pop()
                        }
                        .font(DiguesTypography.listRowTitle)
                    }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle(entry.map { Text(verbatim: $0.displayName) } ?? Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picksEmoji) {
            ReactionPanel(top: ReactionUsage.top(), isOwn: { entry?.icon == .emoji($0) }) { emoji in
                bar.setIcon(.emoji(emoji), for: entryId)
                picksEmoji = false
            }
            .padding(.top, 12)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    /// This tab as the bar shows it, selected, between the tabs beside it in the bar.
    private func preview(_ entry: AttachmentBar.Entry) -> some View {
        let order = AttachmentSheet.Tab.order(entries: entries.map(\.id), contact: true, location: true, app: true)
        let index = order.firstIndex(of: .entry(entry.id)) ?? 0
        let cells = Array(order[max(index - 1, 0)...min(index + 1, order.count - 1)])
        // The width each tab gets in the full bar, so a name is cut where the bar cuts it.
        let scrolls = AttachmentTabBarLayout.scrolls(count: order.count)
        let width =
            scrolls
            ? AttachmentTabBarLayout.buttonWidth
            : (AttachmentTabBarLayout.staticWidth(count: order.count) - 6) / CGFloat(order.count)
        let spacing = scrolls ? AttachmentTabBarLayout.pitch - AttachmentTabBarLayout.buttonWidth : 0
        return HStack(spacing: spacing) {
            ForEach(cells, id: \.self) { tab in
                let isOn = tab == .entry(entry.id)
                AttachmentTabLabel(tab: tab, entries: entries, isOn: isOn, scrolls: scrolls)
                    .foregroundStyle(isOn ? theme.chrome.tabBarLabelSelected : theme.chrome.tabBarLabelUnselected)
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background { if isOn { Capsule().fill(theme.list.primaryText.opacity(0.08)) } }
            }
        }
        .padding(3)
        .frame(height: 62)
        .diguesGlassPill(.panel)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }

    /// One choice, one ring: the app's icon, an emoji, then the symbols.
    private func iconGrid(_ entry: AttachmentBar.Entry) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 8) {
            iconCell(isOn: entry.icon == .app, label: Text("App Icon")) {
                bar.setIcon(.app, for: entryId)
            } glyph: {
                AttachmentBarEntryIcon(entry: entry.with(icon: .app), isOn: true)
            }
            iconCell(isOn: entry.icon.emoji != nil, label: Text("Emoji"), value: entry.icon.emoji) {
                picksEmoji = true
            } glyph: {
                if let emoji = entry.icon.emoji {
                    Text(verbatim: emoji).font(.system(size: 22))
                } else {
                    Image(systemName: "face.smiling").font(.system(size: 20)).foregroundStyle(theme.list.secondaryText)
                }
            }
            ForEach(Self.symbols, id: \.self) { name in
                iconCell(isOn: entry.icon == .symbol(name)) {
                    bar.setIcon(.symbol(name), for: entryId)
                } glyph: {
                    Image(systemName: name).font(.system(size: 20))
                }
            }
        }
        .padding(.vertical, 8)
    }

    /// The ring sits in space every cell reserves, so choosing moves nothing.
    private func iconCell(
        isOn: Bool, label: Text? = nil, value: String? = nil, action: @escaping () -> Void,
        @ViewBuilder glyph: () -> some View
    ) -> some View {
        Button(action: action) {
            glyph()
                .foregroundStyle(theme.accent)
                .frame(width: 36, height: 36)
                .background(Circle().fill(theme.accent.opacity(0.12)))
                .frame(width: 44, height: 44)
                .overlay { if isOn { Circle().strokeBorder(theme.accent, lineWidth: 2) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(OptionalAccessibilityLabel(label: label, value: value))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Labels a cell whose glyph says nothing to VoiceOver; symbol cells keep the system's own label.
private struct OptionalAccessibilityLabel: ViewModifier {
    let label: Text?
    let value: String?

    func body(content: Content) -> some View {
        if let label {
            content.accessibilityLabel(label).accessibilityValue(value.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
        } else {
            content
        }
    }
}

extension AttachmentBar.Entry {
    fileprivate func with(icon: Icon) -> Self {
        var entry = self
        entry.icon = icon
        return entry
    }
}

extension AttachmentBar.Entry.Icon {
    fileprivate var emoji: String? {
        if case .emoji(let value) = self { value } else { nil }
    }
}

/// Adds an app to the bar from any catalogue, without changing the one the App tab uses, or from a `.xdc` file.
private struct AttachmentBarAddView: View {
    let client: RPCClient
    let accountId: Int
    /// The entry whose app this one replaces, in the same place; nil adds at the end.
    var replacing: UUID?
    var onAdded: (UUID) -> Void = { _ in }

    @Environment(\.diguesTheme) private var theme
    @Environment(\.tabRouter) private var router
    @State private var bar = AttachmentBar.shared
    @State private var source = AppCatalogue.shared.source
    @State private var catalogue: AppCatalogue?
    @State private var query = ""
    @State private var adding: String?
    @State private var showsFileImporter = false
    /// The add in flight; backing out cancels it, so it never lists the app or pops another screen.
    @State private var addTask: Task<Void, Never>?
    @State private var error: String?

    private var fetch: AppCatalogue.Fetch {
        let client = client
        let accountId = accountId
        return { url, maxBytes in
            try await ChatStore.fetch(url.absoluteString, account: accountId, client: client, maxBytes: maxBytes)
        }
    }

    private var sources: [AppCatalogue.Source] {
        AppCatalogue.shared.customAddress == nil ? [.digues, .store] : [.digues, .store, .custom]
    }

    private var shownApps: [AppCatalogue.App] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return (catalogue?.apps ?? []).filter {
            trimmed.isEmpty || $0.name.localizedStandardContains(trimmed) || $0.summary.localizedStandardContains(trimmed)
        }
    }

    var body: some View {
        List {
            Group {
                Section {
                    Button {
                        showsFileImporter = true
                    } label: {
                        Label("Choose File", systemImage: "doc")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.accent)
                    }
                } footer: {
                    Text("A .xdc app file from Files.")
                }
                Section {
                    TextField("Search apps", text: $query)
                        .font(DiguesFont(size: 17))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let catalogue, catalogue.apps != nil {
                        ForEach(shownApps) { app in
                            let isAdded = bar.contains(appId: app.appId)
                            Button {
                                add(app)
                            } label: {
                                HStack {
                                    CatalogueAppRow(app: app, fetch: fetch, catalogue: catalogue)
                                    if adding == app.appId { ProgressView() }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(isAdded)
                            .opacity(isAdded ? 0.4 : 1)
                            .accessibilityHint(isAdded ? Text("Already in the attachment bar") : Text(verbatim: ""))
                        }
                    } else if catalogue?.failed == true {
                        Button("Retry") { Task { await catalogue?.load(using: fetch) } }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } header: {
                    Menu {
                        Picker("Catalog", selection: $source) {
                            ForEach(sources, id: \.self) { source in
                                Text(sourceName(source)).tag(source)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(sourceName(source))
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                    .accessibilityLabel(Text("Catalog"))
                    .accessibilityValue(Text(sourceName(source)))
                    .textCase(nil)
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle(replacing == nil ? "Add App" : "Change App")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(adding != nil)
        .task(id: source) {
            let next = AppCatalogue(cacheDirectory: .cachesDirectory, base: AppCatalogue.base(for: source))
            catalogue = next
            await next.load(using: fetch)
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: [UTType(filenameExtension: "xdc") ?? .zip]) {
            guard case .success(let url) = $0 else { return }
            addFile(url)
        }
        .alert(
            "Couldn't Add App", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            if let error { Text(verbatim: error) }
        }
        .onDisappear { addTask?.cancel() }
    }

    private func sourceName(_ source: AppCatalogue.Source) -> String {
        switch source {
        case .digues: "Digues"
        case .store: "xdc store"
        case .custom: AppCatalogue.shared.customAddress?.host() ?? String(localized: "Custom")
        }
    }

    private func add(_ app: AppCatalogue.App) {
        guard adding == nil else { return }
        adding = app.appId
        let fetch = fetch
        addTask = Task {
            defer { adding = nil }
            do {
                // The poll needs no download: its native form finds its own file.
                let isPoll = app.appId == PollSchema.appId
                let file = isPoll ? Data() : try await download(app.fileURL, fetch)
                let icon = isPoll ? nil : try? await download(app.iconURL, fetch, limit: 1_000_000)
                try Task.checkCancellation()
                let id = try await bar.add(
                    appId: app.appId, name: app.name, summary: app.summary,
                    fileName: app.fileURL?.lastPathComponent ?? "app.xdc", file: file, icon: icon, replacing: replacing)
                // The bar has the new app either way; only the pop is skipped after backing out.
                onAdded(id)
                guard !Task.isCancelled else { return }
                router?.pop()
            } catch {
                show(error)
            }
        }
    }

    private func download(_ url: URL?, _ fetch: AppCatalogue.Fetch, limit: Int = AppCatalogue.maxAppBytes) async throws -> Data {
        guard let url else { throw URLError(.badURL) }
        return try await fetch(url, limit)
    }

    private func addFile(_ url: URL) {
        guard adding == nil else { return }
        adding = url.lastPathComponent
        addTask = Task {
            defer { adding = nil }
            guard let data = await Self.readFile(url), let info = await Self.inspect(data) else {
                if !Task.isCancelled { error = String(localized: "This file isn't a chat app.") }
                return
            }
            let name = info.name.isEmpty ? (url.lastPathComponent as NSString).deletingPathExtension : info.name
            do {
                try Task.checkCancellation()
                let id = try await bar.add(
                    appId: "file:\(name)", name: name, summary: "", fileName: url.lastPathComponent, file: data,
                    icon: info.icon, replacing: replacing)
                // The bar has the new app either way; only the pop is skipped after backing out.
                onAdded(id)
                guard !Task.isCancelled else { return }
                router?.pop()
            } catch {
                show(error)
            }
        }
    }

    private func show(_ failure: any Error) {
        switch failure {
        case is CancellationError, AttachmentBar.AddError.missingTarget: return
        case is AttachmentBar.AddError:
            error = String(localized: "This app is already in the attachment bar, or the bar is full.")
        case is CocoaError:
            // Writing to disk failed.
            error = failure.localizedDescription
        default:
            // The download through core failed.
            error = String(localized: "Check your connection and try again.")
        }
    }

    /// At most the app size limit is read, whatever the file claims.
    @concurrent private static func readFile(_ url: URL) async -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: AppCatalogue.maxAppBytes + 1), data.count <= AppCatalogue.maxAppBytes
        else { return nil }
        return data
    }

    @concurrent private static func inspect(_ data: Data) async -> XdcArchive.Info? { XdcArchive.read(data) }
}
