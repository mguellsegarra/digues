import Chatmail
import SwiftUI

@MainActor @Observable
final class ChatStore {
    let accountId: Int
    let chatId: Int
    private(set) var chat: ChatInfo?
    private(set) var messages: [ChatMessage] = []
    private(set) var error: String?
    /// The other person in a one-to-one chat, for "last seen" and peer info.
    private(set) var peer: PeerContact?
    /// Pinned messages, oldest first (core order).
    private(set) var pinned: [ChatMessage] = []
    private let client: any CoreClient
    private let reloader = Coalescer()
    /// Only a visible chat may mark its messages noticed; late reloads after navigation must not.
    var isVisible = false

    /// shortcut: loads only the newest page; page older messages if long chats need it.
    private let pageSize = 100
    /// Rows kept above a jump target, so it doesn't land on the first loaded row.
    private nonisolated static let jumpContext = 20
    /// An older message the history must keep loaded (a pinned message or search result to jump to).
    private var includedId: Int?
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

    init(client: any CoreClient, accountId: Int, chatId: Int) {
        self.client = client
        self.accountId = accountId
        self.chatId = chatId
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

    /// Loads now and returns when done: the chat list awaits it before pushing the chat (ChatPreload).
    func loadNow() async { await load() }

    /// Sends text, or applies an edit when `mode` is `.edit`. Returns false on failure so the caller keeps the text.
    /// A new message shows at once as a pending row (clock) and becomes the core message in the same row.
    func send(_ text: String, mode: ComposerMode? = nil) async -> Bool {
        if case .edit(let message) = mode {
            return await perform { try await client.sendEditRequest(accountId: accountId, messageId: message.id, newText: text) }
        }
        let pendingId = nextPendingId
        nextPendingId -= 1
        let placeholder = ChatMessage.pending(id: pendingId, chatId: chatId, text: text, replyingTo: mode?.quoted)
        inFlight[pendingId] = placeholder
        localGeneration += 1
        messages.append(placeholder)
        do {
            let id = try await client.sendMsg(accountId: accountId, chatId: chatId,
                                              data: MessageData(text: text, quotedMessageId: mode?.quotedId))
            rowKeys[id] = pendingId
            sentIds[pendingId] = id
            await showSent(id, replacing: pendingId)
            reload()
            return true
        } catch {
            // Nothing reached core, so there is nothing to retry from the row: drop it and let the composer restore the text.
            inFlight[pendingId] = nil
            localGeneration += 1
            messages.removeAll { $0.id == pendingId }
            self.error = String(describing: error)
            return false
        }
    }

    /// Sends each attachment as its own message; the caption goes with the last one (no albums).
    /// Returns the attachments not sent (empty on success), so a retry doesn't send the first ones twice.
    func send(_ attachments: [OutgoingAttachment], caption: String?, quoting: ChatMessage? = nil) async -> [OutgoingAttachment] {
        var sent = 0
        let done = await perform {
            for (index, item) in attachments.enumerated() {
                let isLast = index == attachments.count - 1
                _ = try await client.sendMsg(accountId: accountId, chatId: chatId, data: MessageData(
                    text: isLast ? caption : nil, viewtype: item.viewtype, file: item.url.path,
                    filename: item.filename, quotedMessageId: index == 0 ? quoting?.id : nil))
                sent += 1
            }
        }
        if !done, sent > 0 { reload() }
        return Array(attachments.dropFirst(sent))
    }

    /// Makes the next loads include `messageId` (and some rows above it) so the history can jump to it.
    func include(_ messageId: Int) {
        guard !messages.contains(where: { $0.id == messageId }) else { return }
        includedId = messageId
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
            if let message, !alreadyLoaded { messages.append(message) }
            return
        }
        if let message, !alreadyLoaded { messages[index] = message } else { messages.remove(at: index) }
    }

    func react(_ message: ChatMessage, _ emoji: String?) async {
        _ = await perform {
            _ = try await client.sendReaction(accountId: accountId, messageId: message.id,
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
            self.error = String(describing: error)
            return false
        }
    }

    private func load() async {
        do {
            let chat = try await client.getFullChatById(accountId: accountId, chatId: chatId)
            // The header needs the peer before the history: load it first so the title pill settles once.
            if chat.chatType == "Single", !chat.isSelfTalk, !chat.isDeviceChat,
               let contactId = chat.contactIds?.first(where: { $0 != 1 }) {
                peer = try? await client.peerContact(accountId: accountId, contactId: contactId)
            }
            self.chat = chat
            let generation = localGeneration
            let ids = try await client.getMessageIds(accountId: accountId, chatId: chatId)
            let page = Array(ids[Self.pageStart(ids, pageSize: pageSize, including: includedId)...])
            let results = try await client.getMessages(accountId: accountId, messageIds: page)
            // A sent message was shown while this load ran; the reload queued after the send brings the newer list.
            guard generation == localGeneration else { return }
            let loaded = page.compactMap { id -> ChatMessage? in
                if case .message(let message) = results[id] { message.showingPendingAttachment() } else { nil }
            }
            await Self.prepareMedia(loaded.suffix(Self.preparedRows))
            // Core has no download limit, so a waiting attachment loads on its own: ask now so it shows the loading
            // ring instead of a download button.
            for message in loaded where message.file == nil && message.downloadState == "Available"
                && requestedDownloads.insert(message.id).inserted {
                Task { [client, accountId] in
                    try? await client.downloadFullMessage(accountId: accountId, messageId: message.id)
                    self.reload()
                }
            }
            let loadedIds = Set(loaded.map(\.id))
            // Rows still sending stay at the end until their message is in the list.
            messages = loaded + inFlight.values.sorted { $0.id > $1.id }
                .filter { sentIds[$0.id].map { !loadedIds.contains($0) } ?? true }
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
            self.error = String(describing: error)
        }
    }
}

extension ChatMessage {
    /// A large attachment arrives first as a text placeholder ending in " [Image – 1.10 MiB]" and the file follows
    /// later. Show the placeholder as the photo, video or file it becomes, with its download button or spinner.
    func showingPendingAttachment() -> ChatMessage {
        guard viewType == "Text", ["Available", "InProgress", "Failure"].contains(downloadState ?? "Done"), (fileBytes ?? 0) > 0,
              let data = try? JSONEncoder().encode(self),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return self }
        // Core only gives the coming type in that localized suffix; size and duration tell it apart instead.
        let hasSize = dimensionsWidth > 0 && dimensionsHeight > 0
        json["viewType"] = hasSize ? ((duration ?? 0) > 0 ? "Video" : "Image") : "File"
        json["text"] = text.replacing(/\ ?\[[^\[\]]* – [^\[\]]*\]$/, with: "")
        guard let patched = try? JSONSerialization.data(withJSONObject: json),
              let message = try? JSONDecoder().decode(ChatMessage.self, from: patched) else { return self }
        return message
    }
}

extension ChatStore {
    /// Newest rows whose pictures and voice waveforms are decoded before they are shown.
    static let preparedRows = 30

    /// Decodes what the rows' first frame needs (thumbnails, voice duration and waveform), so a row never appears
    /// with a placeholder that fills in a moment later. Cached entries return at once, so a warm reload costs nothing.
    /// Link previews come from the network and can't be waited for; they only start loading here.
    static func prepareMedia(_ messages: some Sequence<ChatMessage>) async {
        await withTaskGroup(of: Void.self) { group in
            for message in messages {
                guard let file = message.file, message.downloadState ?? "Done" == "Done" else {
                    if LinkPreviewStore.isEnabled, !message.text.isEmpty, let url = MessageLinks.firstWebURL(in: message.text),
                       LinkPreviewStore.cached(url) == nil {
                        Task { _ = await LinkPreviewStore.load(url) }
                    }
                    continue
                }
                switch BubbleContentKind(message) {
                case .media, .sticker:
                    let isVideo = message.viewType == "Video"
                    if BubbleImageCache.cached(file) == nil { group.addTask { _ = await BubbleImageCache.load(file, isVideo: isVideo) } }
                case .voice:
                    let url = URL(fileURLWithPath: file)
                    if VoiceWaveforms.cached(url) == nil { group.addTask { _ = try? await VoiceWaveforms.shared.envelope(url) } }
                case .text, .file, .emoji:
                    break
                }
            }
        }
    }
}

private extension ComposerMode {
    var quoted: ChatMessage? { if case .reply(let message) = self { message } else { nil } }
    var quotedId: Int? { quoted?.id }
}

extension ChatMessage {
    /// A local outgoing text row shown while core encrypts and stores the message (state 20 = pending, clock).
    static func pending(id: Int, chatId: Int, text: String, replyingTo quoted: ChatMessage?, now: Date = .now) -> ChatMessage {
        let time = Int64(now.timeIntervalSince1970)
        var json: [String: Any] = [
            "id": id, "chatId": chatId, "fromId": 1, "text": text, "state": 20,
            "timestamp": time, "sortTimestamp": time, "receivedTimestamp": time,
            "sender": ["id": 1, "displayName": "", "address": "", "color": "#000000"],
            "viewType": "Text", "dimensionsWidth": 0, "dimensionsHeight": 0, "isInfo": false, "systemMessageType": "Unknown",
        ]
        if let quoted {
            json["quote"] = ["kind": "WithMessage", "text": quoted.text, "messageId": quoted.id, "chatId": chatId,
                             "authorDisplayName": quoted.sender.displayName, "authorDisplayColor": quoted.sender.color,
                             "overrideSenderName": quoted.overrideSenderName ?? NSNull()]
        }
        // The core model has no public memberwise init; decoding keeps the row in its exact shape.
        return try! JSONDecoder().decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: json))
    }
}
