import Chatmail
import SwiftUI

struct StickerCatalogTarget: Identifiable {
    let message: ChatMessage
    let catalog: StickerCatalog
    var id: Int { message.id }
}

/// Native view of a sticker catalog from the bot: local search, suggestion chips, Top rich rows with animated 5-strips,
/// All Stickers compact rows with animated covers and local Lucky shuffle, plus one-tap Add.
struct StickerCatalogSheet: View {
    enum RowStatus: Equatable {
        case add
        case adding
        case added
        case tryLater
    }

    let session: CoreSession
    let actions: ChatActions

    @State private var currentMessage: ChatMessage
    @State private var currentCatalog: StickerCatalog
    @State private var restEntries: [StickerCatalog.Entry]
    @State private var query: String
    @State private var previewsByEntry: [String: [StickerPackInstall.Preview]] = [:]
    @State private var coverByEntry: [String: StickerPackInstall.Preview] = [:]
    @State private var loadingEntries: Set<String> = []
    @State private var loadingCovers: Set<String> = []
    @State private var addingIds: Set<String> = []
    /// Packs with a `{get}` on its way, for Add or to show them: asked once until they arrive, time out or fail.
    @State private var fetchingIds: Set<String> = []
    /// Packs asked from the bot, kept across catalog swaps so a pack arriving later is still installed.
    @State private var requestedEntries: [String: StickerCatalog.Entry] = [:]
    @State private var tryLaterIds: Set<String> = []
    @State private var timeoutTasks: [String: Task<Void, Never>] = [:]
    @State private var lastSerial = 0
    @State private var notice: String?
    @State private var idleScrollPosition = ScrollPosition(y: 0)
    @State private var searchScrollPosition = ScrollPosition(edge: .top)
    @State private var savedIdleOffsetY: CGFloat = 0
    @State private var isRestoringIdleScroll = false
    @State private var peek = StickerPeek()
    @State private var ownedSheet: StickerPack?
    @State private var historySheet: ChatMessage?
    @State private var fetchedPack: FetchedPack?
    @State private var openingRowId: String?
    @FocusState private var searchFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    private let library = StickerLibrary.shared

    nonisolated private static let headerInset: CGFloat = 68

    init(message: ChatMessage, catalog: StickerCatalog, session: CoreSession, actions: ChatActions) {
        self.session = session
        self.actions = actions
        _currentMessage = State(initialValue: message)
        _currentCatalog = State(initialValue: catalog)
        _restEntries = State(
            initialValue: catalog.initialView == .lucky ? StickerCatalog.shuffled(catalog.restEntries) : catalog.restEntries)
        _query = State(initialValue: catalog.searchText)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !trimmedQuery.isEmpty }

    var body: some View {
        ZStack(alignment: .top) {
            theme.list.plainBackground.ignoresSafeArea()
            if isSearching {
                searchContent
            } else {
                idleList
            }
            topHeader
        }
        .onChange(of: isSearching) { wasSearching, nowSearching in
            if wasSearching, !nowSearching, savedIdleOffsetY > 0 {
                isRestoringIdleScroll = true
                idleScrollPosition = ScrollPosition(y: savedIdleOffsetY)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let notice {
                Text(notice)
                    .font(DiguesFont(size: 13, weight: .semibold))
                    .foregroundStyle(theme.list.plainBackground)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(theme.list.primaryText, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .task {
            await library.reload().value
            guard !Task.isCancelled else { return }
            await preloadInitialRows()
            await pullUpdates()
        }
        .coreEvents(session.events) { event in
            guard event.contextId == actions.accountId else { return }
            if event.kind == .unknown("WebxdcStatusUpdate"), event.msgId == nil || event.msgId == currentMessage.id {
                Task { await pullUpdates() }
            } else if event.kind == .incomingMsg || event.kind == .msgsChanged,
                event.chatId == currentMessage.chatId, let msgId = event.msgId, msgId > 0
            {
                Task { await inspectIncomingMessage(messageId: msgId) }
            }
        }
        .onDisappear {
            peek.close()
            for task in timeoutTasks.values { task.cancel() }
            timeoutTasks.removeAll()
            LottieSticker.dropFrames(keysStartingWith: cachePrefix)
        }
        .sheet(item: $ownedSheet) { OwnedStickerPackSheet(pack: $0, actions: actions) }
        .sheet(item: $historySheet) { StickerPackSheet(message: $0, actions: actions) }
        .sheet(item: $fetchedPack) { fetched in
            if let message = fetchedPack?.message, fetchedPack?.id == fetched.id {
                StickerPackSheet(message: message, actions: actions)
            } else {
                StickerPackLoadingSheet(entry: fetched.entry)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
    }

    private var cachePrefix: String { "catalog/\(actions.accountId)/\(currentMessage.id)/" }

    private var topHeader: some View {
        HStack(spacing: 8) {
            if currentCatalog.isFullIndex {
                searchField
            } else {
                headerTitle
                    .font(DiguesTypography.stageTitle)
                    .foregroundStyle(theme.list.primaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.list.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.pressDim)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(alignment: .top) {
            LinearGradient(
                stops: [
                    .init(color: theme.list.plainBackground, location: 0),
                    .init(color: theme.list.plainBackground.opacity(0.92), location: 0.75),
                    .init(color: theme.list.plainBackground.opacity(0), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }

    /// Smaller shelves show their title where the full index has its search field.
    @ViewBuilder private var headerTitle: some View {
        if isSearching {
            Text(verbatim: "“\(trimmedQuery)”")
        } else if !currentCatalog.topEntries.isEmpty {
            Text("Top Stickers")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(theme.chrome.searchPlaceholder)
                .accessibilityHidden(true)
            TextField(
                "", text: $query,
                prompt: Text("Search for stickers").foregroundStyle(theme.chrome.searchPlaceholder)
            )
            .font(DiguesTypography.listRowTitle)
            .foregroundStyle(theme.list.primaryText)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($searchFocused)
            .submitLabel(.search)
            .onSubmit { searchFocused = false }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(theme.chrome.searchPlaceholder)
                }
                .buttonStyle(.pressDim)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var idleList: some View {
        let topEntries = currentCatalog.topEntries
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !currentCatalog.suggest.isEmpty {
                    suggestionChips
                        .padding(.bottom, 16)
                }
                if !topEntries.isEmpty, currentCatalog.isFullIndex {
                    Text("Top Stickers")
                        .font(DiguesTypography.stageTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)

                }
                if !topEntries.isEmpty {
                    ForEach(Array(topEntries.enumerated()), id: \.element.id) { index, entry in
                        richRow(entry, showsTopSeparator: index > 0)
                            .task(id: "\(currentMessage.id)/\(entry.id)") { await ensurePreviews(for: entry) }
                    }
                }
                if !restEntries.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("All Stickers")
                            .font(DiguesTypography.stageTitle)
                            .foregroundStyle(theme.list.primaryText)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button("Lucky") {
                            shuffleAllStickers()
                        }
                        .font(DiguesTypography.compactButton)
                        .foregroundStyle(theme.accent)
                        .buttonStyle(.pressDim)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, topEntries.isEmpty ? 0 : 24)
                    .padding(.bottom, 4)

                    ForEach(Array(restEntries.enumerated()), id: \.element.id) { index, entry in
                        compactRow(entry, showsTopSeparator: index > 0)
                            .task(id: "\(currentMessage.id)/\(entry.id)") { await ensureCover(for: entry) }
                    }
                }
            }
            .padding(.top, Self.headerInset)
            .padding(.bottom, 20)
        }
        .scrollPosition($idleScrollPosition)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, newOffset in
            if !isSearching, !isRestoringIdleScroll { savedIdleOffsetY = newOffset }
        }
        .task {
            guard isRestoringIdleScroll else { return }
            let target = savedIdleOffsetY
            await Task.yield()
            idleScrollPosition.scrollTo(y: target)
            isRestoringIdleScroll = false
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private var searchContent: some View {
        let results = currentCatalog.search(trimmedQuery)
        if results.isEmpty {
            VStack(spacing: 6) {
                Text("No packs match “\(trimmedQuery)”.")
                    .font(DiguesTypography.stickerCatalogTitle)
                    .foregroundStyle(theme.list.secondaryText)
                Text("Try an emoji or a shorter word.")
                    .font(DiguesTypography.chatListPreview)
                    .foregroundStyle(theme.list.secondaryText)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, Self.headerInset)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, entry in
                        compactRow(entry, showsTopSeparator: index > 0)
                            .task(id: "\(currentMessage.id)/\(entry.id)") { await ensureCover(for: entry) }
                    }
                }
                .padding(.top, Self.headerInset)
                .padding(.bottom, 20)
            }
            .scrollPosition($searchScrollPosition)
            .onChange(of: trimmedQuery) { _, _ in
                searchScrollPosition.scrollTo(edge: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
    }

    private var suggestionChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(currentCatalog.suggest, id: \.self) { chip in
                    Button {
                        query = chip
                    } label: {
                        Text(verbatim: chip)
                            .font(DiguesTypography.panelTab)
                            .foregroundStyle(theme.list.primaryText)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(theme.list.secondaryText.opacity(0.10), in: .capsule)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressDim)
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    private func shuffleAllStickers() {
        withAnimation(DiguesMotion.standardSpring) {
            restEntries = StickerCatalog.shuffled(restEntries)
        }
    }

    private func separator(_ shows: Bool) -> some View {
        Rectangle()
            .fill(shows ? theme.list.separator : .clear)
            .frame(height: shows ? 1 / displayScale : 0)
            .padding(.horizontal, 16)
    }

    private func richRow(_ entry: StickerCatalog.Entry, showsTopSeparator: Bool) -> some View {
        let rowStatus = status(for: entry)
        let rowPreviews = previewsByEntry[entry.id]
        return VStack(spacing: 0) {
            separator(showsTopSeparator)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(DiguesTypography.stickerCatalogTitle)
                            .foregroundStyle(theme.list.primaryText)
                            .lineLimit(1)
                        Text("\(entry.count) stickers")
                            .font(DiguesTypography.chatListPreview)
                            .foregroundStyle(theme.list.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    actionPill(for: entry, status: rowStatus)
                }

                previewStrip(for: entry, previews: rowPreviews)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture { openRow(entry) }
        }
    }

    private func compactRow(_ entry: StickerCatalog.Entry, showsTopSeparator: Bool) -> some View {
        let rowStatus = status(for: entry)
        let cover = coverByEntry[entry.id] ?? previewsByEntry[entry.id]?.first
        return VStack(spacing: 0) {
            separator(showsTopSeparator)
            HStack(alignment: .center, spacing: 12) {
                Group {
                    if let cover {
                        let key = "\(cachePrefix)\(entry.id)/\(cover.id)"
                        stickerCell(cover, key: key, motion: .grid)
                            .stickerPeek(peek, id: key) {
                                StickerPeek.Sticker(
                                    id: key, emoji: cover.emoji,
                                    view: AnyView(stickerCell(cover, key: key, motion: .chat))
                                ) {
                                    openRow(entry)
                                }
                            }
                    } else {
                        StickerSkeletonView()
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(DiguesTypography.stickerCatalogTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(1)
                    Text("\(entry.count) stickers")
                        .font(DiguesTypography.chatListPreview)
                        .foregroundStyle(theme.list.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                actionPill(for: entry, status: rowStatus)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 72)
            .contentShape(Rectangle())
            .onTapGesture { openRow(entry) }
        }
    }

    private func actionPill(for entry: StickerCatalog.Entry, status: RowStatus) -> some View {
        Button {
            tapAction(entry)
        } label: {
            Group {
                if status == .adding {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(theme.accent)
                } else {
                    Text(pillTitle(for: status))
                        .font(DiguesTypography.stickerCatalogButton)
                }
            }
            .foregroundStyle(pillForeground(for: status))
            .padding(.horizontal, 16)
            .frame(minWidth: 64, minHeight: 28)
            .background(pillBackground(for: status), in: .capsule)
        }
        .buttonStyle(.pressDim)
        .disabled(status == .adding || status == .tryLater)
        .accessibilityLabel(pillAccessibilityLabel(for: entry, status: status))
    }

    private func pillTitle(for status: RowStatus) -> LocalizedStringKey {
        switch status {
        case .add: "ADD"
        case .adding: "ADD"
        case .added: "ADDED"
        case .tryLater: "TRY LATER"
        }
    }

    private func pillForeground(for status: RowStatus) -> Color {
        switch status {
        case .add: .white
        case .added, .adding: theme.accent
        case .tryLater: theme.list.secondaryText
        }
    }

    private func pillBackground(for status: RowStatus) -> Color {
        switch status {
        case .add: theme.accentFill
        case .added, .adding: theme.accent.opacity(0.16)
        case .tryLater: theme.list.secondaryText.opacity(0.16)
        }
    }

    private func pillAccessibilityLabel(for entry: StickerCatalog.Entry, status: RowStatus) -> String {
        switch status {
        case .add: String(localized: "Add \(entry.title)")
        case .adding: String(localized: "Adding \(entry.title)")
        case .added: String(localized: "\(entry.title) added")
        case .tryLater: String(localized: "Try \(entry.title) later")
        }
    }

    private func previewStrip(for entry: StickerCatalog.Entry, previews: [StickerPackInstall.Preview]?) -> some View {
        let count = min(StickerCatalogStore.maxPreviewsPerEntry, max(1, entry.preview.count))
        return HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { index in
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 75, maxHeight: 75)
                    .overlay {
                        if let previews, index < previews.count {
                            let item = previews[index]
                            let key = "\(cachePrefix)\(entry.id)/\(item.id)"
                            stickerCell(item, key: key, motion: .grid)
                                .stickerPeek(peek, id: key) {
                                    StickerPeek.Sticker(
                                        id: key, emoji: item.emoji,
                                        view: AnyView(stickerCell(item, key: key, motion: .chat))
                                    ) {
                                        openRow(entry)
                                    }
                                }
                        } else {
                            StickerSkeletonView()
                        }
                    }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private func stickerCell(
        _ preview: StickerPackInstall.Preview, key: String, motion: LottieStickerView.Motion
    ) -> some View {
        switch preview.content {
        case .lottie(let packed):
            LottieStickerView(path: key, motion: motion, packed: packed)
        case .image(let image):
            Image(uiImage: image).resizable().scaledToFit()
        }
    }

    private func status(for entry: StickerCatalog.Entry) -> RowStatus {
        if addingIds.contains(entry.id) { return .adding }
        if tryLaterIds.contains(entry.id) { return .tryLater }
        if library.packs.contains(where: { $0.name == entry.packTitle }) { return .added }
        return .add
    }

    private func preloadInitialRows() async {
        guard let file = currentMessage.file else { return }
        let initial = currentCatalog.topEntries
        guard !initial.isEmpty else { return }
        for entry in initial { loadingEntries.insert(entry.id) }
        let loaded = await StickerCatalogStore.loadPreviews(for: initial, file: file)
        // A newer catalog took over meanwhile: its own loads own `loadingEntries` now.
        guard currentMessage.file == file else { return }
        for entry in initial { loadingEntries.remove(entry.id) }
        guard !Task.isCancelled else { return }
        for (id, items) in loaded { previewsByEntry[id] = items }
    }

    private func ensurePreviews(for entry: StickerCatalog.Entry) async {
        guard previewsByEntry[entry.id] == nil, let file = currentMessage.file, loadingEntries.insert(entry.id).inserted else {
            return
        }
        let items = await StickerCatalogStore.loadPreviews(for: entry, file: file)
        guard currentMessage.file == file else { return }
        loadingEntries.remove(entry.id)
        guard !Task.isCancelled else { return }
        previewsByEntry[entry.id] = items
    }

    private func ensureCover(for entry: StickerCatalog.Entry) async {
        guard coverByEntry[entry.id] == nil, previewsByEntry[entry.id]?.first == nil, let file = currentMessage.file,
            loadingCovers.insert(entry.id).inserted
        else { return }
        let item = await StickerCatalogStore.loadCover(for: entry, file: file)
        guard currentMessage.file == file else { return }
        loadingCovers.remove(entry.id)
        guard !Task.isCancelled, let item else { return }
        coverByEntry[entry.id] = item
    }

    private func pullUpdates() async {
        let messageId = currentMessage.id
        guard
            let json = try? await session.client.request(
                "get_webxdc_status_updates", [actions.accountId, messageId, lastSerial], as: String.self)
        else { return }
        guard !Task.isCancelled, currentMessage.id == messageId else { return }
        let updates = StickerCatalogStore.decodeUpdates(json)
        for update in updates {
            if update.serial > lastSerial { lastSerial = update.serial }
            guard let payload = update.payload else { continue }
            if let queued = payload.queued {
                for id in queued where fetchingIds.contains(id) {
                    // Keep a bounded delivery timeout so a queued pack that never arrives cannot spin forever.
                    scheduleTimeout(for: id, seconds: 180)
                }
            }
            if let later = payload.later {
                for id in later where fetchingIds.contains(id) {
                    requestEnded(id)
                    tryLaterIds.insert(id)
                    notice =
                        payload.reason == "paused"
                        ? String(localized: "Sending is paused for now. Try again later.")
                        : String(localized: "Too many requests right now. Try again later.")
                    scheduleTryLaterClear(for: id)
                }
            }
            if let failed = payload.failed {
                for id in failed where fetchingIds.contains(id) { requestEnded(id) }
            }
        }
    }

    /// Replaces the catalog on screen when the bot sends a newer one (e.g. after `/top` in chat).
    private func swap(to message: ChatMessage, catalog: StickerCatalog, previews: [String: [StickerPackInstall.Preview]]) {
        guard message.id > currentMessage.id else { return }
        let previousPrefix = cachePrefix
        currentMessage = message
        currentCatalog = catalog
        restEntries = catalog.initialView == .lucky ? StickerCatalog.shuffled(catalog.restEntries) : catalog.restEntries
        query = catalog.searchText
        notice = nil
        lastSerial = 0
        previewsByEntry = previews
        coverByEntry.removeAll()
        loadingEntries.removeAll()
        loadingCovers.removeAll()
        isRestoringIdleScroll = false
        savedIdleOffsetY = 0
        LottieSticker.dropFrames(keysStartingWith: previousPrefix)
        idleScrollPosition.scrollTo(edge: .top)
        searchScrollPosition.scrollTo(edge: .top)
        Task { await pullUpdates() }
    }

    private func inspectIncomingMessage(messageId: Int) async {
        guard let incoming = try? await session.client.getMessage(accountId: actions.accountId, messageId: messageId),
            !incoming.isOutgoing, incoming.fromId == currentMessage.fromId,
            (incoming.downloadState ?? "Done") == "Done"
        else { return }
        guard !Task.isCancelled else { return }

        guard let file = incoming.file else { return }

        if messageId > currentMessage.id, StickerCatalogStore.isCandidate(fileName: incoming.fileName),
            let newer = await StickerCatalogStore.catalog(file: file)
        {
            let previews = await StickerCatalogStore.loadPreviews(for: newer.topEntries, file: file)
            guard !Task.isCancelled, incoming.id > currentMessage.id else { return }
            swap(to: incoming, catalog: newer, previews: previews)
            return
        }

        // A pack whose loading sheet was closed still clears its `{get}` when it arrives.
        let waiting =
            Array(requestedEntries.values) + (fetchedPack.map { [$0.entry] } ?? [])
            + currentCatalog.entries.filter { fetchingIds.contains($0.id) }
        guard !waiting.isEmpty, StickerPackInstall.isPack(incoming.fileName),
            let pack = try? await StickerPackInstall.pack(file: file)
        else { return }
        guard !Task.isCancelled, let entry = waiting.first(where: { $0.matches(pack) }) else { return }
        fetchingIds.remove(entry.id)
        // A split pack shows the part that arrives first; the sheet reads one pack message.
        if fetchedPack?.id == entry.id, fetchedPack?.message == nil {
            await StickerPackInstall.shared.load(
                accountId: actions.accountId, chatId: incoming.chatId, messageId: incoming.id, file: incoming.file,
                library: library)
            guard !Task.isCancelled else { return }
            if fetchedPack?.id == entry.id, fetchedPack?.message == nil,
                StickerPackInstall.shared.state(accountId: actions.accountId, messageId: incoming.id)?.pack != nil
            {
                fetchedPack?.message = incoming
            }
        }
        // Every part of a split pack arrives as its own message; each one is added, but only after an Add.
        guard requestedEntries[entry.id] != nil else { return }
        await installPackMessage(incoming, matching: entry)
    }

    // MARK: Packs

    private func tapAction(_ entry: StickerCatalog.Entry) {
        let current = status(for: entry)
        if current == .added {
            openRow(entry)
            return
        }
        guard current == .add else { return }
        notice = nil
        tryLaterIds.remove(entry.id)
        addingIds.insert(entry.id)
        requestedEntries[entry.id] = entry
        Task { await requestOrInstall(entry) }
    }

    private func requestOrInstall(_ entry: StickerCatalog.Entry) async {
        // Install straight from chat history if this chat already holds the whole pack at the current revision.
        if let local = await StickerPackInstall.findPackMessage(
            accountId: actions.accountId, chatId: currentMessage.chatId, ref: entry.ref, packTitle: entry.packTitle,
            client: session.client),
            let file = local.file,
            let pack = try? await StickerPackInstall.pack(file: file),
            pack.revision >= max(1, entry.rev), pack.stickers.count >= entry.count
        {
            await installPackMessage(local, matching: entry)
            return
        }
        guard !Task.isCancelled else {
            clearAdding(entry.id)
            return
        }
        await requestPack(entry)
    }

    /// Sends `{get}` unless one is already on its way; its arrival is matched in `inspectIncomingMessage`.
    private func requestPack(_ entry: StickerCatalog.Entry) async {
        guard fetchingIds.insert(entry.id).inserted else { return }
        guard let payload = StickerCatalogStore.getUpdateJSON(packId: entry.id) else {
            requestEnded(entry.id)
            return
        }
        do {
            _ = try await session.client.request(
                "send_webxdc_status_update", [actions.accountId, currentMessage.id, payload, nil as String?],
                as: CoreNull.self)
            scheduleTimeout(for: entry.id)
        } catch {
            // The bot request could not be queued; the button goes back to idle and a waiting sheet closes.
            requestEnded(entry.id)
            DiguesHaptics.error()
        }
    }

    private func installPackMessage(_ packMessage: ChatMessage, matching entry: StickerCatalog.Entry) async {
        await StickerPackInstall.shared.load(
            accountId: actions.accountId, chatId: packMessage.chatId, messageId: packMessage.id, file: packMessage.file,
            library: library)
        guard !Task.isCancelled else { return }
        if let task = StickerPackInstall.shared.install(
            accountId: actions.accountId, chatId: packMessage.chatId, messageId: packMessage.id, file: packMessage.file,
            into: library)
        {
            let outcome = await task.value
            guard !Task.isCancelled else { return }
            clearAdding(entry.id)
            if library.packs.first(where: { $0.name == entry.packTitle })?.stickers.count ?? 0 >= entry.count {
                requestedEntries[entry.id] = nil
            }
            switch outcome {
            case .added, .updated: DiguesHaptics.success()
            case .failed: DiguesHaptics.error()
            }
        } else {
            clearAdding(entry.id)
            requestedEntries[entry.id] = nil
            DiguesHaptics.success()
        }
    }

    private func openRow(_ entry: StickerCatalog.Entry) {
        guard openingRowId == nil, fetchedPack == nil else { return }
        if let owned = library.packs.first(where: { $0.name == entry.packTitle }) {
            ownedSheet = owned
            return
        }
        openingRowId = entry.id
        Task {
            defer { if openingRowId == entry.id { openingRowId = nil } }
            if let found = await StickerPackInstall.findPackMessage(
                accountId: actions.accountId, chatId: currentMessage.chatId, ref: entry.ref, packTitle: entry.packTitle,
                client: session.client)
            {
                await StickerPackInstall.shared.load(
                    accountId: actions.accountId, chatId: found.chatId, messageId: found.id, file: found.file,
                    library: library)
                guard !Task.isCancelled else { return }
                if StickerPackInstall.shared.state(accountId: actions.accountId, messageId: found.id)?.pack != nil {
                    historySheet = found
                    return
                }
            }
            guard !Task.isCancelled else { return }
            if tryLaterIds.contains(entry.id) {
                notice = String(localized: "Too many requests right now. Try again later.")
                return
            }
            // Shown right away with reserved cells; the pack message replaces it in place when the bot sends it.
            fetchedPack = FetchedPack(entry: entry)
            await requestPack(entry)
        }
    }

    /// The `{get}` ended without a pack: idle button, and a sheet still waiting for it closes.
    private func requestEnded(_ id: String) {
        fetchingIds.remove(id)
        // An Add whose request failed or timed out no longer installs a pack that turns up later.
        requestedEntries[id] = nil
        clearAdding(id)
        if fetchedPack?.id == id, fetchedPack?.message == nil { fetchedPack = nil }
    }

    private func clearAdding(_ id: String) {
        addingIds.remove(id)
        timeoutTasks[id]?.cancel()
        timeoutTasks[id] = nil
    }

    private func scheduleTimeout(for id: String, seconds: Int = 60) {
        timeoutTasks[id]?.cancel()
        timeoutTasks[id] = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard fetchingIds.contains(id) else { return }
            requestEnded(id)
            notice = String(localized: "No answer. Try again later.")
        }
    }

    private func scheduleTryLaterClear(for id: String) {
        timeoutTasks[id]?.cancel()
        timeoutTasks[id] = Task {
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            tryLaterIds.remove(id)
            timeoutTasks[id] = nil
        }
    }
}

private struct FetchedPack: Identifiable {
    let entry: StickerCatalog.Entry
    var message: ChatMessage?
    var id: String { entry.id }
}

/// `StickerPackSheet` while the bot sends the pack: same header, grid and button, with a cell reserved per sticker.
private struct StickerPackLoadingSheet: View {
    let entry: StickerCatalog.Entry

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(entry.title).font(DiguesTypography.navTitle)
                Text("\(entry.count) Stickers").font(DiguesTypography.navSubtitle).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
                    ForEach(0..<max(entry.count, 1), id: \.self) { _ in
                        Color.clear.aspectRatio(1, contentMode: .fit).overlay { StickerSkeletonView().padding(4) }
                    }
                }
                .padding(12)
            }
            .scrollIndicators(.hidden)
            .accessibilityHidden(true)
        }
        .stickerSheetFooter {
            Button {
            } label: {
                Text("Add \(entry.count) Stickers")
            }
            .buttonStyle(StickerActionButtonStyle())
            .disabled(true)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
