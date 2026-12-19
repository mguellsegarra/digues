package dev.ondori.digues.media

import android.os.SystemClock
import androidx.compose.runtime.*
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.sync.*
import kotlinx.serialization.json.*

internal sealed interface CatalogPreview {
    data class Waiting(val entry: CatalogEntry) : CatalogPreview
    data class Archive(val message: ChatMessage, val manifest: PackManifest) : CatalogPreview
    data class Owned(val name: String) : CatalogPreview
}

internal class StickerCatalogSession(
    private val store: AppStore, val account: Long, initial: ChatMessage, index: StickerCatalog
) {
    var message by mutableStateOf(initial)
        private set
    var catalog by mutableStateOf(index)
        private set
    var preview by mutableStateOf<CatalogPreview?>(null)
        private set
    var notice by mutableStateOf<CatalogNotice?>(null)
        private set
    var adding by mutableStateOf(emptySet<String>())
        private set
    var later by mutableStateOf(emptySet<String>())
        private set
    var deadline by mutableStateOf<Long?>(null)
        private set

    private val source = CatalogSource(ChatKey(account, initial.chatId), initial.fromId)
    private val requests = CatalogRequests(source)
    private val gate = Mutex()
    private val files = mutableMapOf<Long, CatalogPreview.Archive>()
    private val checked = mutableSetOf<Long>()
    private var watermark = initial.id
    private var initialized = false
    private val active get() = store.accountId == account && !store.changing

    fun dismissPreview() { preview = null }

    private fun publish() {
        adding = requests.waiting.filterValues { it.install }.keys.toSet()
        later = requests.cooldown.keys.toSet()
        deadline = requests.deadline()
        val open = preview as? CatalogPreview.Waiting
        if (open != null && open.entry.id !in requests.waiting) preview = null
    }

    private fun expire() {
        if (requests.expire(SystemClock.elapsedRealtime())) notice = CatalogNotice.Timeout
    }

    suspend fun timeOut(whenDue: Long) {
        delay((whenDue - SystemClock.elapsedRealtime()).coerceAtLeast(0))
        gate.withLock {
            expire()
            publish()
        }
    }

    suspend fun observe() = coroutineScope {
        val changes = Channel<Unit>(Channel.CONFLATED)
        launch(start = CoroutineStart.UNDISPATCHED) {
            store.events.collect { event ->
                if (event.affects(source.chat) && (event.overflow || event.kind == "WebxdcStatusUpdate" ||
                        event.kind == "IncomingMsg" || event.kind == "MsgsChanged")) changes.trySend(Unit)
            }
        }
        changes.trySend(Unit)
        for (signal in changes) gate.withLock {
            if (active) {
                refresh()
                publish()
            }
        }
    }

    suspend fun select(entry: CatalogEntry, install: Boolean) = gate.withLock {
        if (!active || entry !in catalog.entries || (install && entry.id in adding)) return@withLock
        notice = null
        if (!install && store.stickers.index(account)?.packs?.containsKey(entry.packTitle) == true) {
            preview = CatalogPreview.Owned(entry.packTitle)
            return@withLock
        }
        if (install) adding = adding + entry.id else preview = CatalogPreview.Waiting(entry)
        try {
            // Read old status updates before requesting this id again.
            val complete = refresh()
            if (!active || entry !in catalog.entries) return@withLock
            val history = files.values.filter { entry.current(it.manifest) }.sortedByDescending { it.message.id }
            val local = history.firstOrNull { !install || it.manifest.entries.size >= entry.count }
            when {
                local != null -> if (install) {
                    if (!install(local)) notice = CatalogNotice.Install
                } else if (showing(entry)) preview = local
                entry.id in requests.cooldown -> notice = CatalogNotice.Later
                !complete -> notice = CatalogNotice.Failed
                requests.begin(message.id, entry, install, watermark, SystemClock.elapsedRealtime()) -> {
                    val request = buildJsonObject { putJsonObject("payload") { put("get", entry.id) } }
                    val sent = optional { store.client.webxdcUpdate(MessageKey(account, message.id), request.toString()) }
                    if (sent == null) {
                        requests.waiting.remove(entry.id)
                        notice = CatalogNotice.Failed
                    }
                }
            }
        } finally {
            publish()
        }
    }

    private fun showing(entry: CatalogEntry) = (preview as? CatalogPreview.Waiting)?.entry?.id == entry.id

    private suspend fun refresh(): Boolean {
        expire()
        var complete = true
        for (id in requests.waiting.values.map { it.catalog }.toSet() + message.id) {
            val updates = optional {
                val changes = store.client.webxdcUpdates(MessageKey(account, id), requests.serial(id))
                withContext(Dispatchers.Default) { CatalogResponse.read(changes) }
            }
            if (updates == null) complete = false
            else requests.apply(id, updates, SystemClock.elapsedRealtime())?.let { notice = it }
        }
        val ids = optional { store.client.rpc<List<Long>>("get_chat_media", account, source.chat.chatId,
            "Webxdc", null, null) } ?: return false
        val recent = ids.takeLast(200).toSet()
        files.keys.retainAll(recent)
        checked.retainAll(recent)
        val before = watermark
        watermark = maxOf(watermark, ids.maxOrNull() ?: 0L)
        for (batch in (recent - checked).sorted().chunked(64)) {
            val rows = optional { store.client.getMessages(account, batch) } ?: return false
            for (id in batch) {
                val incoming = (rows[id] as? MessageResult.Message)?.message ?: continue
                if (incoming.id != id || incoming.needsDownload || incoming.file == null) continue
                checked.add(id)
                if (incoming.chatId != source.chat.chatId || incoming.fromId != source.sender) continue
                if (StickerFiles.pack(incoming.fileName)) {
                    val pack = withContext(Dispatchers.IO) {
                        optional { AppArchive.open(incoming.file, PackManifest::read) }
                    } ?: continue
                    val archive = CatalogPreview.Archive(incoming, pack)
                    files[id] = archive
                    if (!incoming.isOutgoing && active) receive(archive)
                } else if (initialized && !incoming.isOutgoing && id > before && id > message.id &&
                    StickerFiles.catalog(incoming.fileName)) {
                    val next = withContext(Dispatchers.IO) {
                        optional { AppArchive.open(incoming.file, StickerCatalog::read) }
                    } ?: continue
                    if (!active) return false
                    catalog = next
                    message = incoming
                    notice = null
                }
            }
        }
        initialized = true
        expire()
        return complete
    }

    private suspend fun receive(archive: CatalogPreview.Archive) {
        val incoming = archive.message
        val from = CatalogSource(ChatKey(account, incoming.chatId), incoming.fromId)
        val request = requests.matched(from, incoming.id, archive.manifest, SystemClock.elapsedRealtime()) ?: return
        if (showing(request.entry)) preview = archive
        if (request.install && !install(archive)) {
            requests.waiting.remove(request.entry.id)
            notice = CatalogNotice.Install
            return
        }
        val present = store.stickers.index(account)?.lookup.orEmpty()
        val names = archive.manifest.entries.mapNotNullTo(mutableSetOf()) { item ->
            item.name.takeIf { "${archive.manifest.name}/$it" in present }
        }
        requests.received(request, names)
    }

    private suspend fun install(archive: CatalogPreview.Archive): Boolean {
        if (!active) return false
        return optional {
            store.stickers.install(account, source.chat.chatId, requireNotNull(archive.message.file), archive.manifest)
        } != null
    }
}
