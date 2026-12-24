import Chatmail
import SwiftUI

/// The attachment kinds Storage lists for review, one per row of its On This iPhone section.
enum StorageKind: CaseIterable {
    case media, audio, files, apps

    var title: LocalizedStringKey {
        switch self {
        case .media: "Photos and Videos"
        case .audio: "Audio"
        case .files: "Files"
        case .apps: "Apps"
        }
    }

    /// Core viewtypes for get_chat_media (up to three).
    var viewtypes: [String] {
        switch self {
        case .media: ["Image", "Gif", "Video"]
        case .audio: ["Voice", "Audio"]
        case .files: ["File"]
        case .apps: ["Webxdc"]
        }
    }

    var usage: KeyPath<StorageUsage, Int64> {
        switch self {
        case .media: \.media
        case .audio: \.voice
        case .files: \.files
        case .apps: \.apps
        }
    }
}

/// One file on this iPhone and every message that shares it: core stores a forwarded file once.
struct StorageItem: Identifiable {
    let message: ChatMessage
    let chatName: String
    let messageIds: [Int]
    var id: Int { message.id }
    var bytes: Int64 { message.fileBytes ?? 0 }
}

/// One kind of attachment in the active profile, largest first, outside Saved Messages and the device chat.
@MainActor @Observable final class StorageItems {
    let kind: StorageKind
    /// nil until the first load.
    private(set) var items: [StorageItem]?
    private(set) var loadFailed = false
    var error: String?
    private let client: any CoreClient
    private let accountId: Int
    @ObservationIgnored private let loader = Coalescer()
    /// Bumped by a delete, so a load that started before it can't bring the deleted items back.
    @ObservationIgnored private var revision = 0
    /// Cleared when the screen goes, so a long load stops between batches.
    @ObservationIgnored var isShown = true

    init(client: any CoreClient, accountId: Int, kind: StorageKind) {
        self.client = client
        self.accountId = accountId
        self.kind = kind
    }

    func load() async {
        await loader.run { await self.fetch() }.value
    }

    private func fetch() async {
        let started = revision
        let types = kind.viewtypes.map(Optional.some) + Array(repeating: nil as String?, count: 3 - kind.viewtypes.count)
        do {
            let ids = try await client.request(
                "get_chat_media", [accountId, nil as Int?, types[0], types[1], types[2]], as: [Int].self)
            var messages: [ChatMessage] = []
            for start in stride(from: 0, to: ids.count, by: 200) where isShown {
                let found = try await client.getMessages(
                    accountId: accountId, messageIds: Array(ids[start..<min(start + 200, ids.count)]))
                messages += found.values.compactMap { if case .message(let message) = $0 { message } else { nil } }
            }
            let entries =
                messages.isEmpty
                ? [:]
                : try await client.getChatlistItemsByEntries(accountId: accountId, entries: Array(Set(messages.map(\.chatId))))
            guard revision == started, isShown else { return }
            items = Self.reviewable(
                messages, chats: entries.compactMapValues { if case .chat(let chat) = $0 { chat } else { nil } })
            loadFailed = false
        } catch {
            // The list keeps what it showed.
            if revision == started { loadFailed = true }
        }
    }

    /// Messages deleted or changed elsewhere (another device, the deletion timer) reload the list.
    func handle(_ event: CoreEvent) {
        guard event.contextId == accountId else { return }
        switch event.kind {
        case .msgsChanged, .unknown("MsgDeleted"): loader.run { await self.fetch() }
        default: break
        }
    }

    /// Files on this iPhone, largest first. A file also kept by Saved Messages, the device chat or a chat that didn't load
    /// stays out, since deleting the rest would free nothing.
    nonisolated static func reviewable(_ messages: [ChatMessage], chats: [Int: ChatListItem]) -> [StorageItem] {
        let byFile = Dictionary(grouping: messages.filter { $0.file != nil && ($0.fileBytes ?? 0) > 0 }) { $0.file ?? "" }
        return byFile.values.compactMap { shared -> StorageItem? in
            guard shared.allSatisfy({ chats[$0.chatId].map { !$0.isSelfTalk && !$0.isDeviceTalk } ?? false }),
                let newest = shared.max(by: { $0.id < $1.id }), let chat = chats[newest.chatId]
            else { return nil }
            return StorageItem(message: newest, chatName: chat.name, messageIds: shared.map(\.id).sorted())
        }
        .sorted { ($0.bytes, $0.id) > ($1.bytes, $1.id) }
    }

    /// Deletes the selected files' messages here, on the server and on the other devices.
    func delete(_ ids: Set<Int>) async -> Bool {
        let messageIds = (items ?? []).filter { ids.contains($0.id) }.flatMap(\.messageIds)
        guard !messageIds.isEmpty else { return false }
        revision += 1
        do {
            try await client.deleteMessages(accountId: accountId, messageIds: messageIds)
        } catch {
            self.error = error.localizedDescription
            // Core may have deleted some before failing: show what is left to retry.
            await load()
            return false
        }
        // A load that read core while the delete ran must not bring the rows back.
        revision += 1
        error = nil
        items?.removeAll { ids.contains($0.id) }
        return true
    }
}

/// Storage → one kind: select items and delete their messages.
struct StorageItemsView: View {
    let settings: DataStorageSettings
    @State private var store: StorageItems
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<Int>()
    @State private var confirming = false
    @State private var deleting = false
    @Environment(\.diguesTheme) private var theme
    @Environment(AppModel.self) private var model

    init(settings: DataStorageSettings, kind: StorageKind) {
        self.settings = settings
        _store = State(initialValue: StorageItems(client: settings.client, accountId: settings.accountId, kind: kind))
    }

    private var isEmpty: Bool { store.items?.isEmpty ?? true }
    private var selected: [StorageItem] { (store.items ?? []).filter { selection.contains($0.id) } }
    private var allSelected: Bool {
        guard let items = store.items, !items.isEmpty else { return false }
        return items.allSatisfy { selection.contains($0.id) }
    }
    private var navigationTitle: LocalizedStringKey {
        guard editMode.isEditing else { return store.kind.title }
        let count = selected.count
        return count == 0 ? "Select Items" : "\(count) Selected"
    }

    var body: some View {
        List(selection: $selection) {
            Group {
                if let error = store.error {
                    Section { Text(verbatim: error).foregroundStyle(theme.list.destructive) }
                }
                if let items = store.items, !items.isEmpty {
                    Section {
                        ForEach(items) { item in
                            StorageItemRow(
                                item: item,
                                kind: store.kind,
                                isLocked: ChatLockPreferences.isLocked(
                                    accountId: settings.accountId, chatId: item.message.chatId))
                        }
                    } footer: {
                        Text(
                            "Largest first. Deleting removes the whole message from this iPhone and your other devices. Saved Messages aren't listed. Freed space may take up to an hour to appear"
                        )
                    }
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .overlay {
            if store.items == nil {
                if store.loadFailed {
                    ContentUnavailableView("Couldn't Load Items", systemImage: "exclamationmark.triangle")
                } else {
                    ProgressView()
                }
            } else if isEmpty {
                ContentUnavailableView(
                    "Nothing to Delete", systemImage: "tray", description: Text("Saved Messages and stickers aren't listed"))
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .environment(\.editMode, $editMode)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(editMode.isEditing)
        .toolbar {
            if !isEmpty {
                if editMode.isEditing {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(allSelected ? "Deselect All" : "Select All") {
                            selection = allSelected ? [] : Set((store.items ?? []).map(\.id))
                        }
                        .disabled(deleting)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editMode.isEditing ? "Cancel" : "Select") {
                        withAnimation {
                            editMode = editMode.isEditing ? .inactive : .active
                            selection = []
                        }
                    }
                    .disabled(deleting)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editMode.isEditing {
                let picked = selected
                let enabled = !picked.isEmpty && !deleting
                Button {
                    confirming = true
                } label: {
                    if picked.isEmpty {
                        Text("Delete")
                    } else {
                        HStack(spacing: 0) {
                            Text("Delete \(picked.count) Items")
                            Text(verbatim: " · " + picked.map(\.bytes).reduce(0, +).formatted(.byteCount(style: .file)))
                        }
                    }
                }
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.destructive.opacity(enabled ? 1 : 0.4))
                .padding(.horizontal, 20)
                .frame(minHeight: 48)
                .diguesGlassPill(interactive: enabled)
                .disabled(!enabled)
                .padding(.bottom, 8)
            }
        }
        .onChange(of: isEmpty) { _, empty in if empty { editMode = .inactive } }
        .alert(Text("Delete \(selected.count) Items?"), isPresented: $confirming) {
            Button("Delete", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "These messages and their attachments will be deleted from this iPhone, the server, and your other devices. The people you chat with keep their copy. This can't be undone."
            )
        }
        .refreshable { await store.load() }
        .task {
            store.isShown = true
            await store.load()
        }
        .onDisappear { store.isShown = false }
        .background {
            if let events = model.session?.events {
                Color.clear.coreEvents(events) { [store] event in store.handle(event) }
            }
        }
    }

    private func delete() {
        let ids = selection
        deleting = true
        Task {
            if await store.delete(ids) {
                selection = []
                withAnimation { editMode = .inactive }
                await settings.measureUsage()
            }
            deleting = false
        }
    }
}

/// Thumbnail or icon, chat, date and size.
private struct StorageItemRow: View {
    let item: StorageItem
    let kind: StorageKind
    let isLocked: Bool
    @State private var entry: BubbleImageCache.Entry?
    @Environment(\.diguesTheme) private var theme

    init(item: StorageItem, kind: StorageKind, isLocked: Bool) {
        self.item = item
        self.kind = kind
        self.isLocked = isLocked
        _entry = State(
            initialValue: (!isLocked && kind == .media) ? item.message.file.flatMap(BubbleImageCache.cached) : nil)
    }

    private var icon: String {
        switch item.message.viewType {
        case "Voice": "waveform"
        case "Audio": "music.note"
        case "Webxdc": "square.grid.2x2.fill"
        default: "doc.fill"
        }
    }

    private var detail: String {
        let date = item.message.date.formatted(date: .abbreviated, time: .omitted)
        guard !isLocked, kind == .files || kind == .apps || item.message.viewType == "Audio",
            let name = item.message.fileName
        else {
            return date
        }
        return "\(date) · \(name)"
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isLocked ? Color.gray.opacity(0.18) : (kind == .media ? Color.gray.opacity(0.15) : theme.accent))
                .frame(width: 40, height: 40)
                .overlay {
                    if isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(theme.list.secondaryText)
                    } else if kind == .media {
                        if item.message.isSpoiler {
                            MediaSpoilerCover(
                                file: item.message.file, isVideo: item.message.viewType == "Video",
                                concealment: item.message.mediaConcealment, isRevealed: false, isViewed: false,
                                needsDownload: false, showsViewedPill: false, animatesDust: false,
                                iconSize: 22, symbolSize: 10)
                        } else if let image = BubbleImageCache.entry(entry, for: item.message.file)?.image {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    } else {
                        Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(.white)
                    }
                }
                .clipShape(.rect(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if !isLocked, item.message.viewType == "Video", !item.message.isSpoiler {
                        Image(systemName: "play.fill").font(.system(size: 10)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.5), radius: 2).padding(3)
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.chatName).font(DiguesTypography.contactName)
                    .foregroundStyle(theme.list.primaryText).lineLimit(1)
                Text(verbatim: detail).font(DiguesTypography.contactSubtitle)
                    .foregroundStyle(theme.list.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(item.bytes.formatted(.byteCount(style: .file)))
                .font(DiguesTypography.listRowDetail).foregroundStyle(theme.list.secondaryText)
                .lineLimit(1).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
        .task(id: item.message.file) {
            guard !isLocked, kind == .media, let file = item.message.file, BubbleImageCache.entry(entry, for: file) == nil
            else { return }
            let loaded = await BubbleImageCache.load(file, isVideo: item.message.viewType == "Video")
            guard !Task.isCancelled, item.message.file == file else { return }
            entry = loaded
        }
    }
}
