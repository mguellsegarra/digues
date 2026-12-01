import Chatmail
import SwiftUI

@MainActor @Observable
final class ChatStore {
    let accountId: Int
    let chatId: Int
    /// Where the messages sent with their link preview removed are remembered.
    let linkPreviewDefaults: UserDefaults
    private(set) var chat: ChatInfo?
    private(set) var messages: [ChatMessage] = []
    private(set) var error: String?
    /// The other person in a one-to-one chat, for "last seen" and peer info.
    private(set) var peer: PeerContact?
    /// Pinned messages, oldest first (core order).
    private(set) var pinned: [ChatMessage] = []
    /// The draft core holds for this chat (typed earlier, or written by a link), until a send uses it.
    private(set) var draft: String?
    /// The message that draft replies to.
    private(set) var draftReply: ChatMessage?
    /// The loaded page stops short of the newest message: the reader jumped back.
    private(set) var hasNewer = false
    /// `call_info` of the loaded call messages, by message id.
    private(set) var calls: [Int: CallInfo] = [:]
    private let client: any CoreClient
    private let reloader = Coalescer()
    private let prepare: @MainActor (ArraySlice<ChatMessage>) async -> Void
    /// Only a visible chat may mark its messages noticed; late reloads after navigation must not.
    var isVisible = false

    /// shortcut: loads one page, the newest or a jump target's; page older messages if long chats need it.
    private let pageSize = 100
    /// Rows kept above a jump target, so it doesn't land on the first loaded row.
    private nonisolated static let jumpContext = 20
    /// An older message whose page is loaded instead of the newest (a pinned message or search result to jump to),
    /// until the reader returns.
    private var includedId: Int?
    private var loadedAnchor: Int?
    /// Bumped when a sent message is shown, so a load that read the id list before it can't drop it again.
    private var localGeneration = 0
    /// Row key per sent message: the pending id its row was first shown with, so the history keeps that cell.
    private(set) var rowKeys: [Int: Int] = [:]
    /// Pending rows whose send hasn't been swapped for the core message yet, kept across reloads.
    private var inFlight: [Int: ChatMessage] = [:]
    /// Core id per pending id once `send_msg` returned.
    private var sentIds: [Int: Int] = [:]
    private var nextPendingId = -1
    /// Waiting attachments already asked for, so each reload doesn't ask again.
    private var requestedDownloads: Set<Int> = []

    init(
        client: any CoreClient, accountId: Int, chatId: Int, including messageId: Int? = nil,
        prepareMedia: @escaping @MainActor (ArraySlice<ChatMessage>) async -> Void = { await ChatStore.prepareMedia($0) },
        linkPreviewDefaults: UserDefaults = .standard
    ) {
        prepare = prepareMedia
        self.linkPreviewDefaults = linkPreviewDefaults
        self.client = client
        self.accountId = accountId
        self.chatId = chatId
        self.includedId = messageId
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
        default: break
        }
    }

    func reload() { reloader.run { await self.load() } }

    /// Like `reload`, in the same queue, but returns when it and any refresh asked for meanwhile ended: the chat list
    /// awaits it before pushing the chat (ChatPreload).
    func loadNow() async { await reloader.run { await self.load() }.value }

    /// Sends text, or applies an edit when `mode` is `.edit`. Returns false on failure so the caller keeps the text.
    /// A new message shows at once as a pending row (clock) and becomes the core message in the same row.
    /// With `linkPreview`, its image goes as the message's picture and `text` as its caption.
    func send(
        _ text: String, mode: ComposerMode? = nil, hidesLinkPreview: Bool = false, linkPreview: LinkPreview? = nil
    ) async -> Bool {
        if case .edit(let message) = mode {
            return await perform { try await client.sendEditRequest(accountId: accountId, messageId: message.id, newText: text) }
        }
        let pendingId = nextPendingId
        nextPendingId -= 1
        let leavesJump = hasNewer
        includedId = nil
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
            id: pendingId, chatId: chatId, text: text, replyingTo: mode?.quoted, image: image)
        {
            inFlight[pendingId] = placeholder
            localGeneration += 1
            if !leavesJump { messages.append(placeholder) }
        }
        // The sent message belongs after the newest one: that page arrives with the pending row in it. Not awaited,
        // so a stream of events can't hold the send back.
        if leavesJump { reload() }
        do {
            let id = try await client.sendMsg(
                accountId: accountId, chatId: chatId,
                data: MessageData(
                    text: text, viewtype: image == nil ? nil : "Image", file: image?.file.path,
                    filename: image?.file.lastPathComponent, quotedMessageId: mode?.quotedId))
            if hidesLinkPreview { LinkPreviewStore.setHidden(true, accountId: accountId, messageId: id, in: linkPreviewDefaults) }
            rowKeys[id] = pendingId
            sentIds[pendingId] = id
            await showSent(id, replacing: pendingId)
            await removeDraft()
            reload()
            return true
        } catch {
            // Nothing reached core, so there is nothing to retry from the row: drop it and let the composer restore the text.
            inFlight[pendingId] = nil
            localGeneration += 1
            messages.removeAll { $0.id == pendingId }
            self.error = error.localizedDescription
            return false
        }
    }

    /// Sends each attachment as its own message; the caption goes with the last one (no albums).
    /// Returns the attachments not sent (empty on success), so a retry doesn't send the first ones twice.
    func send(_ attachments: [OutgoingAttachment], caption: String?, quoting: ChatMessage? = nil) async -> [OutgoingAttachment] {
        var sent = 0
        includedId = nil  // What is sent belongs after the newest message.
        let done = await perform {
            for (index, item) in attachments.enumerated() {
                let isLast = index == attachments.count - 1
                _ = try await client.sendMsg(
                    accountId: accountId, chatId: chatId,
                    data: MessageData(
                        text: isLast ? caption : nil, viewtype: item.viewtype, file: item.url.path,
                        filename: item.filename, quotedMessageId: index == 0 ? quoting?.id : nil))
                sent += 1
            }
        }
        if !done, sent > 0 { reload() }
        return Array(attachments.dropFirst(sent))
    }

    /// Makes the next loads show `messageId`'s page (with some rows above it) so the history can jump to it.
    /// Stickers received or sent in any chat of this profile, newest first, one per file; empty when core can't say.
    func stickersInChats(limit: Int = 60) async -> [String] {
        let params: [any Encodable & Sendable] = [accountId, nil as Int?, "Sticker", nil as String?, nil as String?]
        guard let ids = try? await client.request("get_chat_media", params, as: [Int].self), !ids.isEmpty else { return [] }
        // Core keeps one blob per content, so repeats of a sticker share a file.
        let newest = Array(ids.suffix(limit * 2).reversed())
        guard let found = try? await client.getMessages(accountId: accountId, messageIds: newest) else { return [] }
        var seen = Set<String>()
        let files = newest.compactMap { id -> String? in
            guard case .message(let message) = found[id], let file = message.file, seen.insert(file).inserted else { return nil }
            return file
        }
        return Array(files.prefix(limit))
    }

    func include(_ messageId: Int) {
        guard messageId != includedId else { return }
        if loadedAnchor == includedId, messages.contains(where: { $0.id == messageId }) { return }
        includedId = messageId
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

    /// Drops a jump and loads the newest page.
    func showNewest() {
        guard includedId != nil else { return }
        includedId = nil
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
        let message = try? await client.getMessage(accountId: accountId, messageId: id)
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

    private func removeDraft() async {
        guard draft != nil || draftReply != nil else { return }
        do {
            _ = try await client.request("remove_draft", [accountId, chatId], as: CoreNull.self)
            (draft, draftReply) = (nil, nil)
        } catch {
            // The draft stays; the next save retries.
        }
    }

    /// Keeps unsent composer text, and the message it replies to, in core so the chat opens with it next time.
    func saveDraft(_ text: String, replyingTo reply: ChatMessage?) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != (draft ?? "") || reply?.id != draftReply?.id else { return }
        guard !text.isEmpty || reply != nil else { return await removeDraft() }
        do {
            try await client.setDraft(accountId: accountId, chatId: chatId, text: text, quotedMessageId: reply?.id)
            (draft, draftReply) = (text.isEmpty ? nil : text, reply)
        } catch {
            // The old draft stays; the next save retries.
        }
    }

    func react(_ message: ChatMessage, _ emoji: String?) async {
        _ = await perform {
            _ = try await client.sendReaction(
                accountId: accountId, messageId: message.id,
                reaction: emoji.map { [$0] } ?? [])
        }
    }

    func delete(_ message: ChatMessage, forAll: Bool) async {
        _ = await perform {
            if forAll {
                try await client.deleteMessagesForAll(accountId: accountId, messageIds: [message.id])
            } else {
                try await client.deleteMessages(accountId: accountId, messageIds: [message.id])
            }
        }
    }

    func setPinned(_ message: ChatMessage, _ isPinned: Bool) async {
        _ = await perform {
            _ = try await client.request("set_pinned_message_state", [accountId, message.id, isPinned], as: CoreNull.self)
        }
    }

    func forward(_ message: ChatMessage, to chatId: Int) async {
        _ = await perform { try await client.forwardMessages(accountId: accountId, messageIds: [message.id], chatId: chatId) }
    }

    func download(_ message: ChatMessage) async {
        _ = await perform { try await client.downloadFullMessage(accountId: accountId, messageId: message.id) }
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

    private func load() async {
        do {
            let chat = try await client.getFullChatById(accountId: accountId, chatId: chatId)
            // The header needs the peer before the history: load it first so the title pill settles once.
            if chat.chatType == "Single", !chat.isSelfTalk, !chat.isDeviceChat,
                let contactId = chat.contactIds?.first(where: { $0 != 1 })
            {
                do {
                    peer = try await client.peerContact(accountId: accountId, contactId: contactId)
                } catch {
                    if peer?.id != contactId { peer = nil }
                }
            } else {
                peer = nil
            }
            // Read before the chat is set: the composer appears with it and takes the draft as it is created.
            if self.chat == nil, let saved = try? await client.getDraft(accountId: accountId, chatId: chatId) {
                draft = saved.text.isEmpty ? nil : saved.text
                if let quoted = saved.quote?.messageId,
                    case .message(let message)? = try? await client.getMessages(accountId: accountId, messageIds: [quoted])[
                        quoted]
                {
                    draftReply = message
                }
            }
            self.chat = chat
            let generation = localGeneration
            let ids = try await client.getMessageIds(accountId: accountId, chatId: chatId)
            let destination = includedId
            let start = Self.pageStart(ids, pageSize: pageSize, including: destination)
            let end = min(ids.count, start + pageSize)
            let page = Array(ids[start..<end])
            let results = try await client.getMessages(accountId: accountId, messageIds: page)
            let loaded = page.compactMap { id -> ChatMessage? in
                if case .message(let message) = results[id] { message.showingPendingAttachment() } else { nil }
            }
            let warmEnd =
                destination.flatMap { id in loaded.firstIndex(where: { $0.id == id }) }
                .map { min(loaded.count, max(Self.preparedRows, $0 + Self.preparedRows / 2)) } ?? loaded.count
            await prepare(loaded[..<warmEnd].suffix(Self.preparedRows))
            // A send or a second jump supersedes the page that was being prepared.
            guard generation == localGeneration, destination == includedId else { return reload() }
            // Core has no download limit, so a waiting attachment loads on its own: ask now so it shows the loading
            // ring instead of a download button.
            for message in loaded
            where message.file == nil && message.downloadState == "Available"
                && requestedDownloads.insert(message.id).inserted
            {
                Task { [client, accountId] in
                    try? await client.downloadFullMessage(accountId: accountId, messageId: message.id)
                    self.reload()
                }
            }
            let loadedIds = Set(loaded.map(\.id))
            // Before the rows, so a call bubble's first frame already says how the call went.
            var calls: [Int: CallInfo] = [:]
            for message in loaded where message.viewType == "Call" {
                do {
                    calls[message.id] = try await client.request("call_info", [accountId, message.id], as: CallInfo.self)
                } catch {
                    calls[message.id] = self.calls[message.id]
                }
            }
            guard generation == localGeneration else { return reload() }
            self.calls = calls
            hasNewer = end < ids.count
            // Rows still sending stay at the end until their message is in the list; they follow the newest only.
            let sending =
                hasNewer
                ? []
                : inFlight.values.sorted { $0.id > $1.id }
                    .filter { sentIds[$0.id].map { !loadedIds.contains($0) } ?? true }
            loadedAnchor = destination
            messages = loaded + sending
            let pinnedIds = try await client.request("get_pinned_messages", [accountId, chatId], as: [Int].self)
            let known = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let missing = pinnedIds.filter { known[$0] == nil }
            let fetched = missing.isEmpty ? [:] : try await client.getMessages(accountId: accountId, messageIds: missing)
            pinned = pinnedIds.compactMap {
                if let hit = known[$0] { return hit }
                if case .message(let message) = fetched[$0] { return message }
                return nil
            }
            error = nil
            if isVisible { try await client.marknoticedChat(accountId: accountId, chatId: chatId) }
        } catch {
            self.error = error.localizedDescription
        }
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

extension ChatStore {
    /// Rows around the destination whose pictures and voice waveforms are decoded before they are shown.
    static let preparedRows = 30

    /// Decodes what the rows' first frame needs (thumbnails, voice duration and waveform), so a row never appears
    /// with a placeholder that fills in a moment later. Cached entries return at once, so a warm reload costs nothing.
    /// Link previews come from the network and can't be waited for; they only start loading here.
    static func prepareMedia(_ messages: some Sequence<ChatMessage>) async {
        var links: [URL] = []
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for message in messages {
                guard let file = message.file, message.downloadState ?? "Done" == "Done" else {
                    // Only plain text rows get a card; a picture still downloading doesn't.
                    if LinkPreviewStore.isEnabled, message.viewType == "Text", !message.text.isEmpty,
                        let url = MessageLinks.firstWebURL(in: message.text), LinkPreviewStore.cached(url) == nil
                    {
                        links.append(url)
                    }
                    continue
                }
                // At most four decodes at once.
                if running == 4 {
                    await group.next()
                    running -= 1
                }
                switch BubbleContentKind(message) {
                case .media, .sticker:
                    let isVideo = message.viewType == "Video"
                    if BubbleImageCache.cached(file) == nil {
                        group.addTask { _ = await BubbleImageCache.load(file, isVideo: isVideo) }
                        running += 1
                    }
                case .voice:
                    let url = URL(fileURLWithPath: file)
                    if VoiceWaveforms.cached(url) == nil {
                        group.addTask { _ = try? await VoiceWaveforms.shared.envelope(url) }
                        running += 1
                    }
                case .text, .file, .emoji, .call:
                    break
                }
            }
        }
        guard !links.isEmpty, PowerSaving.shared.allows(.preloadMedia) else { return }
        // One at a time, newest first; the caller doesn't wait for the network.
        Task { [links] in
            // Turning received previews off stops the queue even while sending ones keep fetching allowed.
            for url in links.reversed() where LinkPreviewStore.isEnabled { _ = await LinkPreviewStore.load(url) }
        }
    }
}

private extension ComposerMode {
    var quoted: ChatMessage? { if case .reply(let message) = self { message } else { nil } }
    var quotedId: Int? { quoted?.id }
}

extension ChatMessage {
    /// A local outgoing row (text, or a link preview picture with its caption) shown while core encrypts and stores the message (state 20 = pending, clock).
    static func pending(
        id: Int, chatId: Int, text: String, replyingTo quoted: ChatMessage?,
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
        if let quoted {
            json["quote"] = [
                "kind": "WithMessage", "text": quoted.text, "messageId": quoted.id, "chatId": chatId,
                "authorDisplayName": quoted.sender.displayName, "authorDisplayColor": quoted.sender.color,
                "overrideSenderName": quoted.overrideSenderName as Any? ?? NSNull(),
            ]
        }
        // The core model has no public memberwise init; decoding keeps the row in its exact shape.
        // If the model changes and this stops decoding, the message is still sent, just without the pending row.
        return try? JSONDecoder().decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: json))
    }
}
