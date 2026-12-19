package dev.ondori.digues

import androidx.compose.runtime.*
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import dev.ondori.digues.core.*
import dev.ondori.digues.media.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal class ChatController(
    val store: AppStore, val key: ChatKey, private val target: Long?, val preview: Boolean = false
) {
    val locations = dev.ondori.digues.location.ChatLocations(this)
    val client get() = store.client
    val account get() = key.accountId
    val chat get() = key.chatId
    val summary get() = store.dialogs?.takeIf { it.accountId == account }?.byId?.get(chat)
    var openingApp by mutableStateOf<MessageRoute?>(null)
    var info by mutableStateOf<ChatInfo?>(null)
        private set
    var rows by mutableStateOf(emptyList<MessageGroup>())
        private set
    var members by mutableStateOf<List<ContactInfo>?>(null)
        private set
    var roster by mutableStateOf(MentionRoster())
        private set
    var mentionHistory by mutableStateOf(MentionUsage())
        private set
    var commands by mutableStateOf(emptyList<BotCommand>())
        private set
    var contact by mutableStateOf<ContactInfo?>(null)
    var media by mutableStateOf(emptyMap<Long, MediaFile>())
        private set
    var reactors by mutableStateOf(MessageReactors.Empty)
        private set
    private val reacting = mutableSetOf<Long>()
    var calls by mutableStateOf(emptyMap<Long, CallInfo>())
        private set
    var apps by mutableStateOf(emptyMap<Long, WebxdcContent>())
        private set
    val voting = mutableStateSetOf<Long>()
    var confirmPoll by mutableStateOf<Long?>(null)
    fun poll(id: Long, action: String, choices: List<String> = emptyList()) {
        if (!canReact || !voting.add(id)) return
        store.action(R.string.d_couldn_t_send) {
            try {
                val fresh = if (action == "create") store.webxdc.initialize(message(id))
                    else store.webxdc.submit(message(id), action, choices)
                if (account == store.accountId) apps = apps + (id to fresh)
            } finally {
                voting.remove(id)
                reload()
            }
        }
    }

    private var cardRevision = 0L
    var cards by mutableStateOf(emptyMap<Long, ContactCard>())
        private set
    var inspectingSticker by mutableStateOf<ChatMessage?>(null)
    var viewing by mutableStateOf<Gallery?>(null)
    var inlineVideo by mutableStateOf<Long?>(null)
    var capturingAudio by mutableStateOf(false)
    val canPlay get() = !store.inCall && !capturingAudio
    val canTranscribe by derivedStateOf { Transcription.available(store) }
    val transcripts = mutableStateMapOf<MediaFile, String>()
    val transcribing = mutableStateSetOf<MediaFile>()
    val expanded = mutableStateSetOf<MediaFile>()

    fun transcript(file: MediaFile) {
        if (file.account != account || file in transcribing) return
        if (!expanded.add(file)) {
            expanded.remove(file)
            return
        }
        if (file in transcripts) return
        transcribing.add(file)
        store.action {
            try {
                val text = Transcription.transcribe(store, file)
                if (store.accountId == account) transcripts[file] = text
            } finally {
                transcribing.remove(file)
                if (file !in transcripts) expanded.remove(file)
            }
        }
    }
    var bodies by mutableStateOf(emptyMap<Long, TextBody>())
        private set
    private val shortened = mutableMapOf<Long, Pair<String, String>>()
    var pins by mutableStateOf(emptyList<ChatMessage>())
        private set
    var loading by mutableStateOf(true)
        private set
    var failed by mutableStateOf(false)
        private set
    var sending by mutableStateOf(false)
        private set
    val editor = TextFieldState()
    private val currentValue by derivedStateOf { TextFieldValue(editor.text.toString(), editor.selection, editor.composition) }
    var input: TextFieldValue
        get() = currentValue
        private set(value) {
            if (value == currentValue) return
            editor.edit {
                if (value.text != editor.text.toString()) replace(0, length, value.text)
                selection = value.selection
            }
        }
    private var paste: Pair<String, String>? = null

    fun receivePaste(clip: android.content.ClipData?) {
        paste = null
        if (clip == null || account != store.accountId) return
        val plain = (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).text }.joinToString("\n")
        if (plain.isEmpty()) return
        val source = store.copiedMessages.markup(account, clip) ?: plain
        val cleaned = if (store.options.linkCleaner) PastedLinkCleaner.clean(source, store.filters) else source
        if (cleaned != plain) paste = plain to cleaned
    }

    @OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
    val userEdits = InputTransformation {
        val pending = paste
        paste = null
        if (changes.changeCount > 0) changed = true
        if (pending == null || changes.changeCount != 1) return@InputTransformation
        val inserted = changes.getRange(0)
        if (asCharSequence().subSequence(inserted.min, inserted.max).toString() != pending.first) return@InputTransformation
        replace(inserted.min, inserted.max, pending.second)
        selection = TextRange(inserted.min + pending.second.length)
    }
    var reply by mutableStateOf<ChatMessage?>(null)
    var editing by mutableStateOf<ChatMessage?>(null)
        private set
    var selected by mutableStateOf(emptySet<Long>())
    var jump by mutableStateOf<Long?>(null)
    var later by mutableStateOf(false)
        private set
    private var followNext = false
    var lastSent by mutableStateOf<Long?>(null)
    var focused by mutableStateOf<ChatMessage?>(null)
    var forwarding by mutableStateOf(emptyList<Long>())
    var deleting by mutableStateOf(emptyList<Long>())
    var details by mutableStateOf<Inspection?>(null)
    var searching by mutableStateOf(false)
    var search by mutableStateOf("")
    var searchMatches by mutableStateOf<Set<Long>>(emptySet())
    var composerPreview by mutableStateOf<ComposerPreview?>(null)
    var omittedLink by mutableStateOf<String?>(null)
    var attaching by mutableStateOf<AttachmentDraft?>(null)
    fun showAttachments(files: List<android.net.Uri> = emptyList()) {
        if (!canCompose || sending || editing != null || attaching != null) return
        val draft = AttachmentDraft(this, pasted = files.isNotEmpty())
        attaching = draft
        if (files.isNotEmpty()) draft.import(files, files = false, view = true)
    }

    fun removeAttachment(index: Int) {
        if (sending) return
        val file = attachments.getOrNull(index) ?: return
        changed = true
        attachments = attachments.filterIndexed { i, _ -> i != index }
        if (attachments.none { it.file == file.file }) store.scope.launch { store.app.discardAttachment(account, file.file) }
    }

    var attachments by mutableStateOf(emptyList<MessageData>())
    var more by mutableStateOf(false)
        private set
    private var beforeEdit = TextFieldValue()
    private var deferredRead = false
    var showing = false
        set(value) {
            if (value && !field && deferredRead && preparedRevision == null) reload()
            field = value
        }
    private var boundary: Long? = null
    private var initial = true
    private var changed = false
    private var range = HistoryRange(target)
    private var replyId: Long? = null
    private val drafts = Drafts(client, key, store.draftFiles)
    private var draftRead by mutableStateOf(DraftRead.Unread)
    val bar get() = if (preview || account != store.accountId) ChatBar.None else info.bar(draftRead)
    val canCompose get() = bar == ChatBar.Composer
    val canReact get() = !preview && account == store.accountId && info?.allowsReply == true
    private var preparedRevision: Long? = null
    private val reloads = Channel<Unit>(Channel.CONFLATED)
    private val mutation = Mutex()
    private var onArrival: ((Boolean, List<MessageGroup>) -> Unit)? = null

    fun message(id: Long) = MessageKey(account, id)
    fun refreshCards() {
        cardRevision++
        reload()
    }

    fun reload() { reloads.trySend(Unit) }
    fun older() {
        if (more) {
            range = range.earlier()
            reload()
        }
    }

    fun newer() {
        if (later && jump == null) {
            range = range.later()
            reload()
        }
    }

    fun latest() {
        range = HistoryRange()
        jump = null
        followNext = true
        reload()
    }

    fun previewUrl(m: ChatMessage, options: UserOptions): String? {
        if (preview || info?.isContactRequest != false || !options.loadPreviews || options.offline || m.viewType != "Text" || m.id in options.profile(account).hiddenPreviews ||
            m.file != null || m.isInfo || m.needsDownload) return null
        return bodies[m.id]?.previewUrl
    }

    suspend fun prepare() = coroutineScope {
        val revision = store.historyGeneration
        if (!preview) launch { restoreDraft() }
        mutation.withLock { load() }
        preparedRevision = revision
        loading = false
        val around = (rows.indexOfFirst { group -> group.messages.any { it.id == jump } }).coerceAtLeast(0)
        val start = (around - 5).coerceAtLeast(0)
        val visible = rows.subList(start, minOf(rows.size, around + 7)).flatMap { it.messages }
        if (!preview && store.options.loadPreviews) launch {
            val urls = visible.mapNotNull { previewUrl(it, store.options) }.distinct()
            for (url in urls) {
                val link = optional { store.previews.fetch(account, url, cachedOnly = true) } ?: continue
                link.image?.let { MediaCache.thumbnail(it, if (link.wide) 800 else 240) }
            }
        }
        val thumbnails = visible.filter { it.visual }.mapNotNull { media[it.id] }
        for (batch in thumbnails.take(6).chunked(3)) coroutineScope {
            batch.map { async { if (it.tgs) MediaCache.animation(it) else MediaCache.thumbnail(it, 800) } }.awaitAll()
        }
        for (m in visible.filter { it.place }.take(3)) locations.load(m)
    }

    suspend fun restoreDraft() {
        if (preview || draftRead == DraftRead.Ready || draftRead == DraftRead.Loading || store.accountId != account) return
        draftRead = DraftRead.Loading
        try {
            val draft = drafts.load()
            val id = draft?.reply
            val original = id?.let { optional { client.getMessage(message(it)) } }
            currentCoroutineContext().ensureActive()
            if (store.accountId != account) return
            if (draft != null && !changed) {
                setText(draft.text, false)
                attachments = listOfNotNull(draft.attachment)
                replyId = id
                reply = original?.takeIf { it.id == id }
            }
            draftRead = DraftRead.Ready
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            draftRead = DraftRead.Failed
        } finally {
            if (draftRead == DraftRead.Loading) draftRead = DraftRead.Unread
        }
    }

    suspend fun observe(arrival: (Boolean, List<MessageGroup>) -> Unit = { _, _ -> }) = coroutineScope {
        launch { locations.observe() }
        launch(start = CoroutineStart.UNDISPATCHED) {
            store.events.filter { it.affects(key) && (it.overflow || it.kind in updates) }.collect {
                if (it.overflow || it.kind == "ContactsChanged") refreshCards() else reload()
            }
        }
        if (draftRead == DraftRead.Unread) launch { restoreDraft() }
        val fresh = preparedRevision == store.historyGeneration
        preparedRevision = null
        if (fresh) {
            if (optional { markRead(rows.flatMap { it.messages }) } == null) reload()
        } else refreshCards()
        onArrival = arrival
        try {
            for (signal in reloads) {
                try {
                    mutation.withLock { load() }
                    failed = false
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    failed = true
                } finally { loading = false }
            }
        } finally {
            if (onArrival === arrival) onArrival = null
        }
    }

    private suspend fun load() {
        val meta = client.getFullChatById(key)
        check(meta.id == chat)
        if (initial && !preview && (meta.freshMessageCounter ?: 0) > 0) {
            boundary = optional { client.rpc<Long?>("get_first_unread_message_of_chat", account, chat) }
            if (range.focus == null) range = HistoryRange(boundary)
        }
        val ordered = client.getMessageIds(key).distinct()
        val requested = range
        val window = requested.slice(ordered, selected)
        val ids = if (preview) window.ids.takeLast(12) else window.ids
        val pinned = if (preview) emptyList() else client.rpc<List<Long>>("get_pinned_messages", account, chat)
        val previous = rows.flatMap { it.messages }.associateBy { it.id }
        val messages = mutableMapOf<Long, ChatMessage>()
        for (batch in (ids + pinned).distinct().chunked(80)) {
            val results = client.getMessages(account, batch)
            for (id in batch) {
                val m = (results[id] as? MessageResult.Message)?.message ?: previous[id]
                if (m?.chatId == chat) messages[id] = m.showingPendingAttachment(store.stockStrings)
            }
        }
        for (msg in messages.values.toList()) {
            if (StickerFiles.looksAnimated(msg) && !msg.needsDownload) {
                val sticker = msg.copy(viewType = "Sticker")
                if (optional { MediaCache.describe(account, sticker) } != null) messages[msg.id] = sticker
            }
            if (msg.viewType == "Text" && msg.file == null && msg.text.endsWith("[...]")) {
                val cached = shortened[msg.id]?.takeIf { it.first == msg.text }?.second
                val full = cached ?: optional {
                    client.rpc<String>("get_message_summary_text", account, msg.id, false, false, 0)
                }
                if (full != null) {
                    shortened[msg.id] = msg.text to full
                    if (full.length > msg.text.length) messages[msg.id] = msg.copy(text = full)
                }
            }
        }
        shortened.keys.retainAll(messages.keys)
        val loaded = ids.mapNotNull { messages[it] }
        val people = meta.contactIds?.takeUnless { preview }?.let { memberIds ->
            optional {
                val map = client.rpc<Map<Long, ContactInfo>>("get_contacts_by_ids", account, memberIds)
                memberIds.map { id -> requireNotNull(map[id]) }
            }
        } ?: members
        val group = if (meta.chatType == "Group") MentionRoster(people.orEmpty().map {
            if (it.id == 1L) it.copy(displayName = store.profile?.name ?: it.displayName) else it
        }) else MentionRoster()
        val participants = MessageReactors.load(key, loaded,
            meta.chatType == "InBroadcast" || meta.chatType == "OutBroadcast", people, reactors) { batch ->
            client.rpc<Map<Long, ContactInfo>>("get_contacts_by_ids", account, batch)
        }
        val instances = mutableMapOf<Long, WebxdcContent>()
        for (m in loaded) {
            if (m.viewType != "Webxdc" || m.needsDownload || m.file == null ||
                StickerFiles.catalog(m.fileName) || StickerFiles.pack(m.fileName)) continue
            val instance = optional { store.webxdc.load(message(m.id)) }
            if (instance != null) instances[m.id] = instance
        }
        val callDetails = buildMap {
            for (m in loaded) if (m.viewType == "Call") {
                val last = calls[m.id]
                val call = last?.takeIf { it.terminal } ?: optional { client.rpc<CallInfo>("call_info", account, m.id) } ?: last
                if (call != null) put(m.id, call)
            }
        }
        val descriptors = MediaCache.describeAll(account, loaded)
        for (m in loaded) {
            if (previous[m.id]?.transferable != true || !m.visual || m.needsDownload) continue
            val file = descriptors[m.id] ?: continue
            if (!file.tgs) optional { MediaCache.thumbnail(file, 800) }
        }
        val contacts = readCards(loaded, descriptors, cardRevision)
        val clean = store.options.cleanReceived
        val filters = store.filters
        val cached = bodies
        val (items, parsed, suggestions) = withContext(Dispatchers.Default) {
            val text = TextBody.parseAll(messages.values, clean, filters, cached)
            val mentions = MentionUsage.history(loaded, group)
            val botCommands = BotCommands.commands(people.orEmpty().filter { it.isBot }, loaded)
            Triple(timeline(loaded, boundary), text, mentions to botCommands)
        }
        currentCoroutineContext().ensureActive()
        if (store.accountId != account || range != requested) return
        val atLatest = !later && !window.hasLater
        val arrived = atLatest && !initial && jump == null && items.firstOrNull()?.last?.id != rows.firstOrNull()?.last?.id
        if (followNext || arrived) onArrival?.invoke(followNext, items)
        followNext = false
        more = window.hasEarlier
        later = window.hasLater
        info = meta
        members = people
        reactors = participants
        roster = group
        mentionHistory = suggestions.first
        commands = suggestions.second
        bodies = parsed
        media = descriptors
        apps = instances
        cards = contacts
        calls = callDetails
        rows = items
        if (selected.isNotEmpty()) selected = selected.filterTo(mutableSetOf()) { it in ordered }
        pins = pinned.mapNotNull { messages[it] }
        if (initial) jump = target ?: boundary
        initial = false
        markRead(loaded)
    }

    private suspend fun markRead(loaded: List<ChatMessage>) {
        if (preview || store.accountId != account) return
        val unseen = loaded.filter { !it.isOutgoing && it.state < 16 }.map { it.id }
        val fresh = (info?.freshMessageCounter ?: 0) > 0
        deferredRead = unseen.isNotEmpty() || fresh
        if (!showing || !store.foreground) return
        if (unseen.isNotEmpty()) client.markseenMsgs(account, unseen)
        if (!showing || !store.foreground || store.accountId != account) return
        if (fresh) client.marknoticedChat(key)
        deferredRead = false
    }

    fun openMedia(message: ChatMessage) {
        val pages = rows.asReversed().flatMap { it.messages }.mapNotNull { item ->
            val file = media[item.id] ?: return@mapNotNull null
            if (item.visual) GalleryItem(item, file, bodies[item.id]) else null
        }
        val index = pages.indexOfFirst { it.message.id == message.id }
        if (index >= 0) {
            inlineVideo = null
            viewing = Gallery(pages, index)
        }
    }

    fun reveal(id: Long) {
        if (rows.none { group -> group.messages.any { it.id == id } }) {
            range = HistoryRange(id)
            followNext = false
            reload()
        }
        jump = id
    }

    fun format(value: TextFieldValue) {
        if (store.accountId != account || sending) return
        changed = true
        input = value
    }

    fun change(value: TextFieldValue) {
        changed = true
        input = value
    }

    fun setText(text: String, dirty: Boolean = true) {
        input = TextFieldValue(text, selection = TextRange(text.length))
        if (dirty) changed = true
    }

    fun quote(message: ChatMessage?) {
        if (editing != null) cancelEdit()
        reply = message
        replyId = message?.id
        changed = true
    }

    fun edit(message: ChatMessage) {
        if (editing == null) beforeEdit = input
        editing = message
        setText(message.text)
    }

    fun cancelEdit() {
        editing = null
        input = beforeEdit
    }

    fun insertMention(query: MentionQuery, member: ContactInfo) {
        val value = input
        if (!value.selection.collapsed || MentionRoster.query(value.text, value.selection.end) != query) return
        val mention = "@${member.token} "
        change(TextFieldValue(value.text.replaceRange(query.start, query.end, mention), TextRange(query.start + mention.length)))
    }

    fun bot(command: String, send: Boolean) {
        if (!canCompose || sending || editing != null || attachments.isNotEmpty()) return
        if (send && input.text.isNotBlank() && !input.text.startsWith('/')) {
            store.action(R.string.d_couldn_t_send) {
                lastSent = client.sendMsg(key, MessageData(text = command))
                latest()
                reload()
            }
        } else {
            setText(if (send) command else "$command ")
            if (send) submit()
        }
    }

    fun save() {
        if (!changed || sending || draftRead != DraftRead.Ready) return
        val value = Draft(if (editing == null) input.text else beforeEdit.text, replyId, attachments.singleOrNull())
        store.action(R.string.d_couldn_t_save_the_draft) { drafts.save(value) }
    }

    // The core has committed the message. Publish it with the editor change, then reconcile the whole window.
    private suspend fun presentText(id: Long) {
        if (!showing || initial || later || jump != null || onArrival == null) return
        val current = rows
        val request = range
        val msg = optional { client.getMessage(message(id)) } ?: return
        if (msg.id != id || msg.chatId != chat || !msg.isOutgoing || msg.viewType != "Text" || msg.file != null ||
            msg.text.endsWith("[...]") || msg.sortTimestamp < (current.firstOrNull()?.last?.sortTimestamp ?: 0L)) return
        val clean = store.options.cleanReceived
        val filters = store.filters
        val (body, next) = withContext(Dispatchers.Default) {
            val messages = current.asReversed().flatMap { it.messages }
            if (messages.any { it.id == id }) return@withContext null
            TextBody.create(msg, clean, filters, filters.hashCode()) to timeline(messages + msg, boundary)
        } ?: return
        currentCoroutineContext().ensureActive()
        if (!showing || store.accountId != account || range != request || jump != null || current !== rows) return
        bodies = bodies + (id to body)
        onArrival?.invoke(true, next)
        rows = next
    }

    fun submit() {
        val submitted = input.text
        val text = submitted.trim()
        val edit = editing
        if (!canCompose || sending || text.isEmpty() && attachments.isEmpty()) return
        val outgoing = attachments
        val quotedId = replyId
        val preview = composerPreview?.card
        val dismissed = omittedLink
        sending = true
        store.action(R.string.d_couldn_t_send) {
            try {
                mutation.withLock {
                    check(canCompose)
                    if (edit != null) {
                        client.sendEditRequest(message(edit.id), text)
                        cancelEdit()
                    } else {
                        if (outgoing.isEmpty()) {
                            val candidate = if (preview == null && dismissed == null) null else
                                withContext(Dispatchers.Default) { text.composerLink() }
                            val hidden = dismissed != null && candidate == dismissed
                            val image = preview?.takeIf { !hidden && it.url == candidate && store.options.sendPreviews &&
                                !store.options.offline }?.imagePath?.takeIf { path ->
                                withContext(Dispatchers.IO) { java.io.File(path).isFile }
                            }
                            val msg = client.sendMsg(key, MessageData(text = text, quotedMessageId = quotedId,
                                viewtype = if (image != null) "Image" else null, file = image, filename = image?.let { "preview.jpg" }))
                            lastSent = msg
                            if (hidden) store.updateProfile(account) {
                                it.copy(hiddenPreviews = (it.hiddenPreviews + msg).takeLast(500))
                            }
                            if (image == null && text.length <= 3000) optional { presentText(msg) }
                            if (input.text == submitted) {
                                omittedLink = null
                                composerPreview = null
                            }
                        } else client.sendBatch(key, outgoing, text.takeIf { it.isNotBlank() }, quotedId) { sent, id ->
                            lastSent = id
                            attachments = attachments.drop(1)
                            if (attachments.none { it.file == sent.file }) store.scope.launch {
                                store.app.discardAttachment(account, sent.file)
                            }
                            quote(null)
                        }
                        if ('@' in text && roster.members.isNotEmpty()) store.updateProfile(account) {
                            it.copy(mentions = it.mentions.sent(text, roster, mentionHistory))
                        }
                        input = input.afterSending(submitted)
                        quote(null)
                        latest()
                        val remaining = Draft(input.text, null)
                        store.action(R.string.d_couldn_t_save_the_draft) { drafts.save(remaining) }
                    }
                }
            } finally {
                sending = false
                reload()
                store.refresh()
            }
        }
    }

    fun sendInline(query: InlineQuery, result: InlineResult, fromPanel: Boolean = false) {
        if (!canCompose || sending || editing != null || attachments.isNotEmpty()) return
        val initial = input
        val quote = replyId
        sending = true
        store.action(R.string.d_couldn_t_send) {
            try {
                val file = InlineSearch.download(store, result)
                try {
                    if (account != store.accountId) return@action
                    mutation.withLock {
                        check(canCompose)
                        lastSent = client.sendMsg(key, MessageData(viewtype = if (query.kind == "gif") "Gif" else "Image",
                            filename = "Digues." + file.extension, file = file.path, quotedMessageId = quote))
                        store.updateProfile(account) { it.copy(mentions = it.mentions.used("search-${query.kind}")) }
                        if (!fromPanel && initial.text == input.text) setText("")
                        if (replyId == quote) quote(null)
                        latest()
                        store.action(R.string.d_couldn_t_save_the_draft) { drafts.save(Draft(input.text, replyId)) }
                    }
                } finally { withContext(NonCancellable + Dispatchers.IO) { file.delete() } }
            } finally {
                sending = false
                reload()
                store.refresh()
            }
        }
    }

    suspend fun sendVoice(path: String) = sendContent(MessageData(file = path, filename = "voice.m4a", viewtype = "Voice"))

    fun sendSticker(item: Sticker, clearEmoji: Boolean = false) {
        if (!canCompose || sending || editing != null || attachments.isNotEmpty() || item.file.account != account) return
        val typed = input
        store.action(R.string.d_couldn_t_send) {
            sendContent(MessageData(file = item.file.path, filename = item.filename,
                viewtype = if (item.file.tgs) "File" else "Sticker"))
            if (clearEmoji && input == typed) {
                setText("")
                save()
            }
            if (store.stickers.index(account)?.lookup?.containsKey(item.key) == true) {
                store.updateProfile(account) { it.copy(recentStickers = (listOf(item.key) + it.recentStickers).distinct().take(20)) }
            }
        }
    }

    fun sendFromChats(clip: ChatClip) {
        if (!canCompose || sending || editing != null || attachments.isNotEmpty() || clip.file.account != account) return
        store.action(R.string.d_couldn_t_send) {
            sendContent(clip.payload()) { clip.validate(client, account) }
        }
    }

    suspend fun sendContent(data: MessageData, validate: (suspend () -> Unit)? = null): Long {
        check(canCompose && !sending)
        val quoted = replyId
        sending = true
        try {
            mutation.withLock {
                validate?.invoke()
                check(canCompose)
                val id = client.sendMsg(key, data.copy(quotedMessageId = quoted))
                lastSent = id
                if (replyId == quoted) quote(null)
                latest()
                store.action(R.string.d_couldn_t_save_the_draft) { drafts.save(Draft(input.text, replyId)) }
                return id
            }
        } finally {
            sending = false
            reload()
            store.refresh()
        }
    }

    fun react(m: ChatMessage, emoji: String) {
        focused = null
        if (!canReact || selected.isNotEmpty() || m.isInfo || m.chatId != chat || !reacting.add(m.id)) return
        val mine = m.reactions?.reactions?.firstOrNull { it.isFromSelf }?.emoji
        store.action(R.string.d_couldn_t_send) {
            try {
                val current = client.getMessage(message(m.id))
                if (store.accountId != account || current.chatId != chat || current.id != m.id ||
                    current.reactions?.reactions?.firstOrNull { it.isFromSelf }?.emoji != mine) return@action
                client.sendReaction(message(m.id), if (mine == emoji) emptyList() else listOf(emoji))
                if (mine != emoji) store.updateProfile(account) { Reactions.note(it, emoji) }
            } finally {
                reacting.remove(m.id)
                reload()
            }
        }
    }

    fun toggle(id: Long) { selected = if (id in selected) selected - id else selected + id }

    companion object {
        val updates = setOf("ContactsChanged", "MsgsChanged", "IncomingMsg", "IncomingMsgBunch", "MsgRead", "MsgDelivered", "MsgFailed",
            "ReactionsChanged", "MsgDeleted", "ChatModified", "MsgsNoticed", "WebxdcStatusUpdate", "LocationChanged",
            "IncomingCall", "IncomingCallAccepted", "OutgoingCallAccepted", "CallEnded")
    }
}
