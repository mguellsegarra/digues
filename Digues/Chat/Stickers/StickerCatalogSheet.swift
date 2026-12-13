import Chatmail
import SwiftUI

struct StickerCatalogTarget: Identifiable {
    let message: ChatMessage
    let catalog: StickerCatalog
    var id: Int { message.id }
}

/// Native sticker catalog browser: floating glass search bar + close button, vertical list of packs with 5 animated
/// preview stickers each, and one-tap Add/Update wired to the bot's standard webxdc status update protocol.
struct StickerCatalogSheet: View {
    enum RowStatus: Equatable {
        case add
        case update
        case adding
        case added
        case tryLater
    }

    let session: CoreSession
    let actions: ChatActions

    @State private var currentMessage: ChatMessage
    @State private var currentCatalog: StickerCatalog
    @State private var checkedForUpdate = false
    @State private var query = ""
    @State private var previewsByEntry: [String: [StickerPackInstall.Preview]] = [:]
    @State private var loadingEntries: Set<String> = []
    @State private var botHave: [String: Int] = [:]
    @State private var popularRank: [String] = []
    @State private var addingIds: Set<String> = []
    @State private var tryLaterIds: Set<String> = []
    @State private var timeoutTasks: [String: Task<Void, Never>] = [:]
    @State private var lastSerial = 0
    @State private var replaced = false
    @State private var notice: String?
    @State private var peek = StickerPeek()
    @State private var ownedSheet: StickerPack?
    @State private var historySheet: ChatMessage?
    @State private var previewSheet: StickerCatalog.Entry?
    @State private var openingRowId: String?
    @FocusState private var searchFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    private let library = StickerLibrary.shared

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var orderedEntries: [StickerCatalog.Entry] {
        guard !popularRank.isEmpty else { return currentCatalog.entries }
        let order = Dictionary(popularRank.enumerated().map { ($1, $0) }) { first, _ in first }
        let featured = currentCatalog.entries.filter(\.isFeatured)
        let rest = currentCatalog.entries.filter { !$0.isFeatured }.sorted {
            (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max)
        }
        return featured + rest
    }

    init(message: ChatMessage, catalog: StickerCatalog, session: CoreSession, actions: ChatActions) {
        self.session = session
        self.actions = actions
        _currentMessage = State(initialValue: message)
        _currentCatalog = State(initialValue: catalog)
    }

    private var filteredEntries: [StickerCatalog.Entry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return orderedEntries }
        return orderedEntries.filter { $0.matches(query: trimmed) }
    }

    private var bannerText: String? {
        if replaced {
            return String(localized: "A newer Sticker Catalog is in this chat. Open that one instead.")
        }
        return notice
    }

    var body: some View {
        ZStack(alignment: .top) {
            theme.list.plainBackground.ignoresSafeArea()
            scrollList
            topHeader
        }
        .safeAreaInset(edge: .bottom) {
            if let bannerText {
                Text(bannerText)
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
            await checkForNewerCatalog()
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
        .sheet(item: $previewSheet) { entry in
            CatalogEntryPreviewSheet(
                entry: entry,
                previews: previewsByEntry[entry.id] ?? [],
                cachePrefix: "\(cachePrefix)\(entry.id)/",
                status: status(for: entry),
                replaced: replaced,
                onAction: { tapAction(entry) }
            )
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
    }

    private var cachePrefix: String { "catalog/\(actions.accountId)/\(currentMessage.id)/" }

    private var topHeader: some View {
        HStack(spacing: 8) {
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
                .submitLabel(.search)
                .focused($searchFocused)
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
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(alignment: .top) {
            LinearGradient(
                stops: [
                    .init(color: theme.list.plainBackground, location: 0),
                    .init(color: theme.list.plainBackground.opacity(0.92), location: 0.7),
                    .init(color: theme.list.plainBackground.opacity(0), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }

    private var scrollList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                let entries = filteredEntries
                if entries.isEmpty {
                    Text("No stickers found")
                        .font(DiguesTypography.chatListPreview)
                        .foregroundStyle(theme.list.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 72)
                } else if !isSearching, entries.contains(where: \.isFeatured), entries.contains(where: { !$0.isFeatured }) {
                    let featured = entries.filter(\.isFeatured)
                    let rest = entries.filter { !$0.isFeatured }
                    sectionHeader("Featured")
                    ForEach(Array(featured.enumerated()), id: \.element.id) { index, entry in
                        row(entry, showsTopSeparator: index > 0)
                            .task(id: entry.id) { await ensurePreviews(for: entry) }
                    }
                    sectionHeader("All Packs")
                    ForEach(Array(rest.enumerated()), id: \.element.id) { index, entry in
                        compactRow(entry, showsTopSeparator: index > 0)
                            .task(id: entry.id) { await ensurePreviews(for: entry) }
                    }
                } else {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if entry.isFeatured {
                            row(entry, showsTopSeparator: index > 0)
                                .task(id: entry.id) { await ensurePreviews(for: entry) }
                        } else {
                            compactRow(entry, showsTopSeparator: index > 0)
                                .task(id: entry.id) { await ensurePreviews(for: entry) }
                        }
                    }
                }
            }
            .padding(.top, 64)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(theme.list.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }

    private func compactRow(_ entry: StickerCatalog.Entry, showsTopSeparator: Bool) -> some View {
        let rowStatus = status(for: entry)
        let firstPreview = previewsByEntry[entry.id]?.first
        return VStack(spacing: 0) {
            if showsTopSeparator {
                Rectangle()
                    .fill(theme.list.separator)
                    .frame(height: 1 / displayScale)
                    .padding(.horizontal, 16)
            }
            HStack(alignment: .center, spacing: 12) {
                Group {
                    if let firstPreview {
                        switch firstPreview.content {
                        case .image(let image):
                            Image(uiImage: image).resizable().scaledToFit()
                        case .lottie(let data):
                            LottieStickerView(path: "\(cachePrefix)\(entry.id)/\(firstPreview.id)", motion: .grid, packed: data)
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(theme.list.secondaryText.opacity(0.08))
                    }
                }
                .frame(width: 52, height: 52)
                .accessibilityHidden(true)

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
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture { openRow(entry) }
        }
    }

    private func row(_ entry: StickerCatalog.Entry, showsTopSeparator: Bool) -> some View {
        let rowStatus = status(for: entry)
        let rowPreviews = previewsByEntry[entry.id]
        return VStack(spacing: 0) {
            if showsTopSeparator {
                Rectangle()
                    .fill(theme.list.separator)
                    .frame(height: 1 / displayScale)
                    .padding(.horizontal, 16)
            }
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
        .disabled(replaced || status == .adding || status == .tryLater)
        .accessibilityLabel(pillAccessibilityLabel(for: entry, status: status))
    }

    private func pillTitle(for status: RowStatus) -> LocalizedStringKey {
        switch status {
        case .add: "ADD"
        case .update: "UPDATE"
        case .adding: "ADD"
        case .added: "ADDED"
        case .tryLater: "TRY LATER"
        }
    }

    private func pillForeground(for status: RowStatus) -> Color {
        switch status {
        case .add, .update: .white
        case .added, .adding: theme.accent
        case .tryLater: theme.list.secondaryText
        }
    }

    private func pillBackground(for status: RowStatus) -> Color {
        switch status {
        case .add, .update: theme.accent
        case .added, .adding: theme.accent.opacity(0.16)
        case .tryLater: theme.list.secondaryText.opacity(0.16)
        }
    }

    private func pillAccessibilityLabel(for entry: StickerCatalog.Entry, status: RowStatus) -> String {
        switch status {
        case .add: String(localized: "Add \(entry.title)")
        case .update: String(localized: "Update \(entry.title)")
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
        let owned = library.packs.contains { $0.name == entry.packTitle }
        if owned, let haveRev = botHave[entry.id] {
            if haveRev < entry.rev { return .update }
            return .added
        }
        if !entry.isSplitPart, owned { return .added }
        return .add
    }

    private func preloadInitialRows() async {
        guard let file = currentMessage.file else { return }
        let initial = Array(currentCatalog.entries.prefix(8))
        guard !initial.isEmpty else { return }
        for entry in initial { loadingEntries.insert(entry.id) }
        let loaded = await StickerCatalogStore.loadPreviews(for: initial, file: file)
        for entry in initial { loadingEntries.remove(entry.id) }
        guard !Task.isCancelled else { return }
        for (id, items) in loaded { previewsByEntry[id] = items }
    }

    private func ensurePreviews(for entry: StickerCatalog.Entry) async {
        guard previewsByEntry[entry.id] == nil, let file = currentMessage.file, loadingEntries.insert(entry.id).inserted else {
            return
        }
        defer { loadingEntries.remove(entry.id) }
        let items = await StickerCatalogStore.loadPreviews(for: entry, file: file)
        guard !Task.isCancelled else { return }
        previewsByEntry[entry.id] = items
    }

    private func checkForNewerCatalog() async {
        guard !checkedForUpdate, !replaced else { return }
        checkedForUpdate = true
        let payload = StickerCatalogStore.checkUpdateJSON()
        _ = try? await session.client.request(
            "send_webxdc_status_update", [actions.accountId, currentMessage.id, payload, nil as String?],
            as: CoreNull.self)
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
            if let have = payload.have {
                for (id, rev) in have { botHave[id] = rev }
            }
            if let rank = payload.rank, !rank.isEmpty {
                popularRank = rank
            }
            if let queued = payload.queued {
                for id in queued where addingIds.contains(id) {
                    timeoutTasks[id]?.cancel()
                    timeoutTasks[id] = nil
                }
            }
            if let later = payload.later {
                for id in later where addingIds.contains(id) {
                    addingIds.remove(id)
                    tryLaterIds.insert(id)
                    notice =
                        payload.reason == "paused"
                        ? String(localized: "Sending is paused for now. Try again later.")
                        : String(localized: "Too many requests right now. Try again later.")
                    scheduleTryLaterClear(for: id)
                }
            }
            if let sent = payload.sent {
                for id in sent {
                    if let entry = currentCatalog.entries.first(where: { $0.id == id }) {
                        botHave[id] = max(botHave[id] ?? 0, entry.rev)
                    }
                }
            }
            if let failed = payload.failed {
                for id in failed { clearAdding(id) }
            }
            if payload.replaced == true { replaced = true }
        }
    }

    private func tapAction(_ entry: StickerCatalog.Entry) {
        let current = status(for: entry)
        if current == .added {
            openRow(entry)
            return
        }
        guard !replaced, current == .add || current == .update else { return }
        notice = nil
        tryLaterIds.remove(entry.id)
        addingIds.insert(entry.id)
        Task { await requestOrInstall(entry) }
    }

    private func requestOrInstall(_ entry: StickerCatalog.Entry) async {
        // Install straight from chat history if this chat already holds the pack at the current revision.
        let ref = StickerPackRef(pack: entry.id, part: entry.id, number: nil, botInvite: nil)
        if let local = await StickerPackInstall.findPackMessage(
            accountId: actions.accountId, chatId: currentMessage.chatId, ref: ref, packTitle: entry.packTitle,
            client: session.client),
            let file = local.file,
            let pack = try? await StickerPackInstall.pack(file: file),
            pack.revision >= max(1, entry.rev)
        {
            await installPackMessage(local, matching: entry)
            return
        }
        guard !Task.isCancelled, let payload = StickerCatalogStore.getUpdateJSON(packId: entry.id) else {
            clearAdding(entry.id)
            return
        }
        do {
            _ = try await session.client.request(
                "send_webxdc_status_update", [actions.accountId, currentMessage.id, payload, nil as String?],
                as: CoreNull.self)
            scheduleTimeout(for: entry.id)
        } catch {
            // The bot request could not be queued; return the button to its idle state.
            clearAdding(entry.id)
            DiguesHaptics.error()
        }
    }

    private func inspectIncomingMessage(messageId: Int) async {
        guard let incoming = try? await session.client.getMessage(accountId: actions.accountId, messageId: messageId),
            (incoming.downloadState ?? "Done") == "Done",
            let file = incoming.file
        else { return }
        guard !Task.isCancelled else { return }

        if messageId > currentMessage.id, StickerCatalogStore.isCandidate(fileName: incoming.fileName),
            let newer = await StickerCatalogStore.catalog(file: file)
        {
            guard !Task.isCancelled, incoming.id > currentMessage.id else { return }
            let previousPrefix = cachePrefix
            currentMessage = incoming
            currentCatalog = newer
            replaced = false
            notice = nil
            lastSerial = 0
            previewsByEntry.removeAll()
            loadingEntries.removeAll()
            LottieSticker.dropFrames(keysStartingWith: previousPrefix)
            await preloadInitialRows()
            await pullUpdates()
            return
        }

        guard !addingIds.isEmpty, StickerPackInstall.isPack(incoming.fileName),
            let pack = try? await StickerPackInstall.pack(file: file)
        else { return }
        guard !Task.isCancelled else { return }
        guard
            let entry = currentCatalog.entries.first(where: {
                addingIds.contains($0.id) && (pack.id == $0.id || (!$0.isSplitPart && pack.name == $0.packTitle))
            })
        else { return }
        await installPackMessage(incoming, matching: entry)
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
            switch outcome {
            case .added, .updated:
                botHave[entry.id] = max(botHave[entry.id] ?? 0, entry.rev)
                DiguesHaptics.success()
            case .failed:
                DiguesHaptics.error()
            }
        } else {
            clearAdding(entry.id)
            botHave[entry.id] = max(botHave[entry.id] ?? 0, entry.rev)
            DiguesHaptics.success()
        }
    }

    private func openRow(_ entry: StickerCatalog.Entry) {
        guard openingRowId == nil else { return }
        if let owned = library.packs.first(where: { $0.name == entry.packTitle }) {
            ownedSheet = owned
            return
        }
        openingRowId = entry.id
        Task {
            defer { if openingRowId == entry.id { openingRowId = nil } }
            let ref = StickerPackRef(pack: entry.id, part: entry.id, number: nil, botInvite: nil)
            if let found = await StickerPackInstall.findPackMessage(
                accountId: actions.accountId, chatId: currentMessage.chatId, ref: ref, packTitle: entry.packTitle,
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
            await ensurePreviews(for: entry)
            guard !Task.isCancelled else { return }
            previewSheet = entry
        }
    }

    private func clearAdding(_ id: String) {
        addingIds.remove(id)
        timeoutTasks[id]?.cancel()
        timeoutTasks[id] = nil
    }

    private func scheduleTimeout(for id: String) {
        timeoutTasks[id]?.cancel()
        timeoutTasks[id] = Task {
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard addingIds.contains(id) else { return }
            addingIds.remove(id)
            timeoutTasks[id] = nil
            notice = String(localized: "No answer. Close this and send /stickers in the chat.")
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

/// Preview sheet for a catalog pack not yet received in this chat: shows its 5 preview stickers and the Add button.
private struct CatalogEntryPreviewSheet: View {
    let entry: StickerCatalog.Entry
    let previews: [StickerPackInstall.Preview]
    let cachePrefix: String
    let status: StickerCatalogSheet.RowStatus
    let replaced: Bool
    let onAction: () -> Void
    @Environment(\.dismiss) private var dismiss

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
                    ForEach(previews) { item in
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay {
                                switch item.content {
                                case .lottie(let packed):
                                    LottieStickerView(path: "\(cachePrefix)\(item.id)", motion: .grid, packed: packed)
                                        .padding(4)
                                case .image(let image):
                                    Image(uiImage: image).resizable().scaledToFit().padding(4)
                                }
                            }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)

                if entry.count > previews.count {
                    Text("\(previews.count) of \(entry.count) stickers. Add the pack to see them all.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                }
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                onAction()
                dismiss()
            } label: {
                Text(buttonLabel)
            }
            .buttonStyle(.primary)
            .disabled(replaced || status == .adding || status == .tryLater)
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var buttonLabel: LocalizedStringKey {
        switch status {
        case .add: "Add \(entry.count) Stickers"
        case .update: "Update \(entry.count) Stickers"
        case .adding: "Adding…"
        case .added: "Added"
        case .tryLater: "Try Later"
        }
    }
}
