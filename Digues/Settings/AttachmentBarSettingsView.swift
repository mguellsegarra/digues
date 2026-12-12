import Chatmail
import SwiftUI
import UniformTypeIdentifiers

/// Settings → General → Attachment Bar: the apps beside Gallery and File in the attachment sheet.
struct AttachmentBarSettingsView: View {
    let client: RPCClient
    let accountId: Int

    @Environment(\.diguesTheme) private var theme
    @State private var bar = AttachmentBar.shared

    var body: some View {
        List {
            Section {
                ForEach(bar.entries) { entry in
                    TabNavigationLink {
                        AttachmentBarIconView(entryId: entry.id)
                    } label: {
                        HStack(spacing: 12) {
                            AttachmentBarEntryIcon(entry: entry, size: 30)
                            Text(verbatim: entry.isPoll ? String(localized: "Poll") : entry.name)
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                                .lineLimit(1)
                        }
                    }
                }
                .onDelete { bar.remove(atOffsets: $0) }
                .onMove { bar.move(fromOffsets: $0, toOffset: $1) }
                if bar.entries.count < AttachmentBar.maxEntries {
                    TabNavigationLink {
                        AttachmentBarAddView(client: client, accountId: accountId)
                    } label: {
                        Text("Add App").font(DiguesTypography.listRowTitle).foregroundStyle(theme.accent)
                    }
                }
            } footer: {
                Text("Up to 3 apps. The first one sits next to Contact; the others come after App.")
            }
            Section {
                Button("Reset to Default") { bar.reset() }
                    .font(DiguesTypography.listRowTitle)
                    .disabled(bar.isDefault)
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Attachment Bar")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The icon a bar entry shows: the app's own, a symbol or an emoji.
struct AttachmentBarEntryIcon: View {
    let entry: AttachmentBar.Entry
    let size: CGFloat
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Group {
            switch entry.icon {
            case .symbol(let name): Image(systemName: name).font(.system(size: size * 0.7)).foregroundStyle(theme.accent)
            case .emoji(let emoji): Text(verbatim: emoji).font(.system(size: size * 0.75))
            case .app:
                if entry.isPoll {
                    Image(systemName: "chart.bar.fill").font(.system(size: size * 0.7)).foregroundStyle(theme.accent)
                } else {
                    WebxdcIcon(image: AttachmentBar.shared.iconImage(entry), name: entry.name, size: size)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Chooses what an entry's tab shows: the app's icon, a symbol from a short list, or an emoji.
private struct AttachmentBarIconView: View {
    let entryId: UUID

    @Environment(\.diguesTheme) private var theme
    @State private var bar = AttachmentBar.shared
    @State private var emoji = ""

    private static let symbols = [
        "chart.bar.fill", "checklist", "list.bullet", "calendar", "clock.fill", "star.fill", "heart.fill", "flag.fill",
        "bookmark.fill", "pencil", "paintbrush.fill", "book.fill", "graduationcap.fill", "lightbulb.fill",
        "puzzlepiece.fill", "gamecontroller.fill", "dice.fill", "music.note", "map.fill", "cart.fill",
        "questionmark.circle.fill", "bubble.left.and.bubble.right.fill", "person.2.fill", "trophy.fill",
    ]

    private var entry: AttachmentBar.Entry? { bar.entries.first { $0.id == entryId } }

    var body: some View {
        List {
            if let entry {
                Section {
                    Button {
                        emoji = ""
                        bar.setIcon(.app, for: entryId)
                    } label: {
                        HStack(spacing: 12) {
                            AttachmentBarEntryIcon(entry: entry.with(icon: .app), size: 30)
                            Text("App Icon").font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                            Spacer()
                            checkmark(entry.icon == .app)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(entry.icon == .app ? .isSelected : [])
                }
                Section("Emoji") {
                    TextField("Type an emoji", text: $emoji)
                        .font(DiguesTypography.listRowTitle)
                        .onChange(of: emoji) { _, text in
                            // Keeps only the last emoji typed, so the field always holds what the tab shows.
                            guard let last = text.last(where: \.isEmoji) else {
                                if !text.isEmpty { emoji = "" }
                                // Clearing the field gives the tab its app icon back.
                                if case .emoji = entry.icon { bar.setIcon(.app, for: entryId) }
                                return
                            }
                            if text != String(last) { emoji = String(last) }
                            bar.setIcon(.emoji(String(last)), for: entryId)
                        }
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                        ForEach(Self.symbols, id: \.self) { name in
                            let isOn = entry.icon == .symbol(name)
                            Button {
                                emoji = ""
                                bar.setIcon(.symbol(name), for: entryId)
                            } label: {
                                Image(systemName: name)
                                    .font(.system(size: 20))
                                    .foregroundStyle(isOn ? .white : theme.accent)
                                    .frame(width: 44, height: 44)
                                    .background(Circle().fill(isOn ? theme.accent : theme.accent.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Icon")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if case .emoji(let value) = entry?.icon { emoji = value } }
    }

    private func checkmark(_ isOn: Bool) -> some View {
        // Always laid out, so choosing another icon moves nothing.
        Image(systemName: "checkmark")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(theme.accent)
            .opacity(isOn ? 1 : 0)
            .accessibilityHidden(true)
    }
}

extension AttachmentBar.Entry {
    fileprivate func with(icon: Icon) -> Self {
        var entry = self
        entry.icon = icon
        return entry
    }
}

extension Character {
    fileprivate var isEmoji: Bool {
        unicodeScalars.contains { $0.properties.isEmojiPresentation }
            || (unicodeScalars.count > 1 && unicodeScalars.contains { $0.properties.isEmoji })
    }
}

/// Adds an app to the bar from any catalogue, without changing the one the App tab uses, or from a `.xdc` file.
private struct AttachmentBarAddView: View {
    let client: RPCClient
    let accountId: Int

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
        AppCatalogue.shared.customAddress == nil ? [.digues, .official, .store] : AppCatalogue.Source.allCases
    }

    private var shownApps: [AppCatalogue.App] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return (catalogue?.apps ?? []).filter {
            trimmed.isEmpty || $0.name.localizedStandardContains(trimmed) || $0.summary.localizedStandardContains(trimmed)
        }
    }

    var body: some View {
        List {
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
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Add App")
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
        case .official: String(localized: "Official")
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
                try await bar.add(
                    appId: app.appId, name: app.name, summary: app.summary,
                    fileName: app.fileURL?.lastPathComponent ?? "app.xdc", file: file, icon: icon)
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
                try await bar.add(
                    appId: "file:\(name)", name: name, summary: "", fileName: url.lastPathComponent, file: data,
                    icon: info.icon)
                guard !Task.isCancelled else { return }
                router?.pop()
            } catch {
                show(error)
            }
        }
    }

    private func show(_ failure: any Error) {
        switch failure {
        case is CancellationError: return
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
