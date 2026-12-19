package dev.ondori.digues.media

import android.net.Uri
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import androidx.compose.runtime.*
import kotlinx.coroutines.*

internal class AttachmentDraft(val c: ChatController, initial: String = "photo", val pasted: Boolean = false) {
    val store get() = c.store
    val selected = mutableStateListOf<LibraryItem>()
    private val opened = mutableMapOf<Uri, LibraryItem>()
    suspend fun open(item: LibraryItem): LibraryItem {
        if (item.owned != null) return item
        opened[item.uri]?.let { return it }
        val copy = item.copied(store.app)
        val output = LibraryItem.privateFile(copy.file, copy.mime, copy.name)
        owned.add(copy.file.path)
        if (!live) clean() else opened[item.uri] = output
        return output
    }
    val edits = mutableStateMapOf<Uri, LibraryItem>()
    val extras = mutableStateListOf<LibraryItem>()
    var preview by mutableStateOf<LibraryItem?>(null)
    var tab by mutableStateOf(initial)
    var poll by mutableStateOf(dev.ondori.digues.domain.PollDraft())

    fun sendPoll() {
        val content = poll
        if (!live || busy || !content.canSend || c.sending) return
        busy = true
        store.action(R.string.d_couldn_t_send) {
            try {
                val key = store.webxdc.createPoll(c, content)
                close()
                try { store.webxdc.initialize(key) } finally { c.reload() }
            } finally { busy = false }
        }
    }
    var caption by mutableStateOf(c.input.text)
    var busy by mutableStateOf(false)
    var onlySelected by mutableStateOf(false)
    var asFiles by mutableStateOf(initial == "file")
    var camera by mutableStateOf(false)
    private var live = true
    private val owned = mutableSetOf<String>()
    private var action: Job? = null

    fun selectionIndex(item: LibraryItem) = selected.indexOfFirst { it.uri == item.uri }

    fun forget(uris: Set<Uri>) {
        if (busy || !live || uris.isEmpty()) return
        selected.removeAll { it.uri in uris }
        if (selected.isEmpty()) onlySelected = false
        if (preview?.uri in uris) preview = null
        for (uri in uris) {
            opened.remove(uri)
            edits.remove(uri)
        }
    }

    fun pick(item: LibraryItem) {
        if (busy || !live) return
        val index = selectionIndex(item)
        if (index >= 0) selected.removeAt(index) else selected.add(item)
        if (selected.isEmpty()) onlySelected = false
    }

    fun add(item: LibraryItem) {
        item.owned?.let(owned::add)
        if (!live) {
            clean()
            return
        }
        extras.add(0, item)
        if (selectionIndex(item) < 0) selected.add(item)
    }

    fun replace(original: LibraryItem, edited: LibraryItem) {
        edited.owned?.let(owned::add)
        if (!live || c.account != store.accountId) {
            clean()
            return
        }
        edits[original.uri] = edited
        if (selectionIndex(original) < 0) selected.add(original)
    }

    private fun clean() {
        val remove = owned.toList()
        owned.clear()
        store.scope.launch(Dispatchers.IO) { for (path in remove) store.app.discardAttachment(c.account, path) }
    }

    fun close() {
        if (!live) return
        live = false
        action?.cancel()
        if (c.attaching === this) c.attaching = null
        clean()
    }

    private fun run(fallback: Int, block: suspend () -> Unit) {
        if (busy || !live) return
        busy = true
        action = store.action(fallback) {
            try { block() } finally { busy = false }
        }
    }

    fun import(uris: List<Uri>, files: Boolean, view: Boolean) {
        if (uris.isEmpty()) return
        asFiles = files
        run(R.string.d_couldn_t_load_items) {
            var first: LibraryItem? = null
            var failure: Exception? = null
            for (uri in uris.distinct()) {
                try {
                    val copy = store.app.copyFile(uri)
                    val item = LibraryItem.privateFile(copy.file, copy.mime, copy.name)
                    add(item)
                    if (first == null) first = item
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) { failure = e }
            }
            if (live && view && first != null) {
                if (first.type in listOf("Image", "Gif", "Video")) preview = first
                else tab = "file"
            }
            failure?.let { throw it }
        }
    }

    fun sendPlace(point: dev.ondori.digues.domain.Geo) = run(R.string.d_couldn_t_share_location) {
        c.sendContent(point.data())
        close()
    }

    fun startLive(seconds: Int) = run(R.string.d_couldn_t_share_location) {
        withContext(NonCancellable) { store.live.start(c.key, seconds) }
        c.latest()
        close()
    }

    fun sendApp(catalog: dev.ondori.digues.domain.CatalogApp? = null, recent: ChatMessage? = null,
                pin: dev.ondori.digues.domain.AppPin? = null, uri: Uri? = null) = run(R.string.d_couldn_t_send) {
        var temporary: java.io.File? = null
        try {
            val (file, name) = when {
                catalog != null -> {
                    val archive = store.appLibrary.app(c.account, catalog)
                    temporary = archive
                    archive to catalog.file.substringAfterLast('/')
                }
                pin != null -> store.shortcuts.file(c.account, pin) to pin.filename
                recent != null -> {
                    val m = c.client.getMessage(c.message(recent.id))
                    require(m.isOutgoing && m.viewType == "Webxdc" && m.file == recent.file)
                    java.io.File(requireNotNull(m.file)) to requireNotNull(m.fileName)
                }
                else -> {
                    val local = store.app.copyFile(requireNotNull(uri), dev.ondori.digues.domain.AppCatalog.maxApp.toLong())
                    temporary = local.file
                    local.file to local.name
                }
            }
            AppLibrary.validate(file)
            if (!live || c.account != store.accountId) return@run
            val id = c.sendContent(MessageData(viewtype = "Webxdc", file = file.path, filename = name))
            store.updateProfile(c.account) { it.copy(recentApps = (listOf(id) + it.recentApps).distinct().take(24)) }
            close()
        } finally { withContext(NonCancellable + Dispatchers.IO) { temporary?.delete() } }
    }

    fun contact(id: Long) = run(R.string.d_couldn_t_send) {
        val data = c.client.rpc<String>("make_vcard", c.account, listOf(id))
        check(data.isNotBlank())
        val card = store.app.makeCard(c.account, data)
        card.file?.let(owned::add)
        deliver(listOf(card))
    }

    fun send() = run(R.string.d_couldn_t_send) {
        val items = selected.toList()
        if (items.isEmpty()) return@run
        val prepared = mutableListOf<MessageData>()
        val options = store.options
        val files = asFiles
        try {
            for (item in items) {
                val source = edits[item.uri] ?: opened[item.uri] ?: item
                val result = store.app.prepareMedia(c.account, source, options, files)
                prepared += result
                result.file?.let(owned::add)
            }
            deliver(prepared)
        } finally {
            if (!live) clean()
        }
    }

    fun deliver(prepared: List<MessageData>) {
        if (prepared.isEmpty() || !live || !c.canCompose || c.sending) return
        prepared.forEach { owned.remove(it.file) }
        c.attachments += prepared
        c.setText(caption)
        c.attaching = null
        live = false
        clean()
        c.submit()
    }
}
