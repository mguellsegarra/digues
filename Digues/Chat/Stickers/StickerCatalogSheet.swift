import Chatmail
import SwiftUI

struct StickerCatalogTarget: Identifiable {
    let message: ChatMessage
    let catalog: StickerCatalog
    var id: Int { message.id }
}

/// Native view of one sticker shelf from the bot: up to 10 packs with 5 animated preview stickers each, one-tap Add,
/// and a search field plus Top, Lucky and More that ask the bot for the next shelf, which replaces this one in place.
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
    @State private var query = ""
    @State private var previewsByEntry: [String: [StickerPackInstall.Preview]] = [:]
    @State private var loadingEntries: Set<String> = []
    @State private var addingIds: Set<String> = []
    /// Packs with a `{get}` on its way, for Add or to show them: asked once until they arrive, time out or fail.
    @State private var fetchingIds: Set<String> = []
    /// Packs asked from the bot, kept across shelf swaps so a pack arriving later is still installed.
    @State private var requestedEntries: [String: StickerCatalog.Entry] = [:]
    @State private var tryLaterIds: Set<String> = []
    @State private var timeoutTasks: [String: Task<Void, Never>] = [:]
    @State private var lastSerial = 0
    @State private var notice: String?
    @State private var shelfRequests: StickerShelfRequests
    @State private var shelfTimeout: Task<Void, Never>?
    @State private var scrollPosition = ScrollPosition(edge: .top)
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

    nonisolated private static let placeholderRows = 10
    /// A shelf holds up to 10 packs; older all-packs catalogs load the rest as rows appear.
    nonisolated private static let preloadRows = 10
    nonisolated private static let shelfTimeoutSeconds = 30

    init(message: ChatMessage, catalog: StickerCatalog, session: CoreSession, actions: ChatActions) {
        self.session = session
        self.actions = actions
        _currentMessage = State(initialValue: message)
        _currentCatalog = State(initialValue: catalog)
        _query = State(initialValue: catalog.searchText)
        _shelfRequests = State(initialValue: StickerShelfRequests(newestSeen: message.id))
    }

    var body: some View {
        ZStack(alignment: .top) {
            theme.list.plainBackground.ignoresSafeArea()
            scrollList
            topHeader
        }
        .safeAreaInset(edge: .bottom) {
            if let notice {
                Text(notice)
                    .font(.footnote.weight(.semibold))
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
                shelfRequests.saw(messageId: msgId)
                Task { await inspectIncomingMessage(messageId: msgId) }
            }
        }
        .onDisappear {
            peek.close()
            for task in timeoutTasks.values { task.cancel() }
            timeoutTasks.removeAll()
            shelfTimeout?.cancel()
            shelfTimeout = nil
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                searchField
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
            HStack(spacing: 8) {
                navButton("Top", systemImage: "chart.bar.fill", command: .top)
                navButton("Lucky", systemImage: "dice.fill", command: .lucky)
                if currentCatalog.shelf?.hasMore == true {
                    navButton("More", systemImage: "arrow.down", command: .more)
                }
            }
            .frame(height: 36)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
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
            .onSubmit { send(.search(query)) }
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

    private func navButton(_ title: LocalizedStringKey, systemImage: String, command: StickerShelfCommand) -> some View {
        Button {
            send(command)
        } label: {
            Label(title, systemImage: systemImage)
                .font(DiguesTypography.panelTab)
                .foregroundStyle(theme.list.primaryText)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .contentShape(Capsule())
        }
        .buttonStyle(.pressDim)
        .glassEffect(.regular.interactive(), in: .capsule)
        .disabled(shelfRequests.isPending)
    }

    private var scrollList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                shelfHeader
                if shelfRequests.isPending {
                    ForEach(0..<Self.placeholderRows, id: \.self) { index in
                        placeholderRow(showsTopSeparator: index > 0)
                    }
                } else {
                    ForEach(Array(currentCatalog.entries.enumerated()), id: \.element.id) { index, entry in
                        row(entry, showsTopSeparator: index > 0)
                            .task(id: entry.id) { await ensurePreviews(for: entry) }
                    }
                }
            }
            .padding(.top, 110)
            .padding(.bottom, 20)
        }
        .scrollPosition($scrollPosition)
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private var shelfHeader: some View {
        if let shelf = currentCatalog.shelf, shelfTitle(shelf) != nil || shelf.total != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let title = shelfTitle(shelf) {
                    Text(title)
                        .font(DiguesTypography.stageTitle)
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(2)
                }
                if let from = shelf.from, let to = shelf.to, let total = shelf.total {
                    Text("\(from)–\(to) of \(total)")
                        .font(DiguesTypography.chatListPreview)
                        .foregroundStyle(theme.list.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)
            .padding(.trailing, 16)
            .padding(.bottom, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }

    private func shelfTitle(_ shelf: StickerCatalog.Shelf) -> LocalizedStringKey? {
        switch shelf.kind {
        case .top: "Top Stickers"
        case .lucky: "Lucky Stickers"
        case .search: shelf.query.map { "Results for “\($0)”" }
        case nil: nil
        }
    }

    private func separator(_ shows: Bool) -> some View {
        Rectangle()
            .fill(shows ? theme.list.separator : .clear)
            .frame(height: shows ? 1 / displayScale : 0)
            .padding(.horizontal, 16)
    }

    private func row(_ entry: StickerCatalog.Entry, showsTopSeparator: Bool) -> some View {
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
                .padding(.leading, 14)
                .padding(.trailing, 16)

                previewStrip(for: entry, previews: rowPreviews)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .onTapGesture { openRow(entry) }
        }
    }

    /// Same geometry as `row`, so the list keeps its height while the next shelf is on its way.
    private func placeholderRow(showsTopSeparator: Bool) -> some View {
        VStack(spacing: 0) {
            separator(showsTopSeparator)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "Sticker pack title")
                            .font(DiguesTypography.stickerCatalogTitle)
                        Text(verbatim: "00 stickers")
                            .font(DiguesTypography.chatListPreview)
                    }
                    .lineLimit(1)
                    .redacted(reason: .placeholder)
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(theme.list.secondaryText.opacity(0.08))
                        .frame(width: 64, height: 28)
                }
                .padding(.leading, 14)
                .padding(.trailing, 16)

                HStack(spacing: 4) {
                    ForEach(0..<StickerCatalogStore.maxPreviewsPerEntry, id: \.self) { _ in
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 75, maxHeight: 75)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(theme.list.secondaryText.opacity(0.08))
                                    .padding(6)
                            }
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 4)
            }
            .padding(.vertical, 12)
        }
        .accessibilityHidden(true)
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
        case .add: theme.accent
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
                        }
                    }
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 4)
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
        let initial = Array(currentCatalog.entries.prefix(Self.preloadRows))
        guard !initial.isEmpty else { return }
        for entry in initial { loadingEntries.insert(entry.id) }
        let loaded = await StickerCatalogStore.loadPreviews(for: initial, file: file)
        // Another shelf took over meanwhile: its own loads own `loadingEntries` now.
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
            if let rawNotice = payload.notice {
                let text = String(StickerCatalogStore.clean(rawNotice).prefix(200))
                if !text.isEmpty, shelfRequests.noticeArrived() {
                    // The bot found no shelf for the pending command: the current one stays, with the bot's reason.
                    shelfTimeout?.cancel()
                    notice = text
                }
            }
        }
    }

    // MARK: Shelf commands

    private func send(_ command: StickerShelfCommand) {
        guard !shelfRequests.isPending, let payload = StickerCatalogStore.updateJSON(for: command),
            let generation = shelfRequests.send()
        else { return }
        searchFocused = false
        notice = nil
        withAnimation(DiguesMotion.standardSpring) { scrollPosition.scrollTo(edge: .top) }
        shelfTimeout?.cancel()
        shelfTimeout = Task {
            do { try await Task.sleep(for: .seconds(Self.shelfTimeoutSeconds)) } catch { return }
            guard shelfRequests.giveUp(generation) else { return }
            notice = String(localized: "No answer. Close this and send /top in the chat.")
        }
        let messageId = currentMessage.id
        Task {
            do {
                _ = try await session.client.request(
                    "send_webxdc_status_update", [actions.accountId, messageId, payload, nil as String?],
                    as: CoreNull.self)
            } catch {
                // The command never reached the bot: back to the shelf on screen, with the reason.
                guard shelfRequests.giveUp(generation) else { return }
                shelfTimeout?.cancel()
                notice = error.localizedDescription
                DiguesHaptics.error()
            }
        }
    }

    /// Shows a newer shelf with its first rows' previews already loaded, so placeholders turn straight into stickers.
    private func swap(to message: ChatMessage, catalog: StickerCatalog, previews: [String: [StickerPackInstall.Preview]]) {
        guard message.id > currentMessage.id else { return }
        let previousPrefix = cachePrefix
        currentMessage = message
        currentCatalog = catalog
        query = catalog.searchText
        notice = nil
        lastSerial = 0
        previewsByEntry = previews
        loadingEntries.removeAll()
        LottieSticker.dropFrames(keysStartingWith: previousPrefix)
        scrollPosition.scrollTo(edge: .top)
        Task { await pullUpdates() }
    }

    private func inspectIncomingMessage(messageId: Int) async {
        guard let incoming = try? await session.client.getMessage(accountId: actions.accountId, messageId: messageId),
            !incoming.isOutgoing, incoming.fromId == currentMessage.fromId,
            (incoming.downloadState ?? "Done") == "Done"
        else { return }
        guard !Task.isCancelled else { return }

        // Chat text from the bot never answers the sheet: a request with no shelf gets a `{notice}` instead.
        guard let file = incoming.file else { return }

        if messageId > currentMessage.id, StickerCatalogStore.isCandidate(fileName: incoming.fileName),
            let newer = await StickerCatalogStore.catalog(file: file)
        {
            let previews = await StickerCatalogStore.loadPreviews(
                for: Array(newer.entries.prefix(Self.preloadRows)), file: file)
            guard !Task.isCancelled, incoming.id > currentMessage.id, shelfRequests.shelfArrived(messageId: incoming.id)
            else { return }
            shelfTimeout?.cancel()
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
            notice = String(localized: "No answer. Close this and send /top in the chat.")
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
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.hidden)
            .accessibilityHidden(true)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
            } label: {
                Text("Loading Pack…")
            }
            .buttonStyle(.primary)
            .disabled(true)
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
