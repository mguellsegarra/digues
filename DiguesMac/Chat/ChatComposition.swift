import Chatmail
import Foundation
import Observation

/// Owns the editable buffer across a quick return to the same conversation and serializes core writes for it.
@MainActor @Observable
final class ChatComposition {
    private struct Key: Hashable {
        let account: Int, chat: Int
    }
    private static var retained: [Key: ChatComposition] = [:]
    private static var removingAccounts: Set<Int> = []
    private let key: Key
    private var store: ChatStore
    private(set) var text = ""
    private(set) var reply: ChatMessage? { didSet { replyFragment = nil } }
    private(set) var replyFragment: String?
    private(set) var edit: ChatMessage?
    private var editText = ""
    private(set) var sending = false
    private(set) var attachments: [OutgoingAttachment] = []
    private(set) var caption = ""
    private var attachmentRevision = 0
    private var attachmentClearsText = true
    private var attachmentQuote: ChatMessage?
    let link = ComposerLinkPreview()
    private var attachmentFragment: String?
    private(set) var failedText: (text: String, mode: ComposerMode?, fragment: String?, dismissed: URL?, preview: LinkPreview?)?
    private(set) var error: String?
    private var awaitsInitialDraft = false
    private var draftVersion: ChatStore.DraftVersion?
    private(set) var needsDraftReview = false
    private var dirty = false
    private var revision = 0
    private var active = true
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var operation: Task<Void, Never>?
    private var sequence = 0
    private var voice: ChatVoiceRecorder.Recording?
    /// The recorder of the composer showing this chat, so quitting counts its recording.
    @ObservationIgnored weak var liveVoice: ChatVoiceRecorder?

    var input: String { edit == nil ? text : editText }
    private var canStartWork: Bool { Self.retained[key] === self && !Self.removingAccounts.contains(key.account) }
    private var canSend: Bool { canStartWork && !awaitsInitialDraft && !needsDraftReview && !sending }

    static func open(_ store: ChatStore) -> ChatComposition {
        let key = Key(account: store.accountId, chat: store.chatId)
        let buffer = retained[key] ?? ChatComposition(store: store, key: key)
        buffer.store = store
        buffer.active = true
        buffer.awaitsInitialDraft = true
        buffer.seedDraftIfReady()
        retained[key] = buffer
        return buffer
    }

    private init(store: ChatStore, key: Key) {
        self.store = store
        self.key = key
    }

    func seedDraftIfReady() {
        guard awaitsInitialDraft, !sending, let version = store.draftVersion else { return }
        awaitsInitialDraft = false
        if dirty {
            if version != draftVersion, version.text != nil || version.quoteId != nil,
                version.text != (text.isEmpty ? nil : text) || version.quoteId != reply?.id || version.fragment != replyFragment
            {
                needsDraftReview = true
            }
        } else {
            text = store.draft ?? ""
            reply = store.draftReply
            replyFragment = store.draftFragment
        }
        draftVersion = version
    }

    func resolveDraft(keepingEdits: Bool) {
        guard needsDraftReview else { return }
        needsDraftReview = false
        error = nil
        if keepingEdits {
            save()
        } else {
            text = store.draft ?? ""
            reply = store.draftReply
            replyFragment = store.draftFragment
            dirty = false
            revision += 1
        }
    }

    func setInput(_ value: String) {
        guard input != value else { return }
        if edit != nil { editText = value; return }
        text = value
        changed()
    }

    func setReply(_ message: ChatMessage?, fragment: String? = nil) {
        edit = nil
        reply = message
        replyFragment = fragment
        changed()
    }

    func edit(_ message: ChatMessage?) {
        edit = message
        editText = message?.text ?? ""
    }

    func leave() {
        active = false
        link.update(nil)
        edit(nil)
        _ = save()
    }

    private func changed() {
        dirty = true
        revision += 1
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.save()
        }
    }

    @discardableResult
    func save() -> Task<Void, Never>? {
        debounce?.cancel()
        guard canStartWork else { return operation }
        return enqueue { [self] in
            seedDraftIfReady()
            if dirty {
                guard !awaitsInitialDraft, !needsDraftReview else { return }
                let version = revision, destination = store
                let saved = await destination.saveDraft(text, replyingTo: reply, fragment: replyFragment)
                guard destination === store else { return }
                if saved {
                    draftVersion = destination.draftVersion
                    if version == revision { dirty = false }
                } else {
                    error = destination.error ?? String(localized: "Couldn't save the draft.")
                }
            }
            releaseIfClean()
        }
    }

    private func releaseIfClean() {
        if !active, !dirty, !sending, attachments.isEmpty, failedText == nil, voice == nil, Self.retained[key] === self {
            Self.retained[key] = nil
        }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        sequence += 1
        let version = sequence, previous = operation
        let task = Task {
            await previous?.value
            await work()
            if sequence == version { operation = nil }
        }
        operation = task
        return task
    }

    private var sendsLinkPreviews: Bool {
        store.linkPreviewDefaults.object(forKey: LinkPreviewStore.sendEnabledKey) as? Bool ?? true
    }

    var typedURL: URL? {
        guard sendsLinkPreviews, edit == nil, !MessageLinks.isBotCommand(text) else { return nil }
        return MessageLinks.firstWebURL(in: text)
    }

    func sendText() {
        guard canSend, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let mode = edit.map(ComposerMode.edit) ?? reply.map(ComposerMode.reply)
        let fragment = edit == nil ? replyFragment : nil
        let submitted = input
        let url = typedURL
        let dismissed = url == link.dismissedURL ? url : nil
        let preview = dismissed == nil && url == link.preview?.url ? link.preview : nil
        if edit == nil { link.reset() }
        if edit != nil { edit(nil) } else { text = ""; reply = nil; changed() }
        submit(submitted, mode: mode, fragment: fragment, dismissed: dismissed, preview: preview)
    }

    func sendInline(
        _ result: InlineResult, kind: InlineQuery.Kind, clearsQuery: Bool = true,
        download: @escaping @Sendable (InlineResult) async throws -> URL = InlineSearch.download
    ) {
        guard canSend, edit == nil, attachments.isEmpty else { return }
        let destination = store, version = revision, quote = reply, fragment = replyFragment
        sending = true
        error = nil
        _ = enqueue { [self] in
            defer { sending = false; _ = save() }
            do {
                let file = try await Self.uploadFolder(for: try await download(result))
                let item = OutgoingAttachment(
                    url: file, viewtype: kind == .gif ? "Gif" : "Image", filename: file.lastPathComponent)
                let remaining = await destination.send([item], caption: nil, quoting: quote, fragment: fragment)
                guard remaining.isEmpty else {
                    error = String(localized: "Couldn't send")
                    // Keep the downloaded file and its quote for Retry instead of a new search.
                    guard canStartWork, destination === store, attachments.isEmpty else {
                        await ChatAttachmentSource.discard(remaining)
                        return
                    }
                    (attachments, caption, attachmentQuote, attachmentFragment) = (remaining, "", quote, fragment)
                    (attachmentRevision, attachmentClearsText) = (version, clearsQuery)
                    return
                }
                await ChatAttachmentSource.discard([item])
                if revision == version {
                    if clearsQuery { text = "" }
                    reply = nil
                    changed()
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// `clearsText`: the sticker stands for the typed emoji, which goes once it is sent and still unchanged.
    /// Returns the send, so a caller can drop a temporary file once it is done; nil when nothing was sent.
    @discardableResult func sendSticker(_ item: OutgoingAttachment, clearsText: Bool = false) -> Task<Void, Never>? {
        guard canSend, edit == nil, attachments.isEmpty else { return nil }
        let destination = store, quote = reply, fragment = replyFragment, version = revision
        sending = true
        error = nil
        return enqueue { [self] in
            let remaining = await destination.send([item], caption: nil, quoting: quote, fragment: fragment)
            if !remaining.isEmpty {
                error = String(localized: "Couldn't send")
            } else {
                if clearsText && revision == version { text = ""; changed() }
                if reply == quote && replyFragment == fragment { reply = nil; changed() }
            }
            sending = false
            _ = save()
        }
    }

    /// Moves a download where `ChatAttachmentSource.discard` cleans it up.
    @concurrent private static func uploadFolder(for file: URL) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "DiguesUpload-\(UUID())")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let moved = folder.appending(path: file.lastPathComponent)
            try FileManager.default.moveItem(at: file, to: moved)
            return moved
        } catch {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func dismissFailedText() { failedText = nil; error = nil }

    func retryText() {
        guard canSend, let failedText else { return }
        self.failedText = nil
        submit(
            failedText.text, mode: failedText.mode, fragment: failedText.fragment, dismissed: failedText.dismissed,
            preview: sendsLinkPreviews ? failedText.preview : nil)
    }

    private func submit(_ submitted: String, mode: ComposerMode?, fragment: String?, dismissed: URL?, preview: LinkPreview?) {
        sending = true
        error = nil
        let version = revision, destination = store
        _ = enqueue { [self] in
            let success = await destination.send(
                submitted, mode: mode, fragment: fragment, hidesLinkPreview: dismissed != nil, linkPreview: preview)
            sending = false
            if !success {
                error = String(localized: "Couldn't send")
                if case .edit(let message) = mode, edit == nil {
                    edit = message; editText = submitted
                } else if version == revision, text.isEmpty, edit == nil {
                    link.reset(dismissed: dismissed)
                    text = submitted
                    if case .reply(let original) = mode { reply = original; replyFragment = fragment }
                    changed()
                } else {
                    failedText = (submitted, mode, fragment, dismissed, preview)
                }
            }
            _ = save()
        }
    }

    func stage(_ items: [OutgoingAttachment]) {
        guard canStartWork else {
            Task { await ChatAttachmentSource.discard(items) }
            return
        }
        if attachments.isEmpty {
            caption = text; attachmentQuote = reply; attachmentFragment = replyFragment; attachmentRevision = revision
            attachmentClearsText = true
        }
        attachments.append(contentsOf: items)
    }

    func setCaption(_ value: String) { caption = value }

    func removeAttachment(_ id: UUID) {
        guard !sending, let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let removed = attachments.remove(at: index)
        Task { await ChatAttachmentSource.discard([removed]) }
        if attachments.isEmpty { discardAttachments() }
    }

    /// An edited picture takes the original's place; the original's files go.
    func replaceAttachment(_ id: UUID, with item: OutgoingAttachment) {
        guard !sending, let index = attachments.firstIndex(where: { $0.id == id }) else {
            Task { await ChatAttachmentSource.discard([item]) }
            return
        }
        let original = attachments[index]
        attachments[index] = item
        Task { await ChatAttachmentSource.discard([original]) }
    }

    func discardAttachments() {
        guard !sending else { return }
        let discarded = attachments
        attachments = []
        caption = ""
        attachmentQuote = nil
        attachmentFragment = nil
        Task { await ChatAttachmentSource.discard(discarded) }
        releaseIfClean()
    }

    func sendAttachments(caption: String) {
        guard canSend, !attachments.isEmpty else { return }
        self.caption = caption
        sending = true
        error = nil
        let batch = attachments, quote = attachmentQuote, fragment = attachmentFragment, version = attachmentRevision
        let destination = store
        _ = enqueue { [self] in
            let remaining = await destination.send(
                batch, caption: caption.isEmpty ? nil : caption, quoting: quote, fragment: fragment)
            let sent = batch.count - remaining.count
            attachments = remaining
            if sent > 0 { attachmentQuote = nil; attachmentFragment = nil }
            if remaining.isEmpty {
                self.caption = ""
                if revision == version {
                    if attachmentClearsText { text = "" }
                    reply = nil; changed()
                }
            } else {
                error = String(localized: "Couldn't send")
            }
            await ChatAttachmentSource.discard(Array(batch.prefix(sent)))
            sending = false
            _ = save()
        }
    }

    static func flushAll() async -> Bool {
        let buffers = Array(retained.values)
        for buffer in buffers { await buffer.save()?.value }
        return retained.values.allSatisfy { !$0.dirty && !$0.sending }
    }

    static func withAccountRemoval(_ account: Int, remove: () async throws -> Void) async throws {
        removingAccounts.insert(account)
        defer { removingAccounts.remove(account) }
        // Let submitted sends finish using their files before core closes the account.
        for buffer in retained.values where buffer.key.account == account {
            buffer.debounce?.cancel()
            await buffer.operation?.value
        }
        try await remove()
        var files: [OutgoingAttachment] = []
        for (key, buffer) in retained where key.account == account {
            files.append(contentsOf: buffer.attachments)
            if let voice = buffer.voice { files.append(voice.file) }
            retained[key] = nil
        }
        await ChatAttachmentSource.discard(files)
    }

    static var hasUnsentItems: Bool {
        retained.values.contains {
            !$0.attachments.isEmpty || $0.failedText != nil || $0.voice != nil
                || ($0.liveVoice.map { $0.phase != .idle } ?? false)
        }
    }

    /// Keeps a finished, unsent recording with this chat until the composer shows it again.
    func keepVoice(_ recording: ChatVoiceRecorder.Recording) {
        guard canStartWork, voice == nil else {
            Task { await ChatAttachmentSource.discard([recording.file]) }
            return
        }
        voice = recording
    }

    func takeVoice() -> ChatVoiceRecorder.Recording? {
        defer { voice = nil }
        return voice
    }
}
