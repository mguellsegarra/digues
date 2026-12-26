import Chatmail
import CryptoKit
import Foundation
import SwiftUI

/// Per-profile store for Chat Folders, tab ordering, folder tags display, and opt-in iCloud Drive sync.
@MainActor @Observable
final class ChatFolderStore {
    let accountId: Int
    /// Profile email/relay address used to key the synced file across devices; nil until known.
    private(set) var profileAddress: String?

    private(set) var folders: [ChatFolder] = [] {
        didSet { updateColoredFolders() }
    }
    private(set) var tabOrder: [ChatFolderTabId] = [.allChats] {
        didSet { updateColoredFolders() }
    }
    /// Folders with a tag color, in tab order. Kept ready because `tags(for:)` runs for every row of every page.
    private var coloredFolders: [ChatFolder] = []
    var showFolderTags: Bool = false {
        didSet {
            guard showFolderTags != oldValue, !suppressSave else { return }
            persist()
        }
    }

    /// Opt-in iCloud Drive synchronization for this profile's folders.
    var syncWithICloud: Bool {
        didSet {
            guard syncWithICloud != oldValue else { return }
            defaults.set(syncWithICloud, forKey: Self.iCloudSyncKey(accountId))
            if syncWithICloud {
                startCloudSync()
            } else {
                stopCloudQuery()
                cloudStatus = .off
            }
        }
    }

    enum CloudStatus: Equatable, Sendable {
        case off
        case syncing
        case synced(Date)
        case unavailable
        case failed(String)
    }

    private(set) var cloudStatus: CloudStatus = .off
    private(set) var updatedAt: Date = .distantPast

    private let defaults: UserDefaults
    private let localDirectory: URL
    private let cloudDirectoryProvider: @Sendable () -> URL?
    private var suppressSave = false
    private let localWrites = Coalescer()
    private let cloudWork = Coalescer()
    /// A local edit made over a cloud copy we have read, waiting to be pushed.
    private var editPending = false
    private var metadataQuery: NSMetadataQuery?
    private var queryObservers: [NSObjectProtocol] = []

    init(
        accountId: Int,
        profileAddress: String? = nil,
        defaults: UserDefaults = .standard,
        localDirectory: URL = ChatFolderStore.defaultLocalDirectory(),
        cloudDirectoryProvider: @escaping @Sendable () -> URL? = ChatFolderStore.defaultCloudDirectory
    ) {
        self.accountId = accountId
        self.profileAddress = profileAddress
        self.defaults = defaults
        self.localDirectory = localDirectory
        self.cloudDirectoryProvider = cloudDirectoryProvider
        self.syncWithICloud = defaults.bool(forKey: Self.iCloudSyncKey(accountId))
        // No cloud sync here: SwiftUI builds throwaway copies of @State stores; the owning view calls `syncNow()`.
        loadLocalSync()
    }

    // A started iCloud query outlives its last reference unless it is stopped.
    isolated deinit { stopCloudQuery() }

    func updateProfileAddress(_ address: String?) {
        let cleaned = address?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let cleaned, !cleaned.isEmpty, cleaned != profileAddress else { return }
        profileAddress = cleaned
    }

    static func iCloudSyncKey(_ accountId: Int) -> String { "chatFolders.iCloudSync.\(accountId)" }

    static func forget(accountId: Int, in defaults: UserDefaults, localDirectory: URL = defaultLocalDirectory()) {
        defaults.removeObject(forKey: iCloudSyncKey(accountId))
        let file = localDirectory.appendingPathComponent("folders-\(accountId).json")
        try? FileManager.default.removeItem(at: file)
    }

    nonisolated static func defaultLocalDirectory() -> URL {
        let base =
            (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ChatFolders", isDirectory: true)
    }

    nonisolated static func defaultCloudDirectory() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("ChatFolders", isDirectory: true)
    }

    // MARK: Derived state

    /// Always includes `.allChats` and every folder in `folders`, with no duplicates or orphans.
    var orderedTabs: [ChatFolderTabId] {
        Self.normalizedOrder(tabOrder, folders: folders)
    }

    var hasFolders: Bool { !folders.isEmpty }

    var availableRecommended: [RecommendedChatFolder] {
        let used = Set(folders.compactMap(\.presetKey))
        return RecommendedChatFolder.allCases.filter { !used.contains($0.rawValue) }
    }

    func folder(id: UUID) -> ChatFolder? {
        folders.first { $0.id == id }
    }

    func filteredRows(
        from rows: [ChatListStore.Row], archivedChats: [ChatListItem] = [], for tab: ChatFolderTabId
    ) -> [ChatListStore.Row] {
        switch tab {
        case .allChats:
            return rows
        case .folder(let id):
            guard let folder = folder(id: id) else { return rows }
            var matched: [ChatListItem] = []
            var seen = Set<Int>()
            for row in rows {
                guard let chat = row.chat, folder.matches(chat), seen.insert(chat.id).inserted else { continue }
                matched.append(chat)
            }
            for chat in archivedChats where folder.matches(chat) && seen.insert(chat.id).inserted {
                matched.append(chat)
            }
            matched.sort { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return (lhs.lastUpdated ?? 0) > (rhs.lastUpdated ?? 0)
            }
            return matched.map { .chat($0) }
        }
    }

    func unreadBadge(
        in rows: [ChatListStore.Row], archivedChats: [ChatListItem] = [], for tab: ChatFolderTabId
    ) -> (count: Int, hasUnmuted: Bool) {
        switch tab {
        case .allChats:
            var count = 0
            var hasUnmuted = false
            var seen = Set<Int>()
            for row in rows {
                guard let chat = row.chat, !chat.isArchived, seen.insert(chat.id).inserted, chat.freshMessageCounter > 0
                else { continue }
                count += 1
                if !chat.isMuted { hasUnmuted = true }
            }
            return (count, hasUnmuted)
        case .folder(let id):
            guard let folder = folder(id: id) else { return (0, false) }
            var count = 0
            var hasUnmuted = false
            var seen = Set<Int>()
            for row in rows {
                guard let chat = row.chat, seen.insert(chat.id).inserted, chat.freshMessageCounter > 0, folder.matches(chat)
                else { continue }
                count += 1
                if !chat.isMuted { hasUnmuted = true }
            }
            for chat in archivedChats where seen.insert(chat.id).inserted && chat.freshMessageCounter > 0 && folder.matches(chat)
            {
                count += 1
                if !chat.isMuted { hasUnmuted = true }
            }
            return (count, hasUnmuted)
        }
    }

    /// Matching folders with a tag color assigned, in tab order.
    func tags(for item: ChatListItem) -> [ChatFolder] {
        guard showFolderTags else { return [] }
        return coloredFolders.filter { $0.matches(item) }
    }

    private func updateColoredFolders() {
        coloredFolders = orderedTabs.compactMap { tab in
            guard case .folder(let id) = tab, let folder = folder(id: id), folder.color != nil else { return nil }
            return folder
        }
    }

    func contains(_ item: ChatListItem, in folderId: UUID) -> Bool {
        folder(id: folderId)?.matches(item) ?? false
    }

    // MARK: Mutations

    func create(_ folder: ChatFolder) {
        folders.append(folder)
        tabOrder = Self.normalizedOrder(tabOrder + [.folder(folder.id)], folders: folders)
        persist()
    }

    func update(_ folder: ChatFolder) {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else {
            create(folder)
            return
        }
        folders[index] = folder
        persist()
    }

    func delete(_ folderId: UUID) {
        folders.removeAll { $0.id == folderId }
        tabOrder.removeAll { $0 == .folder(folderId) }
        tabOrder = Self.normalizedOrder(tabOrder, folders: folders)
        persist()
    }

    func addRecommended(_ preset: RecommendedChatFolder) {
        guard !folders.contains(where: { $0.presetKey == preset.rawValue }) else { return }
        create(preset.makeFolder())
    }

    func moveTabs(fromOffsets source: IndexSet, toOffset destination: Int) {
        var order = orderedTabs
        order.move(fromOffsets: source, toOffset: destination)
        tabOrder = Self.normalizedOrder(order, folders: folders)
        persist()
    }

    func toggleChat(_ item: ChatListItem, in folderId: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == folderId }) else { return }
        if folders[index].matches(item) {
            folders[index].exclude(item)
        } else {
            folders[index].include(item)
        }
        persist()
    }

    func removeChat(_ item: ChatListItem, from folderId: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == folderId }) else { return }
        folders[index].exclude(item)
        persist()
    }

    // MARK: Snapshot & Local Persistence

    var snapshot: ChatFolderSnapshot {
        ChatFolderSnapshot(
            updatedAt: updatedAt,
            folders: folders,
            tabOrder: orderedTabs,
            showFolderTags: showFolderTags
        )
    }

    private var localFileURL: URL {
        localDirectory.appendingPathComponent("folders-\(accountId).json")
    }

    /// Synchronous first-frame load so the folder bar never flickers on launch.
    private func loadLocalSync() {
        guard let data = try? Data(contentsOf: localFileURL),
            let decoded = try? JSONDecoder().decode(ChatFolderSnapshot.self, from: data)
        else { return }
        // v1 files synced on 1.1.4 or earlier may hold another device's numeric chat IDs.
        let needsForeignIdCleanup = syncWithICloud && decoded.version < ChatFolderSnapshot.currentVersion
        apply(needsForeignIdCleanup ? decoded.strippingLocalChatIds() : decoded)
        if needsForeignIdCleanup { saveLocal() }
    }

    private func apply(_ snap: ChatFolderSnapshot) {
        suppressSave = true
        defer { suppressSave = false }
        folders = snap.folders
        tabOrder = Self.normalizedOrder(snap.tabOrder, folders: snap.folders)
        showFolderTags = snap.showFolderTags
        updatedAt = snap.updatedAt
    }

    private func persist() {
        updatedAt = Date()
        saveLocal()
        guard syncWithICloud else { return }
        // Push only over a cloud copy we have read; otherwise the next reconcile carries this edit.
        if case .synced = cloudStatus { editPending = true }
        cloudWork.run { [weak self] in await self?.cloudStep() }
    }

    /// Writes the latest state; edits made while a write runs collapse into one more.
    private func saveLocal() {
        localWrites.run { [self] in await Self.writeLocal(snapshot, to: localFileURL) }
    }

    // MARK: Opt-in iCloud Drive Sync

    // nil until the address is known: account ids are only unique on one device, so they can't name a shared file.
    private var cloudFileName: String? {
        guard let address = profileAddress, !address.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data(address.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "profile-\(hex).json"
    }

    func syncNow() {
        guard syncWithICloud else { return }
        startCloudSync()
    }

    private func startCloudSync() {
        guard cloudFileName != nil else { return }
        cloudStatus = .syncing
        cloudWork.run { [weak self] in await self?.cloudStep() }
    }

    /// One pass of cloud work, run one at a time: pushes a pending edit, otherwise reconciles with the cloud copy.
    private func cloudStep() async {
        guard syncWithICloud, let fileName = cloudFileName else { return }
        let snap = snapshot
        if editPending {
            // An explicit push, so deleting the last folder reaches the cloud instead of being pulled back.
            editPending = false
            let outcome = await Self.writeCloud(snap, fileName: fileName, provider: cloudDirectoryProvider)
            guard !Task.isCancelled, syncWithICloud else { return }
            switch outcome {
            case .pushed(let date): cloudStatus = .synced(date)
            case .unavailable: cloudStatus = .unavailable
            case .failed(let message): cloudStatus = .failed(message)
            case .downloading, .pulled: break
            }
            return
        }
        let outcome = await Self.reconcileWithCloud(local: snap, fileName: fileName, provider: cloudDirectoryProvider)
        // An edit made meanwhile queued another pass, which reconciles it.
        guard !Task.isCancelled, syncWithICloud, updatedAt == snap.updatedAt else { return }
        switch outcome {
        case .unavailable:
            cloudStatus = .unavailable
        case .pulled(let remote):
            apply(Self.preservingLocalChatIds(in: remote, from: folders))
            saveLocal()
            cloudStatus = .synced(remote.updatedAt)
            startCloudQuery()
        case .pushed(let date):
            cloudStatus = .synced(date)
            startCloudQuery()
        case .downloading:
            startCloudQuery()
        case .failed(let message):
            cloudStatus = .failed(message)
            startCloudQuery()
        }
    }

    private func startCloudQuery() {
        guard metadataQuery == nil, let fileName = cloudFileName else { return }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, fileName)
        // The first gather also reports a download that landed before the query started.
        queryObservers = [Notification.Name.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering].map { name in
            NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncNow()
                }
            }
        }
        query.start()
        metadataQuery = query
    }

    private func stopCloudQuery() {
        cloudWork.cancel()
        editPending = false
        queryObservers.forEach(NotificationCenter.default.removeObserver)
        queryObservers = []
        metadataQuery?.stop()
        metadataQuery = nil
    }

    private enum CloudOutcome: Sendable {
        case unavailable
        case pulled(ChatFolderSnapshot)
        case pushed(Date)
        /// The cloud copy is still downloading; the metadata query syncs again when it lands.
        case downloading
        case failed(String)
    }

    enum CloudMerge: Equatable {
        case pull, push, keep
    }

    /// What to do with a cloud copy that was read. `keep` when both match, so our own write doesn't trigger another.
    nonisolated static func merge(local: ChatFolderSnapshot, remote: ChatFolderSnapshot?) -> CloudMerge {
        guard let remote else { return .push }
        if remote.updatedAt > local.updatedAt || (local.folders.isEmpty && !remote.folders.isEmpty) { return .pull }
        return remote.updatedAt == local.updatedAt ? .keep : .push
    }

    @concurrent private static func writeLocal(_ snap: ChatFolderSnapshot, to url: URL) async {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snap)
            try data.write(to: url, options: .atomic)
        } catch {
            // Local cache write failed; in-memory state stays intact for this session.
        }
    }

    @concurrent private static func writeCloud(
        _ snap: ChatFolderSnapshot, fileName: String, provider: @Sendable () -> URL?
    ) async -> CloudOutcome {
        guard let directory = provider() else { return .unavailable }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = directory.appendingPathComponent(fileName)
            let data = try JSONEncoder().encode(snap.strippingLocalChatIds())
            var coordinatorError: NSError?
            var writeError: (any Error)?
            // A cancelled sync must not leave a thread waiting on iCloud; `cancel()` is documented as thread-safe.
            nonisolated(unsafe) let coordinator = NSFileCoordinator()
            await withTaskCancellationHandler {
                coordinator.coordinate(writingItemAt: target, options: .forReplacing, error: &coordinatorError) { url in
                    do { try data.write(to: url, options: .atomic) } catch { writeError = error }
                }
            } onCancel: {
                coordinator.cancel()
            }
            if let error = writeError ?? coordinatorError { return .failed(error.localizedDescription) }
            return .pushed(snap.updatedAt)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    @concurrent private static func reconcileWithCloud(
        local: ChatFolderSnapshot, fileName: String, provider: @Sendable () -> URL?
    ) async -> CloudOutcome {
        guard let directory = provider() else { return .unavailable }
        let target = directory.appendingPathComponent(fileName)
        let placeholder = directory.appendingPathComponent(".\(fileName).icloud")
        let fileManager = FileManager.default
        var remote: ChatFolderSnapshot?
        if fileManager.fileExists(atPath: target.path) {
            // A failed read is not an empty cloud: never overwrite what we could not read.
            var coordinatorError: NSError?
            var readError: (any Error)?
            var remoteData: Data?
            nonisolated(unsafe) let coordinator = NSFileCoordinator()
            await withTaskCancellationHandler {
                coordinator.coordinate(readingItemAt: target, options: [], error: &coordinatorError) { url in
                    do { remoteData = try Data(contentsOf: url) } catch { readError = error }
                }
            } onCancel: {
                coordinator.cancel()
            }
            if let error = readError ?? coordinatorError { return .failed(error.localizedDescription) }
            do {
                remote = try JSONDecoder().decode(ChatFolderSnapshot.self, from: remoteData ?? Data())
            } catch {
                return .failed(error.localizedDescription)
            }
        } else if fileManager.fileExists(atPath: placeholder.path) {
            do {
                try fileManager.startDownloadingUbiquitousItem(at: target)
            } catch {
                return .failed(error.localizedDescription)
            }
            return .downloading
        }
        switch merge(local: local, remote: remote) {
        case .pull: if let remote { return .pulled(remote.strippingLocalChatIds()) }
        case .keep: return .pushed(local.updatedAt)
        case .push: break
        }
        return await writeCloud(local, fileName: fileName, provider: provider)
    }

    /// Keeps this device's local chat IDs on pulled folders when the remote copy did not remove any of those keys.
    nonisolated static func preservingLocalChatIds(
        in remote: ChatFolderSnapshot, from localFolders: [ChatFolder]
    ) -> ChatFolderSnapshot {
        let byId = Dictionary(localFolders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = remote.folders.map { folder -> ChatFolder in
            guard let local = byId[folder.id] else { return folder }
            var copy = folder
            if !local.includedChatIds.isEmpty,
                Set(local.includedChatKeys).isSubset(of: Set(folder.includedChatKeys))
            {
                copy.includedChatIds = local.includedChatIds
            }
            if !local.excludedChatIds.isEmpty,
                Set(local.excludedChatKeys).isSubset(of: Set(folder.excludedChatKeys))
            {
                copy.excludedChatIds = local.excludedChatIds
            }
            return copy
        }
        return ChatFolderSnapshot(
            updatedAt: remote.updatedAt,
            folders: merged,
            tabOrder: remote.tabOrder,
            showFolderTags: remote.showFolderTags
        )
    }

    nonisolated static func normalizedOrder(_ order: [ChatFolderTabId], folders: [ChatFolder]) -> [ChatFolderTabId] {
        let validIds = Set(folders.map(\.id))
        var seen = Set<ChatFolderTabId>()
        var result: [ChatFolderTabId] = []
        for tab in order {
            switch tab {
            case .allChats:
                if seen.insert(tab).inserted { result.append(tab) }
            case .folder(let id):
                if validIds.contains(id), seen.insert(tab).inserted { result.append(tab) }
            }
        }
        if !seen.contains(.allChats) {
            result.insert(.allChats, at: 0)
        }
        for folder in folders {
            let tab = ChatFolderTabId.folder(folder.id)
            if seen.insert(tab).inserted { result.append(tab) }
        }
        return result
    }
}
