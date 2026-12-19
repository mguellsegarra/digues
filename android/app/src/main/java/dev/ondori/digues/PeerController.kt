package dev.ondori.digues

import androidx.compose.runtime.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal class PeerController(val store: AppStore, val key: ChatKey) {
    val account = key.accountId
    val chatId = key.chatId
    private val client get() = store.client
    private val refreshes = Channel<Unit>(Channel.CONFLATED)
    private val serial = Mutex()
    private val limits = mutableMapOf<PeerPane, Int>()
    var chat by mutableStateOf<ChatInfo?>(null)
        private set
    var description by mutableStateOf<String?>(null)
        private set
    var report by mutableStateOf<String?>(null)
        private set
    var members by mutableStateOf<List<ContactInfo>?>(null)
        private set
    var past by mutableStateOf<List<ContactInfo>?>(null)
        private set
    var groups by mutableStateOf<List<ChatListItem>?>(null)
        private set
    var links by mutableStateOf<List<SharedLink>?>(null)
        private set
    var media by mutableStateOf(emptyMap<PeerPane, List<ChatMessage>>())
        private set
    private var captions = emptyMap<Long, TextBody>()
    var files by mutableStateOf(emptyMap<Long, MediaFile>())
        private set
    var more by mutableStateOf(emptySet<PeerPane>())
        private set
    var failed by mutableStateOf(false)
        private set
    val person get() = members?.singleOrNull { it.id > 9 }?.takeIf { chat?.chatType == "Single" }
    val silent get() = chatId in store.options.profile(account).silentChats
    val panes get() = PeerPane.entries.filter { pane ->
        when (pane) {
            PeerPane.Members -> chat?.group == true && !members.isNullOrEmpty()
            PeerPane.Groups -> !groups.isNullOrEmpty()
            PeerPane.Links -> !links.isNullOrEmpty()
            else -> media[pane]?.isNotEmpty() == true
        }
    }

    suspend fun observe() = coroutineScope {
        launch {
            store.events.filter { e ->
                e.overflow || e.contextId == account && (e.kind == "ContactsChanged" ||
                    e.affects(key) && e.kind in setOf("ChatModified", "MsgsChanged", "IncomingMsg", "MsgDeleted",
                        "ChatEphemeralTimerModified", "ChatlistItemChanged"))
            }.collect { reload() }
        }
        reload()
        for (signal in refreshes) {
            try {
                load()
                failed = false
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = true
            }
        }
    }

    fun reload() { refreshes.trySend(Unit) }
    fun next(pane: PeerPane) {
        if (pane !in more) return
        more -= pane
        limits[pane] = (limits[pane] ?: 48) + 60
        reload()
    }

    suspend fun load() = serial.withLock {
        val info = client.getFullChatById(key)
        val people = optional { client.resolveMembers(account, requireNotNull(info.contactIds)) } ?: members
        val former = if (info.group) optional {
            client.resolveMembers(account, info.pastContactIds ?: client.rpc<List<Long>>("get_past_chat_contacts", account, chatId))
        } ?: past else null
        val peer = people?.singleOrNull { it.id > 9 }?.takeIf { info.chatType == "Single" }
        val text = if (info.group || info.channel) optional {
            client.rpc<String>("get_chat_description", account, chatId)
        } ?: description else null
        val encryption = if (peer != null) optional {
            client.rpc<String>("get_contact_encryption_info", account, peer.id)
        } ?: report else null
        val common = if (peer != null) optional { client.sharedGroups(account, peer.id) } ?: groups else null
        val panes = media.toMutableMap()
        val pending = more.toMutableSet()
        var urls = links
        val clean = store.options.cleanReceived
        val filters = store.filters
        for (pane in PeerPane.entries) {
            val types = pane.types
            if (types.isEmpty()) continue
            val result = optional {
                val ids = client.rpc<List<Long>>("get_chat_media", account, chatId, types[0],
                    types.getOrNull(1), types.getOrNull(2))
                val limit = if (pane == PeerPane.Links) 400 else limits[pane] ?: 48
                val messages = ids.takeLast(limit).asReversed().chunked(80).flatMap { batch ->
                    val rows = client.getMessages(account, batch)
                    batch.mapNotNull { id ->
                        (rows[id] as? MessageResult.Message)?.message?.takeIf { it.chatId == chatId }
                            ?: media[pane]?.firstOrNull { it.id == id }
                    }
                }
                (ids.size > limit) to messages
            } ?: continue
            if (pane == PeerPane.Links) {
                urls = withContext(Dispatchers.Default) { result.second.sharedLinks(clean, filters) }
            } else {
                panes[pane] = result.second
                if (result.first) pending.add(pane) else pending.remove(pane)
            }
        }
        val visuals = panes[PeerPane.Media].orEmpty()
        val parsed = withContext(Dispatchers.Default) { TextBody.parseAll(visuals, clean, filters, captions) }
        val descriptors = MediaCache.describeAll(account, visuals)
        if (chat == null) {
            for (batch in visuals.take(15).chunked(3)) coroutineScope {
                batch.mapNotNull { m -> descriptors[m.id]?.let { file ->
                    async { MediaCache.thumbnail(file, 400) }
                } }.awaitAll()
            }
        }
        currentCoroutineContext().ensureActive()
        if (store.accountId != account) return@withLock
        chat = info
        members = people
        val active = people.orEmpty().mapTo(mutableSetOf()) { it.id }
        past = former?.filter { it.id != 1L && it.id !in active }
        description = text
        report = encryption
        groups = common
        media = panes
        more = pending
        links = urls
        captions = parsed
        files = descriptors
    }

    suspend fun save(draft: PeerDraft, applied: (PeerDraft) -> Unit) = serial.withLock {
        require(draft.key == key)
        var changed = false
        try {
            draft.save(client, active = {
                store.accountId == account && !store.changing &&
                    (if (draft.contact == null) chat?.canRename == true else person?.id == draft.contact)
            }) { remaining ->
                changed = true
                if (store.accountId == account) applied(remaining)
            }
        } finally {
            if (changed) {
                reload()
                store.refresh()
            }
        }
    }

    fun change(action: suspend CoreClient.() -> Unit) = store.action {
        check(store.accountId == account)
        serial.withLock { action(client) }
        store.refresh()
        reload()
    }

    fun notifications(enabled: Boolean, silent: Boolean) = change {
        mute(key, if (enabled) 0 else null)
        store.updateProfile(account) {
            it.copy(silentChats = if (silent) it.silentChats + chatId else it.silentChats - chatId)
        }
    }

    suspend fun encryptionInfo(): String = report ?: person?.let {
        client.rpc<String>("get_contact_encryption_info", account, it.id)
    } ?: client.rpc<String>("get_chat_encryption_info", account, chatId)

    fun gallery(id: Long): Gallery? {
        val items = media[PeerPane.Media].orEmpty().mapNotNull { m -> files[m.id]?.let { GalleryItem(m, it, captions[m.id]) } }
        return items.indexOfFirst { it.message.id == id }.takeIf { it >= 0 }?.let { Gallery(items, it) }
    }
}
