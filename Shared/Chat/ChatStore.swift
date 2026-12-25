import Chatmail
import CryptoKit
import Foundation
import Observation

@MainActor @Observable
final class ChatStore {
    let accountId: Int
    let chatId: Int
    /// Where the messages sent with their link preview removed are remembered, and where older versions kept drafts.
    let linkPreviewDefaults: UserDefaults
    private(set) var chat: ChatInfo? {
        didSet { if chat?.chatType != oldValue?.chatType { historyItemsRevision += 1 } }
    }
    private(set) var messages: [ChatMessage] = [] {
        didSet { historyItemsRevision += 1 }
    }
    private(set) var error: String?
    /// The other person in a one-to-one chat, for "last seen" and peer info.
    private(set) var peer: PeerContact?
    /// Chat members resolved during load, shared by mentions and bot commands so frame 0 needs no extra RPCs.
    private(set) var members: [PeerContact] = []
    /// Contact ids last resolved into `members`, so routine message reloads don't refetch unchanged group rosters.
    private var resolvedMemberIds: [Int]?
    /// Pinned messages, oldest first (core order).
    private(set) var pinned: [ChatMessage] = []
    /// Save links (`savedMessageId` on originals, `originalMsgId` on copies in Saved Messages) by message id.
    private(set) var saveLinks: [Int: MessageSaveLink] = [:]
    private(set) var unencryptedIds: Set<Int> = []
    /// The draft core holds for this chat (typed earlier, or written by a link), until a send uses it.
    private(set) var hasReadDraft = false
    private(set) var draftReadError: String?
    private(set) var historyReadError: String?
    private(set) var draft: String?
    /// The message that draft replies to.
    private(set) var draftReply: ChatMessage?
    private(set) var draftFragment: String?
    private var fragmentFile: URL { draftDirectory.appending(path: "\(accountId).\(chatId).quote.json") }
    /// Core's draft API only quotes whole messages by id. Store a readable block quote there, so
    /// even a missing local fragment record can never turn a partial quote into the complete original.
    private struct SavedFragment: Codable {
        var quoteId: Int { source.id }
        let text: String
        let source: DraftSource

        init(quoteId: Int, fragment: String, body: String) {
            text = fragment
            source = DraftSource(quoteId, body)
        }

        private var block: String {
            text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        }

        func draftText(_ body: String) -> String {
            body.isEmpty ? block : block + "\n\n" + body
        }

        func body(in draft: String) -> String? {
            let prefix = block + "\n\n"
            guard draft == block || draft.hasPrefix(prefix) else { return nil }
            let body = draft == block ? "" : String(draft.dropFirst(prefix.count))
            return source == DraftSource(quoteId, body) ? body : nil
        }
    }

    private var draftQuoteId: Int?
    struct DraftVersion: Equatable {
        let text: String?
        let quoteId: Int?
        let fragment: String?
    }

    var draftVersion: DraftVersion? {
        hasReadDraft ? DraftVersion(text: draft, quoteId: draftQuoteId, fragment: draftFragment) : nil
    }
    private var recoveredDraft: DraftSource?
    private let draftDirectory: URL
    private var recoveryFile: URL { draftDirectory.appending(path: "\(accountId).\(chatId).json") }
    private var legacyRecoveryKey: String { "pending-draft.\(accountId).\(chatId)" }

    /// Edited drafts core can't take yet; out of backups, like the profiles that hold every other draft.
    nonisolated static let pendingDraftDirectory = URL.applicationSupportDirectory.appending(
        path: "PendingDrafts", directoryHint: .isDirectory)

    /// Drops the draft texts a removed profile left waiting for core.
    static func forgetDrafts(accountId: Int, in defaults: UserDefaults, directory: URL = pendingDraftDirectory) async {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("pending-draft.\(accountId).") {
            defaults.removeObject(forKey: key)
        }
        await removePending(prefix: "\(accountId).", in: directory)
    }

    @concurrent private nonisolated static func readPending(_ file: URL) async -> Data? { try? Data(contentsOf: file) }

    @concurrent private nonisolated static func writePending(_ data: Data, to file: URL) async throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: file, options: .atomic)
    }

    @concurrent private nonisolated static func removePending(_ file: URL) async {
        try? FileManager.default.removeItem(at: file)
    }

    @concurrent private nonisolated static func removePending(prefix: String, in directory: URL) async {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) { try? FileManager.default.removeItem(at: file) }
    }

    private struct DraftSource: Codable, Equatable {
        let id: Int
        let digest: Data

        init(_ id: Int, _ text: String) {
            self.id = id
            digest = Data(SHA256.hash(data: Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)))
        }
    }

    private struct PendingDraft: Codable {
        let source: DraftSource
        let text: String
    }

    private func pendingDraft(for source: DraftSource?) async -> String? {
        // Older versions kept it in the backed-up defaults: it moves to the file once.
        if let old = linkPreviewDefaults.data(forKey: legacyRecoveryKey),
            (try? await Self.writePending(old, to: recoveryFile)) != nil
        {
            linkPreviewDefaults.removeObject(forKey: legacyRecoveryKey)
        }
        guard let data = await Self.readPending(recoveryFile),
            let pending = try? JSONDecoder().decode(PendingDraft.self, from: data)
        else { return nil }
        guard pending.source == source else {
            await Self.removePending(recoveryFile)
            return nil
        }
        return pending.text
    }
    /// The loaded page stops short of the newest message: the reader jumped back.
    private(set) var hasNewer = false
    /// The chat's newest message id, loaded or not; a jump page doesn't change it.
    private(set) var newestId: Int?
    /// Incremented when a new outgoing message is sent so the history returns to the newest end.
    private(set) var scrollToNewestRevision = 0
    /// `call_info` of the loaded call messages, by message id.
    private(set) var calls: [Int: CallInfo] = [:]
    /// Parsed vCard payloads for loaded contact-card messages, by message id.
    private(set) var vcards: [Int: VCardMessageData] = [:]
    /// Resolved spoiler state for quoted message ids that carry a thumbnail (`true` hides the thumbnail).
    private(set) var quoteSpoilerState: [Int: Bool] = [:]
    /// Who reacted to the loaded messages whose chips show avatars, by message id.
    private(set) var reactors: [Int: MessageReactors] = [:]
    private let client: any CoreClient
    private let reloader = Coalescer()
    private let prepare: @MainActor (ArraySlice<ChatMessage>) async -> Void
    /// Only a visible chat may mark its messages noticed; late reloads after navigation must not.
    var isVisible = false
    /// The first load finds the first unread message, so the history opens there under "Unread Messages".
    var opensAtFirstUnread = false
    /// The first message the reader hadn't seen when the chat opened; it stays while the chat is on screen.
    private(set) var unreadBoundaryId: Int? {
        didSet { if unreadBoundaryId != oldValue { historyItemsRevision += 1 } }
    }
    private var readUnreadBoundary = false

    private let pageSize = 100
    /// `get_messages` runs serially per RPC in core; splitting into parallel chunks lets core's DB pool overlap them.
    private nonisolated static let messageFetchChunkSize = 25
    /// Upper bound on concurrent metadata RPCs (`call_info`, `get_message_reactions`, `parseVCard`).
    private nonisolated static let metadataConcurrencyLimit = 4
    private(set) var hasOlder = false
    private enum Edge { case older, newer }
    private var requestedEdge: Edge?
    private var failedEdge: Edge?
    private var retainsPages = false
    private var pageIds: [Int] = [] {
        didSet { if !fallbackRows.isEmpty { historyItemsRevision += 1 } }
    }
    private var fallbackRows: [Int: RecoveredMessage] = [:] {
        didSet { historyItemsRevision += 1 }
    }
    private var historyItemsRevision = 0
    @ObservationIgnored private var cachedHistoryItems: (revision: Int, items: [HistoryItem])?
    @ObservationIgnored private var batchReloadDepth = 0
    @ObservationIgnored private var deferredBatchReload = false

    var historyItems: [HistoryItem] {
        let revision = historyItemsRevision
        if let cached = cachedHistoryItems, cached.revision == revision { return cached.items }
        let items = buildHistoryItems()
        cachedHistoryItems = (revision, items)
        return items
    }

    private func buildHistoryItems() -> [HistoryItem] {
        let group = chat?.chatType == "Group"
        guard !fallbackRows.isEmpty else {
            return HistoryItem.build(messages, isGroup: group, rowKeys: rowKeys, unreadBoundary: unreadBoundaryId)
        }
        let byId = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var items: [HistoryItem] = []
        var run: [ChatMessage] = []
        var lastDay: Date?
        func appendRun() {
            // build never opens a run with the separator; here a recovered row is already above it.
            if !items.isEmpty, let boundary = unreadBoundaryId, run.first?.id == boundary { items.append(.unread) }
            for item in HistoryItem.build(run, isGroup: group, rowKeys: rowKeys, unreadBoundary: unreadBoundaryId) {
                if case .day(let day, _) = item {
                    if day == lastDay { continue }
                    lastDay = day
                }
                items.append(item)
            }
            run.removeAll(keepingCapacity: true)
        }
        let page = Set(pageIds)
        for id in pageIds {
            if let message = byId[id] {
                run.append(message)
            } else if let recovered = fallbackRows[id] {
                appendRun()
                if !items.isEmpty, id == unreadBoundaryId { items.append(.unread) }
                items.append(.recovered(recovered))
            }
        }
        run.append(contentsOf: messages.filter { !page.contains($0.id) })
        appendRun()
        return items
    }
    var oldestPageId: Int? { pageIds.first }
    var newestPageId: Int? { pageIds.last }
    private var pageRevision = 0
    private var visibleIds: Set<Int> = []
    private var refreshRevision = 0
    private var loadedRevision = 0

    /// A trim can evict only rows outside the reader's viewport.
    func protectVisible(_ ids: Set<Int>) { visibleIds = ids }

    func loadOlder() { if hasOlder { extend(.older) } }
    func loadNewer() { if hasNewer { extend(.newer) } }

    private func extend(_ edge: Edge) {
        guard requestedEdge == nil else { return }
        retainsPages = true
        requestedEdge = edge
        pageRevision += 1
        reloader.run { await self.load() }
    }

    private func resetPage(to id: Int?) {
        includedId = id
        retainsPages = false
        requestedEdge = nil
        failedEdge = nil
        pageRevision += 1
    }

    private func pageRange(in ids: [Int], including id: Int?) -> Range<Int> {
        guard retainsPages, !pageIds.isEmpty else {
            let start = Self.pageStart(ids, pageSize: pageSize, including: id)
            return start..<min(ids.count, start + pageSize)
        }
        let positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        let surviving = pageIds.compactMap { positions[$0] }
        guard var start = surviving.min(), let last = surviving.max() else {
            return max(0, ids.count - pageSize)..<ids.count
        }
        var end = hasNewer ? last + 1 : ids.count
        let protected = visibleIds.compactMap { positions[$0] }
        switch requestedEdge {
        case .older:
            start = max(0, start - pageSize)
            end = min(end, max(start + 3 * pageSize, (protected.max() ?? start) + 1))
        case .newer:
            end = min(ids.count, end + pageSize)
            start = max(start, min(end - 3 * pageSize, protected.min() ?? end))
        case nil:
            if !hasNewer { start = max(start, min(end - 3 * pageSize, protected.min() ?? end)) }
        }
        return start..<end
    }
    /// Rows kept above a jump target, so it doesn't land on the first loaded row.
    private nonisolated static let jumpContext = 20
    /// An older message whose page is loaded instead of the newest (a pinned message or search result to jump to),
    /// until the reader returns.
    private var includedId: Int?
    private(set) var loadedAnchor: Int?
    /// Bumped when a sent message is shown, so a load that read the id list before it can't drop it again.
    private var localGeneration = 0
    /// Row key per sent message: the pending id its row was first shown with, so the history keeps that cell.
    private(set) var rowKeys: [Int: Int] = [:] {
        didSet { historyItemsRevision += 1 }
    }
    /// Pending rows whose send hasn't been swapped for the core message yet, kept across reloads.
    private var inFlight: [Int: ChatMessage] = [:]
    /// Core id per pending id once `send_msg` returned.
    private var sentIds: [Int: Int] = [:]
    private var nextPendingId = -1
    /// Whole texts of messages core shortened with "[...]", by profile, message and shortened text, for the first frame.
    private static let fullTexts: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 200
        return cache
    }()

    init(
        client: any CoreClient, accountId: Int, chatId: Int, including messageId: Int? = nil,
        prepareMedia: (@MainActor (ArraySlice<ChatMessage>) async -> Void)? = nil,
        linkPreviewDefaults: UserDefaults = .standard, draftDirectory: URL = ChatStore.pendingDraftDirectory
    ) {
        prepare = prepareMedia ?? { await ChatStore.prepareMedia($0, accountId: accountId) }
        self.linkPreviewDefaults = linkPreviewDefaults
        self.draftDirectory = draftDirectory
        self.client = client
        self.accountId = accountId
        self.chatId = chatId
        self.includedId = messageId
    }

    /// The profile's message files folder; nil when core can't say.
    func blobDirectory() async -> URL? {
        let path = (try? await client.request("get_blob_dir", [accountId], as: String?.self)) ?? nil
        return path.map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    func handle(_ event: CoreEvent) {
        guard event.contextId == accountId || event.kind == .overflow else { return }
        switch event.kind {
        case .overflow:
            reload()
        case .chatModified:
            if event.chatId == chatId { reload() }
        case .msgsChanged, .incomingMsg, .msgDelivered, .msgRead, .msgFailed, .reactionsChanged:
            // MsgsChanged with chatId 0 means "several chats changed".
            if event.chatId == chatId || event.chatId == 0 { reload() }
        case .unknown("ContactsChanged"):
            resolvedMemberIds = nil
            if !vcards.isEmpty || chat?.chatType == "Group" { reload() }
        default: break
        }
    }

    func retryRead() {
        if let failedEdge { extend(failedEdge) } else { reload() }
    }

    func reload() {
        if batchReloadDepth > 0 {
            deferredBatchReload = true
            return
        }
        refreshRevision += 1
        reloader.run { await self.load() }
    }

    /// Like `reload`, in the same queue, but returns when it and any refresh asked for meanwhile ended: the chat list
    /// awaits it before pushing the chat (ChatPreload).
    func loadNow() async { await reloader.run { await self.load() }.value }

    /// Sends text, or applies an edit when `mode` is `.edit`. Returns false on failure so the caller keeps the text.
    /// A new message shows at once as a pending row (clock) and becomes the core message in the same row.
    /// With `linkPreview`, its image goes as the message's picture and `text` as its caption.
    func send(
        _ text: String, mode: ComposerMode? = nil, fragment: String? = nil, hidesLinkPreview: Bool = false,
        linkPreview: LinkPreview? = nil
    ) async -> Bool {
        if case .edit(let message) = mode {
            return await perform { try await client.sendEditRequest(accountId: accountId, messageId: message.id, newText: text) }
        }
        scrollToNewestRevision += 1
        let pendingId = nextPendingId
        nextPendingId -= 1
        let leavesJump = hasNewer
        if retainsPages || includedId != nil { resetPage(to: nil) }
        // The pending row and the sent one both leave the preview out, so it never flashes in.
        if hidesLinkPreview {
            LinkPreviewStore.setHidden(true, accountId: accountId, messageId: pendingId, in: linkPreviewDefaults)
        }
        defer {
            if hidesLinkPreview {
                LinkPreviewStore.setHidden(false, accountId: accountId, messageId: pendingId, in: linkPreviewDefaults)
            }
        }
        let image = linkPreview.flatMap { preview in
            preview.imageFile.map { LinkPreviewStore.directory.appendingPathComponent($0) }
                .map { (file: $0, width: Int(preview.imageWidth), height: Int(preview.imageHeight)) }
        }
        if let placeholder = ChatMessage.pending(
            id: pendingId, chatId: chatId, text: text, replyingTo: mode?.quoted,
            quotedText: mode?.quoted.map { quoted in
                quoted.quotedText(
                    appName: WebxdcStore.shared.info(accountId: accountId, messageId: quoted.id)?.name,
                    contactName: vcards[quoted.id]?.contacts.first?.displayName, call: calls[quoted.id])
            },
            fragment: fragment, image: image)
        {
            inFlight[pendingId] = placeholder
            localGeneration += 1
            if !leavesJump { messages.append(placeholder) }
        }
        // The sent message belongs after the newest one: that page arrives with the pending row in it. Not awaited,
        // so a stream of events can't hold the send back.
        if leavesJump { reload() }
        do {
            let id = try await sendMessage(
                fragment: fragment,
                data: MessageData(
                    text: text, viewtype: image == nil ? nil : "Image", file: image?.file.path,
                    filename: image?.file.lastPathComponent, quotedMessageId: mode?.quoted?.id))
            if hidesLinkPreview { LinkPreviewStore.setHidden(true, accountId: accountId, messageId: id, in: linkPreviewDefaults) }
            // A load gave the pending row's key to another message with the same text: this one takes it back.
            if let adopted = sentIds[pendingId], adopted != id { rowKeys[adopted] = nil }
            if messages.contains(where: { $0.id == id }) {
                // A load already shows the sent message: the pending row goes now, so no two rows share a key.
                messages.removeAll { $0.id == pendingId }
            } else {
                rowKeys[id] = pendingId
            }
            sentIds[pendingId] = id
            await showSent(id, replacing: pendingId)
            await removeDraft()
            reload()
            suggestForSharing()
            return true
        } catch {
            // Nothing reached core, so there is nothing to retry from the row: drop it and let the composer restore the text.
            inFlight[pendingId] = nil
            sentIds[pendingId] = nil
            localGeneration += 1
            messages.removeAll { $0.id == pendingId }
            self.error = error.localizedDescription
            return false
        }
    }

    /// Core accepts a text-only quote or a reference to the complete message. An id takes precedence over quotedText.
    private struct FragmentMessage: Encodable, Sendable {
        let data: MessageData
        let quotedText: String
        private enum CodingKeys: String, CodingKey { case quotedText }

        func encode(to encoder: Encoder) throws {
            var fields = data
            fields.quotedMessageId = nil
            try fields.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(quotedText, forKey: .quotedText)
        }
    }

    private func sendMessage(fragment: String?, data: MessageData) async throws -> Int {
        if let fragment {
            return try await client.request(
                "send_msg", [accountId, chatId, FragmentMessage(data: data, quotedText: fragment)], as: Int.self)
        }
        return try await client.sendMsg(accountId: accountId, chatId: chatId, data: data)
    }

    /// Sends each attachment as its own message; the caption goes with the last one (no albums).
    /// Returns the attachments not sent (empty on success), so a retry doesn't send the first ones twice.
    /// Sends a place as a message with no text; core attaches it for the map.
    func sendLocation(latitude: Double, longitude: Double, quoting: ChatMessage? = nil, fragment: String? = nil) async -> Bool {
        scrollToNewestRevision += 1
        resetPage(to: nil)
        return await perform {
            _ = try await sendMessage(
                fragment: fragment,
                data: MessageData(text: "", quotedMessageId: quoting?.id, location: [latitude, longitude]))
        }
    }

    func send(_ attachments: [OutgoingAttachment], caption: String?, quoting: ChatMessage? = nil, fragment: String? = nil) async
        -> [OutgoingAttachment]
    {
        var sent = 0
        if !attachments.isEmpty { scrollToNewestRevision += 1 }
        resetPage(to: nil)  // What is sent belongs after the newest message.
        let batching = attachments.count > 1
        if batching { batchReloadDepth += 1 }
        let needsSpoilerQuality = attachments.contains { $0.isSpoiler && $0.viewtype == "Image" }
        let mediaQuality: Int =
            if needsSpoilerQuality {
                Int((try? await client.getConfig(accountId: accountId, key: "media_quality")) ?? "") ?? 0
            } else {
                0
            }
        let done = await perform {
            for (index, item) in attachments.enumerated() {
                let isLast = index == attachments.count - 1
                // Core copies the file while sending, so the clean copy can go right after.
                // Always clean with the real viewtype so spoiler images lose all EXIF/XMP, not just GPS.
                let clean = try await ImageMetadata.cleanCopy(of: item.url, viewtype: item.viewtype)
                defer { if let clean { ImageMetadata.discard(clean) } }
                let resized =
                    item.isSpoiler
                    ? try await MediaSpoiler.prepareForSend(
                        of: clean ?? item.url, viewtype: item.viewtype, mediaQuality: mediaQuality)
                    : nil
                defer { if let resized { ImageMetadata.discard(resized) } }
                let wireViewtype = MediaSpoiler.wireViewtype(for: item)
                let wireFilename =
                    item.concealment.isHidden
                    ? MediaSpoiler.wireFilename(
                        for: item.viewtype, sourceFilename: item.filename, concealment: item.concealment,
                        recodedToJPEG: resized != nil)
                    : item.filename
                _ = try await sendMessage(
                    fragment: index == 0 ? fragment : nil,
                    data: MessageData(
                        text: isLast ? caption : nil, viewtype: wireViewtype, file: (resized ?? clean ?? item.url).path,
                        filename: wireFilename, quotedMessageId: index == 0 ? quoting?.id : nil))
                sent += 1
            }
        }
        var shouldReload = !done && sent > 0
        if batching {
            batchReloadDepth = max(0, batchReloadDepth - 1)
            if batchReloadDepth == 0 {
                if deferredBatchReload {
                    deferredBatchReload = false
                    shouldReload = true
                }
            }
        }
        if shouldReload { reload() }
        if sent > 0 { suggestForSharing() }
        return Array(attachments.dropFirst(sent))
    }

    /// Sends a Digues Poll `.xdc` and immediately emits its initial `create` status update.
    func sendPoll(_ attachment: OutgoingAttachment, draft: PollDraft, quoting: ChatMessage? = nil) async -> Bool {
        scrollToNewestRevision += 1
        resetPage(to: nil)
        var sentMessageId: Int?
        let done = await perform {
            sentMessageId = try await sendMessage(
                fragment: nil,
                data: MessageData(
                    text: nil, viewtype: attachment.viewtype, file: attachment.url.path,
                    filename: attachment.filename, quotedMessageId: quoting?.id))
        }
        guard done, let messageId = sentMessageId else { return false }
        await PollStore.shared.initializePoll(accountId: accountId, messageId: messageId, draft: draft)
        suggestForSharing()
        return true
    }

    /// The system share sheet offers the chats the user writes to.
    private func suggestForSharing() {
        guard let chat, !chat.isDeviceChat, !ChatLockPreferences.isLocked(accountId: accountId, chatId: chat.id) else { return }
        let accountId = accountId
        Task {
            await ShareSuggestions.donateSent(
                accountId: accountId, chatId: chat.id, name: chat.name, isGroup: chat.chatType != "Single",
                imagePath: chat.profileImage)
        }
    }

    /// Makes the next loads show `messageId`'s page (with some rows above it) so the history can jump to it.
    /// Stickers received or sent in any chat of this profile, newest first, one per file; empty when core can't say.
    func stickersInChats(chatId: Int? = nil, limit: Int = 60) async -> [String] {
        var stickers = await newestPerFile(viewtype: "Sticker", chatId: chatId, limit: limit)
        // Core files a received Lottie sticker as a plain file.
        // shortcut: only the newest files are searched, so an older one is missed; list them by name if that shows.
        let files = await newestPerFile(viewtype: "File", chatId: chatId, limit: limit)
        stickers += files.filter { BubbleContentKind($0) == .sticker }
        stickers.sort { $0.timestamp > $1.timestamp }
        var seen = Set<String>()
        return Array(stickers.compactMap(\.file).filter { seen.insert($0).inserted }.prefix(limit))
    }

    /// Webxdc apps this profile sent in any chat, newest first, one per file; empty when core can't say.
    /// Only sent ones: an app from a stranger or a blocked chat could pose as a catalogue app.
    func appsInChats(limit: Int = 60) async -> [ChatMessage] {
        await newestPerFile(viewtype: "Webxdc", chatId: nil, limit: limit, sentOnly: true)
    }

    /// Fetches `url` through core, which honours the profile's proxy; throws above `maxBytes`.
    func fetch(_ url: URL, maxBytes: Int) async throws -> Data {
        try await Self.fetch(url.absoluteString, account: accountId, client: client, maxBytes: maxBytes)
    }

    @concurrent static func fetch(_ url: String, account: Int, client: any CoreClient, maxBytes: Int) async throws
        -> Data
    {
        struct Response: Decodable, Sendable { let blob: String }
        let blob = try await client.request("get_http_response", [account, url], as: Response.self).blob
        let size = blob.utf8.count
        guard size <= (maxBytes + 2) / 3 * 4,
            let data = Data(base64Encoded: blob + String(repeating: "=", count: (4 - size % 4) % 4)), !data.isEmpty,
            data.count <= maxBytes
        else { throw URLError(.cannotParseResponse) }
        return data
    }

    private func newestPerFile(viewtype: String, chatId: Int?, limit: Int, sentOnly: Bool = false) async -> [ChatMessage] {
        let params: [any Encodable & Sendable] = [accountId, chatId, viewtype, nil as String?, nil as String?]
        guard let ids = try? await client.request("get_chat_media", params, as: [Int].self), !ids.isEmpty else { return [] }
        // Core keeps one blob per content, so repeats share a file.
        let newest = Array(ids.suffix(limit * 2).reversed())
        guard let found = try? await client.getMessages(accountId: accountId, messageIds: newest) else { return [] }
        var seen = Set<String>()
        let messages = newest.compactMap { id -> ChatMessage? in
            guard case .message(let message) = found[id], !sentOnly || message.fromId == 1, let file = message.file,
                seen.insert(file).inserted
            else { return nil }
            return message
        }
        return Array(messages.prefix(limit))
    }

    func include(_ messageId: Int) {
        guard messageId != includedId else { return }
        if loadedAnchor == includedId, messages.contains(where: { $0.id == messageId }) { return }
        resetPage(to: messageId)
        reload()
    }

    /// The reader scrolled to the end of the loaded rows: a jump's page that stops short moves on, keeping the rows on
    /// screen; one that reached the newest message goes back to following it.
    func reachedEnd() {
        // A jump still loading is left alone.
        guard let id = includedId, messages.contains(where: { $0.id == id }) else { return }
        if !hasNewer {
            includedId = nil
        } else if let last = messages.last?.id, last != id {
            includedId = last
            reload()
        }
    }

    /// Scrolls to the newest message, loading its page first when the history stops short of it.
    func scrollToNewest() {
        scrollToNewestRevision += 1
        showNewest()
    }

    /// Drops a jump and loads the newest page.
    func showNewest() {
        // hasNewer too: after a failed load the page can still stop short with nothing left to reset.
        guard hasNewer || includedId != nil || retainsPages else { return }
        resetPage(to: nil)
        reload()
    }

    /// Where the loaded page starts: the newest `pageSize` ids, or earlier so `included` and its context fit.
    nonisolated static func pageStart(_ ids: [Int], pageSize: Int, including included: Int?) -> Int {
        let newest = max(0, ids.count - pageSize)
        guard let included, let index = ids.firstIndex(of: included) else { return newest }
        return min(newest, max(0, index - jumpContext))
    }

    /// Swaps the pending row for the core message in place (same index, same row key).
    private func showSent(_ id: Int, replacing pendingId: Int) async {
        let loaded = try? await client.request("get_message", [accountId, id], as: SentMessage.self)
        let message = loaded?.message
        if let message { await prepare(ArraySlice([message])) }
        if let loaded, !loaded.isEncrypted { unencryptedIds.insert(id) }
        inFlight[pendingId] = nil
        sentIds[pendingId] = nil
        localGeneration += 1
        let alreadyLoaded = messages.contains { $0.id == id }
        guard let index = messages.firstIndex(where: { $0.id == pendingId }) else {
            if let message, !alreadyLoaded, !hasNewer { messages.append(message) }
            return
        }
        if let message, !alreadyLoaded { messages[index] = message } else { messages.remove(at: index) }
    }

    @discardableResult private func removeDraft() async -> Bool {
        guard draft != nil || draftQuoteId != nil || recoveredDraft != nil else { return true }
        do {
            _ = try await client.request("remove_draft", [accountId, chatId], as: CoreNull.self)
            (draft, draftReply, draftQuoteId, recoveredDraft) = (nil, nil, nil, nil)
            if draftFragment != nil { await Self.removePending(fragmentFile); draftFragment = nil }
            await Self.removePending(recoveryFile)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    /// Keeps unsent composer text, and the message it replies to, in core so the chat opens with it next time.
    @discardableResult func saveDraft(_ text: String, replyingTo reply: ChatMessage?, fragment: String? = nil) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only a composer seeded from a successful read may replace the saved draft.
        guard hasReadDraft else { return false }
        guard text != (draft ?? "") || reply?.id != draftReply?.id || fragment != draftFragment else { return true }
        guard !text.isEmpty || reply != nil else { return await removeDraft() }
        do {
            var quoteId = reply?.id ?? (draftReply == nil ? draftQuoteId : nil)
            if let source = recoveredDraft, reply == nil {
                do {
                    quoteId = try await client.getDraft(accountId: accountId, chatId: chatId)?.quote?.messageId
                } catch {
                    // Until core can expose the quote, keep the changed text alongside the untouched core draft.
                    let data = try JSONEncoder().encode(PendingDraft(source: source, text: text))
                    try await Self.writePending(data, to: recoveryFile)
                    draft = text
                    return true
                }
            }
            if let fragment, let quoteId {
                let saved = SavedFragment(quoteId: quoteId, fragment: fragment, body: text)
                let previous = await Self.readPending(fragmentFile)
                try await Self.writePending(try JSONEncoder().encode(saved), to: fragmentFile)
                do {
                    try await client.setDraft(
                        accountId: accountId, chatId: chatId, text: saved.draftText(text), quotedMessageId: nil)
                } catch {
                    // Core kept its previous draft, so put back the record that describes it.
                    if let previous {
                        try? await Self.writePending(previous, to: fragmentFile)
                    } else {
                        await Self.removePending(fragmentFile)
                    }
                    throw error
                }
            } else {
                try await client.setDraft(accountId: accountId, chatId: chatId, text: text, quotedMessageId: quoteId)
            }
            if draftFragment != nil && fragment == nil { await Self.removePending(fragmentFile) }
            draftFragment = fragment
            (draft, draftReply, draftQuoteId, recoveredDraft) = (text.isEmpty ? nil : text, reply, quoteId, nil)
            await Self.removePending(recoveryFile)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    nonisolated static func canReact(chat: ChatInfo, messageId: Int, emoji: String?) -> Bool {
        guard messageId > 0, !chat.isDeviceChat, !chat.isContactRequest else { return false }
        // shortcut: ChatInfo has no membership flag for left incoming channels; revisit if core exposes it.
        guard chat.chatType == "InBroadcast" || chat.canSend != false else { return false }
        if chat.chatType == "InBroadcast" || chat.chatType == "OutBroadcast" {
            return ReactionUsage.isAllowedInBroadcast(emoji)
        }
        return true
    }

    func canReact(_ message: ChatMessage, _ emoji: String?) -> Bool {
        guard let chat else { return false }
        return Self.canReact(chat: chat, messageId: message.id, emoji: emoji)
    }

    func react(_ message: ChatMessage, _ emoji: String?) async {
        _ = await perform {
            _ = try await client.sendReaction(
                accountId: accountId, messageId: message.id,
                reaction: emoji.map { [$0] } ?? [])
        }
    }

    var isPrivateChat: Bool {
        chat?.isSelfTalk == true || chat?.isDeviceChat == true
    }

    func canDeleteForAll(_ message: ChatMessage) -> Bool {
        guard let chat, chat.canSend == true, !chat.isSelfTalk, !chat.isDeviceChat, message.id > 0 else { return false }
        return message.isOutgoing && !unencryptedIds.contains(message.id)
    }

    @discardableResult func delete(_ messageIds: [Int], forAll: Bool) async -> Bool {
        let realIds = messageIds.filter { $0 > 0 }
        guard !realIds.isEmpty else { return true }
        return await perform {
            if forAll {
                try await client.deleteMessagesForAll(accountId: accountId, messageIds: realIds)
            } else {
                try await client.deleteMessages(accountId: accountId, messageIds: realIds)
            }
        }
    }

    /// Deletes eligible outgoing encrypted messages for everyone and the rest locally in one batch.
    @discardableResult func deleteForAllWherePossible(_ messageIds: [Int]) async -> Bool {
        let loaded = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var forAll: [Int] = []
        var forMe: [Int] = []
        for id in messageIds where id > 0 {
            if let message = loaded[id], canDeleteForAll(message) {
                forAll.append(id)
            } else {
                forMe.append(id)
            }
        }
        guard !forAll.isEmpty || !forMe.isEmpty else { return true }
        return await perform {
            if !forAll.isEmpty {
                try await client.deleteMessagesForAll(accountId: accountId, messageIds: forAll)
            }
            if !forMe.isEmpty {
                try await client.deleteMessages(accountId: accountId, messageIds: forMe)
            }
        }
    }

    func setPinned(_ message: ChatMessage, _ isPinned: Bool) async {
        _ = await perform {
            _ = try await client.request("set_pinned_message_state", [accountId, message.id, isPinned], as: CoreNull.self)
        }
    }

    func save(_ message: ChatMessage) async {
        _ = await perform {
            _ = try await client.request("save_msgs", [accountId, [message.id]], as: CoreNull.self)
        }
    }

    func unsave(_ message: ChatMessage) async {
        guard let savedId = saveLinks[message.id]?.savedMessageId else { return }
        _ = await perform {
            try await client.deleteMessages(accountId: accountId, messageIds: [savedId])
        }
    }

    /// Quotes `quotedMessageId` in `privateChatId` while preserving existing draft text and never overwriting on a failed read
    /// or when the destination draft carries an attachment.
    static func preparePrivateReplyDraft(
        client: any CoreClient, accountId: Int, privateChatId: Int, quotedMessageId: Int
    ) async -> Bool {
        let existing: ChatMessage?
        do {
            existing = try await client.getDraft(accountId: accountId, chatId: privateChatId)
        } catch {
            // A failed draft read is not an empty draft: never wipe what core holds.
            return false
        }
        if let file = existing?.file, !file.isEmpty {
            // Preserve an unsent attachment draft; still open the chat so the user can see it.
            return true
        }
        do {
            try await client.setDraft(
                accountId: accountId, chatId: privateChatId, text: existing?.text ?? "",
                quotedMessageId: quotedMessageId)
            return true
        } catch {
            return false
        }
    }

    /// Forwards to `chatId` in `targetAccountId`, this profile unless given; core copies messages across profiles.
    @discardableResult func forward(_ messageIds: [Int], to chatId: Int, in targetAccountId: Int? = nil) async -> Bool {
        await perform {
            if let targetAccountId, targetAccountId != accountId {
                _ = try await client.request(
                    "forward_messages_to_account", [accountId, messageIds, targetAccountId, chatId], as: CoreNull.self)
            } else {
                try await client.forwardMessages(accountId: accountId, messageIds: messageIds, chatId: chatId)
            }
        }
    }

    /// Sends a failed message again.
    func resend(_ message: ChatMessage) async {
        _ = await perform { _ = try await client.request("resend_messages", [accountId, [message.id]], as: CoreNull.self) }
    }

    func download(_ message: ChatMessage) async {
        _ = await perform { try await client.downloadFullMessage(accountId: accountId, messageId: message.id) }
    }

    /// Accepts a contact request; the chat can send from then on.
    func acceptRequest() async {
        _ = await perform { _ = try await client.request("accept_chat", [accountId, chatId], as: Int?.self) }
    }

    /// Blocks the chat's sender; core hides the chat.
    func block() async -> Bool {
        await perform { _ = try await client.request("block_chat", [accountId, chatId], as: Int?.self) }
    }

    private func perform(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            reload()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private struct DraftEntry: Decodable, Sendable {
        let lastMessageType: String?
        let lastMessageId: Int?
        let summaryStatus: Int?
        var textDraftId: Int? { summaryStatus == 19 && lastMessageType == "Text" ? lastMessageId : nil }
    }

    private func textDraftId() async throws -> Int? {
        let entries = try await client.request(
            "get_chatlist_items_by_entries", [accountId, [chatId]], as: [Int: DraftEntry].self)
        return entries[chatId]?.textDraftId
    }

    private func readDraft() async {
        do {
            let saved = try await client.getDraft(accountId: accountId, chatId: chatId)
            draftQuoteId = saved?.quote?.messageId
            recoveredDraft = nil
            draftFragment = nil
            draftReply = nil
            var savedText = saved?.text
            if let quoted = draftQuoteId {
                let result = try? await client.getMessages(accountId: accountId, messageIds: [quoted])
                if case .message(let message) = result?[quoted] { draftReply = message }
            } else if let savedTextValue = savedText, let data = await Self.readPending(fragmentFile),
                let fragment = try? JSONDecoder().decode(SavedFragment.self, from: data),
                let body = fragment.body(in: savedTextValue),
                let result = try? await client.getMessages(accountId: accountId, messageIds: [fragment.quoteId]),
                case .message(let original) = result[fragment.quoteId], original.chatId == chatId
            {
                draftReply = original
                draftQuoteId = original.id
                draftFragment = fragment.text
                savedText = body
            }
            let source = saved.map { DraftSource($0.id, $0.text) }
            if let edited = await pendingDraft(for: source) {
                draft = edited
                do {
                    try await client.setDraft(accountId: accountId, chatId: chatId, text: edited, quotedMessageId: draftQuoteId)
                    await Self.removePending(recoveryFile)
                } catch {
                    recoveredDraft = source
                }
            } else {
                draft = savedText.flatMap { $0.isEmpty ? nil : $0 }
            }
            hasReadDraft = true
            draftReadError = nil
        } catch {
            // A missing sender can prevent core from serializing an otherwise readable text draft.
            guard let id = try? await textDraftId(),
                let text = try? await client.request(
                    "get_message_summary_text", [accountId, id, false, false, 0], as: String.self),
                !text.isEmpty, (try? await textDraftId()) == id
            else {
                draftReadError = error.localizedDescription
                return
            }
            let source = DraftSource(id, text)
            recoveredDraft = source
            draft = await pendingDraft(for: source) ?? text
            hasReadDraft = true
            draftReadError = nil
        }
    }

    private struct SenderSummary: Decodable, Sendable {
        let summaryPrefix: String?
    }

    private func fallbackMessage(_ id: Int, chat: ChatInfo) async -> RecoveredMessage? {
        guard let text = try? await client.request("get_message_summary_text", [accountId, id, true, true, 0], as: String.self),
            !text.isEmpty
        else { return nil }
        let info = try? await client.request("get_message_notification_info", [accountId, id], as: SenderSummary.self)
        let direct = chat.chatType == "Single" && !chat.isSelfTalk && !chat.isDeviceChat
        // Only outgoing regular messages in a one-to-one conversation carry a summary prefix.
        let outgoing = direct && info?.summaryPrefix != nil
        let author = info?.summaryPrefix ?? (info != nil && direct ? chat.name : nil)
        return RecoveredMessage(id: id, text: text, author: author, outgoing: outgoing)
    }

    /// Core shortens long incoming texts with "[...]" in the message, but keeps the whole text for the summary.
    /// shortcut: messages stored by cores before 2.68 are shortened in the database too and stay shortened.
    private func fullText(of message: ChatMessage) async -> String? {
        guard message.viewType == "Text", message.file == nil, message.text.hasSuffix("[...]") else { return nil }
        // The shortened text is part of the key, so an edit asks again.
        let key = "\(accountId).\(message.id).\(message.text.hashValue)" as NSString
        if let hit = Self.fullTexts.object(forKey: key) { return hit as String }
        // A failed read keeps the shortened text and is asked again on the next load.
        guard
            let summary = try? await client.request(
                "get_message_summary_text", [accountId, message.id, false, false, 0], as: String.self)
        else { return nil }
        let full = summary.utf16.count > message.text.utf16.count ? summary : message.text
        Self.fullTexts.setObject(full as NSString, forKey: key)
        return full
    }

    /// Reuses what was read for unchanged reactions; bounded concurrent reads for the rest, then one contacts batch.
    private func readReactors(of loaded: [ChatMessage]) async -> [Int: MessageReactors] {
        var result: [Int: MessageReactors] = [:]
        var toFetch: [(message: ChatMessage, reactions: MessageReactions)] = []
        for message in loaded {
            guard let reactions = message.reactions, reactions.reactions.contains(where: MessageReactors.showsAvatars)
            else { continue }
            if let cached = self.reactors[message.id], cached.reactions == reactions {
                result[message.id] = cached
            } else {
                toFetch.append((message, reactions))
            }
        }
        var pending: [(message: ChatMessage, reactions: MessageReactions, ids: [String: [Int]])] = []
        if !toFetch.isEmpty {
            let client = self.client, accountId = self.accountId
            await withTaskGroup(of: (ChatMessage, MessageReactions, MessageReactors.Response)?.self) { group in
                var running = 0
                for entry in toFetch {
                    if running == Self.metadataConcurrencyLimit {
                        if let found = await group.next(), let found {
                            pending.append((found.0, found.1, MessageReactors.contactIds(found.2)))
                        }
                        running -= 1
                    }
                    group.addTask {
                        guard
                            let response = try? await client.request(
                                "get_message_reactions", [accountId, entry.message.id],
                                as: MessageReactors.Response?.self) ?? nil
                        else { return nil }
                        return (entry.message, entry.reactions, response)
                    }
                    running += 1
                }
                for await found in group {
                    if let found {
                        pending.append((found.0, found.1, MessageReactors.contactIds(found.2)))
                    }
                }
            }
        }
        let wanted = Set(pending.flatMap { $0.ids.values.joined() })
        guard !wanted.isEmpty,
            let contacts = try? await client.request(
                "get_contacts_by_ids", [accountId, wanted.sorted()], as: [Int: ContactInfo].self)
        else { return result }
        for item in pending {
            let byEmoji = item.ids.mapValues { $0.compactMap { contacts[$0] } }
            result[item.message.id] = MessageReactors(reactions: item.reactions, byEmoji: byEmoji)
        }
        return result
    }

    private func readCalls(of loaded: [ChatMessage]) async -> [Int: CallInfo] {
        let callMessages = loaded.filter { $0.viewType == "Call" }
        guard !callMessages.isEmpty else { return [:] }
        let existing = self.calls
        let client = self.client, accountId = self.accountId
        var calls: [Int: CallInfo] = [:]
        await withTaskGroup(of: (Int, CallInfo?).self) { group in
            var running = 0
            for message in callMessages {
                if running == Self.metadataConcurrencyLimit {
                    if let (id, info) = await group.next(), let info { calls[id] = info }
                    running -= 1
                }
                let fallback = existing[message.id]
                group.addTask {
                    do {
                        let info = try await client.request("call_info", [accountId, message.id], as: CallInfo.self)
                        return (message.id, info)
                    } catch {
                        return (message.id, fallback)
                    }
                }
                running += 1
            }
            for await (id, info) in group {
                if let info { calls[id] = info }
            }
        }
        return calls
    }

    private func load() async {
        let requestVersion = pageRevision
        // Read before any await: the screen may appear while this load waits, after its chat counted nothing fresh.
        let wasVisible = isVisible
        // Snapshot before starting `getMessageIds` so a send or jump during the load is never overwritten.
        let generation = localGeneration, version = pageRevision, revision = refreshRevision
        let shouldReadDraft = !hasReadDraft || recoveredDraft != nil
        do {
            async let chatTask = client.getFullChatById(accountId: accountId, chatId: chatId)
            async let orderedIdsTask = client.getMessageIds(accountId: accountId, chatId: chatId)
            async let pinnedIdsTask = client.request("get_pinned_messages", [accountId, chatId], as: [Int].self)
            async let draftRead: Void = { if shouldReadDraft { await readDraft() } }()

            let chat = try await chatTask

            // Start peer / members and first-unread lookups concurrently with the remaining wave-1 tasks.
            let singleContactId: Int? =
                (chat.chatType == "Single" && !chat.isSelfTalk && !chat.isDeviceChat)
                ? chat.contactIds?.first(where: { $0 != 1 }) : nil
            let memberIds = chat.contactIds ?? []
            let needsMembers = singleContactId == nil && !memberIds.isEmpty && resolvedMemberIds != memberIds
            let shouldFindUnread = opensAtFirstUnread && !readUnreadBoundary && (chat.freshMessageCounter ?? 0) > 0

            async let peerTask: Result<PeerContact, Error>? = {
                guard let contactId = singleContactId else { return nil }
                do { return .success(try await client.peerContact(accountId: accountId, contactId: contactId)) } catch {
                    return .failure(error)
                }
            }()
            async let membersTask: [PeerContact]? = {
                guard needsMembers else { return nil }
                return await client.peerContacts(accountId: accountId, ids: memberIds)
            }()
            async let unreadTask: Int?? = {
                guard shouldFindUnread else { return nil }
                // shortcut: core walks back one message at a time, slow on thousands never seen; fine for real chats.
                do {
                    return .some(
                        try await client.request("get_first_unread_message_of_chat", [accountId, chatId], as: Int?.self))
                } catch {
                    // The chat opens at the newest message; the next load asks again.
                    return nil
                }
            }()

            // Publish in strict order: peer -> draft -> chat, so the header and composer settle once.
            // Group members resolve concurrently with `get_messages` and publish alongside the rows.
            if let contactId = singleContactId, let peerResult = await peerTask {
                switch peerResult {
                case .success(let contact):
                    peer = contact
                    members = [contact]
                    resolvedMemberIds = [contactId]
                case .failure:
                    if peer?.id != contactId { peer = nil }
                }
            } else {
                peer = nil
                if memberIds.isEmpty {
                    members = []
                    resolvedMemberIds = []
                }
            }
            await draftRead
            self.chat = chat

            var found: Int??
            if shouldFindUnread {
                found = await unreadTask
            } else if opensAtFirstUnread, !readUnreadBoundary, wasVisible {
                // On screen with nothing fresh: what arrives now is read as it lands. Before that, a message
                // still being fetched for the tapped notification may yet arrive.
                readUnreadBoundary = true
            }

            let orderedIds = try await orderedIdsTask
            var seen: Set<Int> = []
            let ids = orderedIds.filter { seen.insert($0).inserted }
            // A backlog longer than the newest page opens on the page around it, unless a send already asked
            // for the newest end.
            if case .some(.some(let boundary)) = found, includedId == nil, !retainsPages, generation == localGeneration,
                version == pageRevision,
                Self.pageStart(ids, pageSize: pageSize, including: boundary) < max(0, ids.count - pageSize)
            {
                includedId = boundary
            }
            let destination = includedId
            let range = pageRange(in: ids, including: destination)
            let page = Array(ids[range])
            let reuse = requestedEdge != nil && loadedRevision == revision
            let previous = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            var fetched: [Int: ChatMessage] = reuse ? previous : [:]
            var fetchedSaveLinks: [Int: MessageSaveLink] = reuse ? saveLinks : [:]
            var fetchedUnencryptedIds: Set<Int> = reuse ? unencryptedIds : []
            var fallbacks: [Int: RecoveredMessage] = reuse ? fallbackRows.filter { page.contains($0.key) } : [:]
            let missing = page.filter { fetched[$0] == nil && fallbacks[$0] == nil }
            let chunks: [[Int]] = stride(from: 0, to: missing.count, by: Self.messageFetchChunkSize).map { start in
                Array(missing[start..<min(start + Self.messageFetchChunkSize, missing.count)])
            }
            var loadedById: [Int: LoadedMessage] = [:]
            if chunks.count == 1, let only = chunks.first {
                loadedById = try await client.request("get_messages", [accountId, only], as: [Int: LoadedMessage].self)
            } else if chunks.count > 1 {
                let client = self.client, accountId = self.accountId
                try await withThrowingTaskGroup(of: [Int: LoadedMessage].self) { group in
                    var running = 0
                    for chunk in chunks {
                        if running == Self.metadataConcurrencyLimit {
                            if let partial = try await group.next() {
                                for (id, value) in partial { loadedById[id] = value }
                            }
                            running -= 1
                        }
                        group.addTask {
                            try await client.request("get_messages", [accountId, chunk], as: [Int: LoadedMessage].self)
                        }
                        running += 1
                    }
                    for try await partial in group {
                        for (id, value) in partial { loadedById[id] = value }
                    }
                }
            }
            for id in missing {
                guard let value = loadedById[id] else { continue }
                switch value {
                case .message(let message, let saveLink, let isEncrypted):
                    fetched[id] = message.showingPendingAttachment()
                    if saveLink.savedMessageId != nil || saveLink.originalMsgId != nil {
                        fetchedSaveLinks[id] = saveLink
                    } else {
                        fetchedSaveLinks.removeValue(forKey: id)
                    }
                    if isEncrypted {
                        fetchedUnencryptedIds.remove(id)
                    } else {
                        fetchedUnencryptedIds.insert(id)
                    }
                case .error:
                    if let cached = previous[id] {
                        fetched[id] = cached
                        if let link = saveLinks[id] { fetchedSaveLinks[id] = link }
                        if unencryptedIds.contains(id) { fetchedUnencryptedIds.insert(id) }
                    } else {
                        fallbacks[id] = await fallbackMessage(id, chat: chat) ?? fallbackRows[id]
                    }
                }
            }
            for id in page {
                guard let message = fetched[id], let full = await fullText(of: message), full != message.text else { continue }
                fetched[id] = message.withText(full)
            }
            let loaded = page.compactMap { fetched[$0] }
            let target = destination.flatMap { id in loaded.firstIndex(where: { $0.id == id }) }
            let visible =
                requestedEdge == .newer
                ? loaded.lastIndex(where: { visibleIds.contains($0.id) })
                : loaded.firstIndex(where: { visibleIds.contains($0.id) })
            let warmEnd =
                (target ?? visible).map { min(loaded.count, max(Self.preparedRows, $0 + Self.preparedRows / 2)) } ?? loaded.count
            let warmSlice = loaded[..<warmEnd].suffix(Self.preparedRows)

            // Prepare media and resolve per-message metadata + pinned messages concurrently before publishing.
            // A failed pin read keeps the existing pins instead of blocking the whole history.
            let pinnedIds = try? await pinnedIdsTask
            let knownLoaded = Dictionary(loaded.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let missingPins = (pinnedIds ?? []).filter { knownLoaded[$0] == nil }
            let quotedImageIds = Set(loaded.compactMap { $0.quote?.image != nil ? $0.quote?.messageId : nil })
            let missingQuotes = Array(quotedImageIds.filter { knownLoaded[$0] == nil && quoteSpoilerState[$0] == nil })
            async let mediaPrep: Void = prepare(warmSlice)
            async let callsTask = readCalls(of: loaded)
            async let reactorsTask = readReactors(of: loaded)
            async let vcardsTask = readVCards(of: loaded)
            async let fetchedPinsTask =
                missingPins.isEmpty ? [:] : (try? await client.getMessages(accountId: accountId, messageIds: missingPins))
            async let fetchedQuotesTask =
                missingQuotes.isEmpty ? [:] : (try? await client.getMessages(accountId: accountId, messageIds: missingQuotes))

            let (_, calls, reactors, vcards, fetchedPins, fetchedQuotes, resolvedMembers) = await (
                mediaPrep, callsTask, reactorsTask, vcardsTask, fetchedPinsTask, fetchedQuotesTask, membersTask
            )
            let resolvedPins: [ChatMessage]? = pinnedIds.flatMap { ids in
                guard let fetchedPins else { return nil }
                return ids.compactMap {
                    if let hit = knownLoaded[$0] { return hit }
                    if case .message(let message) = fetchedPins[$0] { return message }
                    return nil
                }
            }
            var nextQuoteSpoilers = quoteSpoilerState
            for id in quotedImageIds {
                if let hit = knownLoaded[id] {
                    nextQuoteSpoilers[id] = hit.isSpoiler
                } else if let fetchedQuotes {
                    if case .message(let message) = fetchedQuotes[id] {
                        nextQuoteSpoilers[id] = message.isSpoiler
                    } else if nextQuoteSpoilers[id] == nil {
                        nextQuoteSpoilers[id] = true
                    }
                }
            }
            // A send or a second jump supersedes the page that was being prepared.
            guard generation == localGeneration, destination == includedId, version == pageRevision else { return reload() }
            if let resolvedMembers, !resolvedMembers.isEmpty {
                members = resolvedMembers
                resolvedMemberIds = memberIds
            }
            let loadedIds = Set(loaded.map(\.id))
            self.calls = calls
            self.reactors = reactors
            self.vcards = vcards
            self.quoteSpoilerState = nextQuoteSpoilers
            self.saveLinks = fetchedSaveLinks.filter { loadedIds.contains($0.key) }
            self.unencryptedIds = fetchedUnencryptedIds.intersection(loadedIds)
            hasNewer = range.upperBound < ids.count
            newestId = ids.last
            hasOlder = range.lowerBound > 0
            pageIds = page
            fallbackRows = fallbacks
            loadedRevision = revision
            requestedEdge = nil
            failedEdge = nil
            // Core stores a message before send_msg answers, so this load may hold it already: it takes its pending
            // row's key instead of showing as a second row until the answer comes.
            let shown = Set(messages.map(\.id))
            for pending in inFlight.values.sorted(by: { $0.id > $1.id }) where sentIds[pending.id] == nil {
                guard
                    let sent = loaded.first(where: {
                        $0.isOutgoing && !shown.contains($0.id) && rowKeys[$0.id] == nil && $0.text == pending.text
                    })
                else { continue }
                rowKeys[sent.id] = pending.id
                sentIds[pending.id] = sent.id
            }
            // Rows still sending stay at the end until their message is in the list; they follow the newest only.
            let sending =
                hasNewer
                ? []
                : inFlight.values.sorted { $0.id > $1.id }
                    .filter { sentIds[$0.id].map { !loadedIds.contains($0) } ?? true }
            loadedAnchor = destination
            if let found {
                unreadBoundaryId = found
                readUnreadBoundary = true
            }
            // Publish pinned and messages together so the pinned bar never shifts the history after frame 0.
            if let resolvedPins { pinned = resolvedPins }
            messages = loaded + sending
            historyReadError = nil
            error = nil
            if isVisible {
                // Noticed only clears the badge; seen sends the read receipt and syncs the read state to other devices.
                let unseen = messages.filter { !$0.isOutgoing && $0.state < 16 }.map(\.id)  // 16: DC_STATE_IN_SEEN
                if !unseen.isEmpty { try await client.markseenMsgs(accountId: accountId, messageIds: unseen) }
                try await client.marknoticedChat(accountId: accountId, chatId: chatId)
            }
        } catch {
            guard requestVersion == pageRevision else { return }
            failedEdge = requestedEdge
            requestedEdge = nil
            historyReadError = error.localizedDescription
            self.error = error.localizedDescription
        }
    }

    // MARK: - vCards

    func makeVCard(contactIds: [Int]) async throws -> String {
        try await client.makeVCard(accountId: accountId, contactIds: contactIds)
    }

    func importVCard(file: String) async throws -> [Int] {
        try await client.importVCard(accountId: accountId, path: file)
    }

    /// Resolves a vCard contact's current relation to this profile (own, known, blocked or unknown).
    func vcardContactStatus(for addr: String, ownAddress: String? = nil) async -> VCardContactStatus {
        let own: String?
        if let ownAddress {
            own = ownAddress
        } else {
            own = (try? await client.getContact(accountId: accountId, contactId: 1))?.address
        }
        return await Self.resolveVCardStatus(client: client, accountId: accountId, addr: addr, ownAddress: own)
    }

    private nonisolated static func resolveVCardStatus(
        client: any CoreClient, accountId: Int, addr: String, ownAddress: String?
    ) async -> VCardContactStatus {
        if let ownAddress, !ownAddress.isEmpty, ownAddress.caseInsensitiveCompare(addr) == .orderedSame {
            return .own
        }
        guard let resolution = try? await client.resolveChatAddress(addr, accountId: accountId) else {
            return .unknown
        }
        switch resolution {
        case .known(let id): return id == 1 ? .own : .known(id)
        case .blocked: return .blocked
        case .unknown: return .unknown
        }
    }

    /// Refreshes one message's cached vCard status after an import without waiting for a full reload.
    func refreshVCardStatus(for messageId: Int) async {
        guard let existing = vcards[messageId], let first = existing.contacts.first else { return }
        let status = await vcardContactStatus(for: first.addr)
        guard vcards[messageId]?.file == existing.file else { return }
        vcards[messageId] = VCardMessageData(file: existing.file, contacts: existing.contacts, firstStatus: status)
    }

    enum VCardContactResolution: Equatable, Sendable {
        case contact(Int)
        case unavailable
        case noValidContacts
    }

    /// Resolves a single-contact vCard to a regular contact id (> 9), importing first for unknown or keyed cards.
    func resolveVCardContactId(for messageId: Int, vcard: VCardMessageData) async throws -> VCardContactResolution {
        switch vcard.firstStatus {
        case .blocked, .own:
            return .unavailable
        case .known(let id) where vcard.contacts.first?.key == nil:
            return id > 9 ? .contact(id) : .unavailable
        case .known, .unknown:
            // Keyed vCards always import first so the exact key identity is opened.
            let ids = try await importVCard(file: vcard.file)
            await refreshVCardStatus(for: messageId)
            return await matchingImportedContact(ids: ids, address: vcard.contacts.first?.addr)
        }
    }

    private func matchingImportedContact(ids: [Int], address: String?) async -> VCardContactResolution {
        var firstFallback: PeerContact?
        for id in ids where id > 9 {
            guard let contact = try? await client.peerContact(accountId: accountId, contactId: id) else { continue }
            if let address, contact.address.caseInsensitiveCompare(address) == .orderedSame {
                return contact.isBlocked ? .unavailable : .contact(id)
            }
            if firstFallback == nil { firstFallback = contact }
        }
        if let fallback = firstFallback {
            return fallback.isBlocked ? .unavailable : .contact(fallback.id)
        }
        return .noValidContacts
    }

    private func readVCards(of loaded: [ChatMessage]) async -> [Int: VCardMessageData] {
        let vcardMessages = loaded.filter {
            guard let file = $0.file else { return false }
            return $0.viewType == "Vcard" || ($0.viewType == "File" && file.lowercased().hasSuffix(".vcf"))
        }
        guard !vcardMessages.isEmpty else { return [:] }
        let ownAddress = (try? await client.getContact(accountId: accountId, contactId: 1))?.address
        let existing = self.vcards
        let client = self.client, accountId = self.accountId
        var result: [Int: VCardMessageData] = [:]
        await withTaskGroup(of: (Int, VCardMessageData)?.self) { group in
            var running = 0
            for message in vcardMessages {
                guard let file = message.file else { continue }
                if running == Self.metadataConcurrencyLimit {
                    if let (id, data) = await group.next() ?? nil { result[id] = data }
                    running -= 1
                }
                let cached = existing[message.id]?.file == file ? existing[message.id]?.contacts : nil
                group.addTask {
                    let contacts: [VCardContact]
                    if let cached {
                        contacts = cached
                    } else if let parsed = try? await client.parseVCard(path: file) {
                        contacts = parsed
                    } else {
                        return nil
                    }
                    guard let first = contacts.first else { return nil }
                    let status: VCardContactStatus =
                        contacts.count == 1
                        ? await Self.resolveVCardStatus(
                            client: client, accountId: accountId, addr: first.addr, ownAddress: ownAddress)
                        : .unknown
                    return (message.id, VCardMessageData(file: file, contacts: contacts, firstStatus: status))
                }
                running += 1
            }
            for await item in group {
                if let (id, data) = item { result[id] = data }
            }
        }
        return result
    }
}

extension ChatMessage {
    /// A large attachment arrives first as a text placeholder ending in " [Image – 1.10 MiB]" and the file follows
    /// later. Show the placeholder as the photo, video or file it becomes, with its download button or spinner.
    func showingPendingAttachment() -> ChatMessage {
        guard viewType == "Text", ["Available", "InProgress", "Failure"].contains(downloadState ?? "Done"), (fileBytes ?? 0) > 0,
            let data = try? JSONEncoder().encode(self),
            var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return self }
        // Core only gives the coming type in that localized suffix; size and duration tell it apart instead.
        let hasSize = dimensionsWidth > 0 && dimensionsHeight > 0
        json["viewType"] = hasSize ? ((duration ?? 0) > 0 ? "Video" : "Image") : "File"
        json["text"] = text.replacing(/\ ?\[[^\[\]]* – [^\[\]]*\]$/, with: "")
        guard let patched = try? JSONSerialization.data(withJSONObject: json),
            let message = try? JSONDecoder().decode(ChatMessage.self, from: patched)
        else { return self }
        return message
    }
}

extension ChatMessage {
    /// Core gave up sending it (state 24, OutFailed).
    var isFailed: Bool { isOutgoing && state == 24 }

    /// The message with another text, for a text core shortened.
    func withText(_ text: String) -> ChatMessage {
        guard let data = try? JSONEncoder().encode(self),
            var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return self }
        json["text"] = text
        guard let patched = try? JSONSerialization.data(withJSONObject: json),
            let message = try? JSONDecoder().decode(ChatMessage.self, from: patched)
        else { return self }
        return message
    }
}

extension ChatStore {
    /// Rows around the destination whose pictures and voice waveforms are decoded before they are shown.
    static let preparedRows = 30
}

private extension ComposerMode {
    var quoted: ChatMessage? { if case .reply(let message) = self { message } else { nil } }
}

extension ChatMessage {
    /// The quote core writes for this message, so the sending row shows what the sent one will: its text, or for a
    /// message without text core's summary, such as "📷 Image". `appName`, `contactName` and `call`: a webxdc app's
    /// name, a shared contact's name and how a call went, when known.
    func quotedText(appName: String? = nil, contactName: String? = nil, call: CallInfo? = nil) -> String {
        guard text.isEmpty else { return text }
        let summary: String? =
            switch viewType {
            case "Image": "📷 " + stock(9)
            case "Video": "🎥 " + stock(10)
            case "Gif": stock(23)
            case "Sticker": stock(67)
            case "Voice": "🎤 " + stock(7)
            case "Audio": "🎵 " + (fileName ?? stock(11))
            case "File": "📎 " + (fileName ?? stock(12))
            case "Webxdc": appName.map { "📱 " + $0 }
            case "Vcard": contactName.map { "👤 " + $0 }
            case "Call": callSummary(call)
            case "Text" where systemMessageType == "LocationOnly": stock(66)
            default: nil
            }
        guard let summary else { return text }
        return isForwarded == true ? stock(97) + ": " + summary : summary
    }

    private func callSummary(_ call: CallInfo?) -> String {
        let video = call?.hasVideo ?? false
        let name: Int =
            switch call?.state ?? .alerting {
            case .alerting, .active, .completed: isOutgoing ? (video ? 233 : 232) : (video ? 235 : 234)
            case .missed: 198
            case .declined: 196
            case .canceled: 197
            }
        return (video ? "🎥 " : "📞 ") + stock(name)
    }

    private func stock(_ id: Int) -> String {
        Bundle.main.localizedString(forKey: "stock.\(id)", value: nil, table: StockStrings.table)
    }

    /// A local outgoing row (text, or a link preview picture with its caption) shown while core encrypts and stores the message (state 20 = pending, clock).
    static func pending(
        id: Int, chatId: Int, text: String, replyingTo quoted: ChatMessage?, quotedText: String? = nil,
        fragment: String? = nil,
        image: (file: URL, width: Int, height: Int)? = nil, now: Date = .now
    ) -> ChatMessage? {
        let time = Int64(now.timeIntervalSince1970)
        var json: [String: Any] = [
            "id": id, "chatId": chatId, "fromId": 1, "text": text, "state": 20,
            "timestamp": time, "sortTimestamp": time, "receivedTimestamp": time,
            "sender": ["id": 1, "displayName": "", "address": "", "color": "#000000"],
            "viewType": "Text", "dimensionsWidth": 0, "dimensionsHeight": 0, "isInfo": false, "systemMessageType": "Unknown",
        ]
        if let image {
            json["viewType"] = "Image"
            json["file"] = image.file.path
            json["fileName"] = image.file.lastPathComponent
            json["dimensionsWidth"] = image.width
            json["dimensionsHeight"] = image.height
        }
        if let fragment {
            json["quote"] = ["kind": "JustText", "text": fragment]
        } else if let quoted {
            json["quote"] = [
                "kind": "WithMessage", "text": quotedText ?? quoted.quotedText(), "messageId": quoted.id,
                "chatId": quoted.chatId,
                "authorDisplayName": quoted.sender.displayName, "authorDisplayColor": quoted.sender.color,
                "overrideSenderName": quoted.overrideSenderName as Any? ?? NSNull(),
                "image": ["Image", "Gif", "Sticker"].contains(quoted.viewType) ? quoted.file as Any? ?? NSNull() : NSNull(),
            ]
        }
        // The core model has no public memberwise init; decoding keeps the row in its exact shape.
        // If the model changes and this stops decoding, the message is still sent, just without the pending row.
        return try? JSONDecoder().decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: json))
    }
}

/// Core's link between a saved message copy and its original (`savedMessageId` on originals, `originalMsgId` on copies).
struct MessageSaveLink: Equatable, Sendable {
    let savedMessageId: Int?
    let originalMsgId: Int?
}

private struct SentMessage: Decodable, Sendable {
    let message: ChatMessage
    let isEncrypted: Bool

    private enum Keys: String, CodingKey {
        case showPadlock
    }

    init(from decoder: Decoder) throws {
        message = try ChatMessage(from: decoder)
        let fields = try decoder.container(keyedBy: Keys.self)
        isEncrypted = (try fields.decodeIfPresent(Bool.self, forKey: .showPadlock)) ?? true
    }
}

private enum LoadedMessage: Decodable, Sendable {
    case message(ChatMessage, MessageSaveLink, isEncrypted: Bool)
    case error(String)

    private enum Keys: String, CodingKey {
        case kind, error, savedMessageId, originalMsgId, showPadlock
    }

    init(from decoder: Decoder) throws {
        do {
            let fields = try decoder.container(keyedBy: Keys.self)
            switch try fields.decode(String.self, forKey: .kind) {
            case "message":
                let message = try ChatMessage(from: decoder)
                let saved = try fields.decodeIfPresent(Int.self, forKey: .savedMessageId).flatMap { $0 > 0 ? $0 : nil }
                let original = try fields.decodeIfPresent(Int.self, forKey: .originalMsgId).flatMap { $0 > 0 ? $0 : nil }
                let isEncrypted = (try fields.decodeIfPresent(Bool.self, forKey: .showPadlock)) ?? true
                self = .message(
                    message, MessageSaveLink(savedMessageId: saved, originalMsgId: original), isEncrypted: isEncrypted)
            case "loadingError":
                self = .error(try fields.decode(String.self, forKey: .error))
            default:
                self = .error(CoreError.invalidResponse.localizedDescription)
            }
        } catch {
            // Isolate per-message decoding failures so one malformed entry falls back instead of failing the page.
            self = .error(error.localizedDescription)
        }
    }
}
