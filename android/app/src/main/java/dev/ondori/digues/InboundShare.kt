package dev.ondori.digues

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import androidx.compose.runtime.*
import androidx.core.content.IntentCompat
import androidx.lifecycle.ViewModel
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import kotlinx.coroutines.*

internal class ExternalRequests : ViewModel() {
    private val pending = mutableStateListOf<Intent>()
    val intent get() = pending.firstOrNull()
    var share by mutableStateOf<InboundShare?>(null)
        private set

    fun receive(intent: Intent) {
        if (pending.size < 8 && intent.action in setOf(Intent.ACTION_VIEW, Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE)) pending.add(intent)
    }

    fun show(store: AppStore, id: Long, item: Intent) {
        if (item === intent && share == null) share = InboundShare(store, id, item).apply { load() }
    }

    fun consume(item: Intent?) {
        if (item == null || item !== intent) return
        share?.close()
        share = null
        pending.removeAt(0)
    }

    override fun onCleared() {
        share?.close()
        share = null
        pending.clear()
    }
}

internal data class SharedSources(val text: List<String>, val files: List<Uri>, val open: Boolean)

internal fun Context.sharedSources(intent: Intent): SharedSources {
    val multiple = intent.action == Intent.ACTION_SEND_MULTIPLE
    val view = intent.action == Intent.ACTION_VIEW
    val streams = linkedSetOf<Uri>()
    val text = linkedSetOf<String>()
    if (view) streams += requireNotNull(intent.data)
    else {
        if (multiple) {
            streams += IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            intent.getCharSequenceArrayListExtra(Intent.EXTRA_TEXT)?.forEach { text += it.toString() }
        } else {
            IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)?.let(streams::add)
        }
        intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.let { text += it.toString() }
        intent.clipData?.let { clip ->
            for (index in 0 until clip.itemCount) {
                val item = clip.getItemAt(index)
                item.uri?.let(streams::add)
                item.text?.let { text += it.toString() }
            }
        }
    }
    for (uri in streams) {
        require(uri.scheme == "content" && !uri.authority.isNullOrBlank() &&
            !uri.authority.orEmpty().substringAfterLast('@').equals("$packageName.shared", true))
        // Require an explicit URI grant. A caller cannot borrow this app's photo or contact permissions.
        require(checkUriPermission(uri, Process.myPid(), Process.myUid(),
            Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED)
    }
    require(streams.isNotEmpty() || text.any(String::isNotBlank))
    return SharedSources(text.filter(String::isNotBlank), streams.toList(), view)
}

internal data class SharedInvite(val result: QRResult, val code: String, val name: String)

internal class InboundShare(val store: AppStore, val origin: Long, val source: Intent) {
    var account by mutableLongStateOf(origin)
        private set
    var loading by mutableStateOf(true)
        private set
    var sending by mutableStateOf(false)
        private set
    var completed by mutableStateOf(false)
        private set
    var remaining by mutableIntStateOf(0)
        private set
    var loadFailed by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Int?>(null)
        private set
    var files by mutableStateOf<List<PickedFile>>(emptyList())
        private set
    var text by mutableStateOf<List<String>>(emptyList())
        private set
    var query by mutableStateOf("")
    var caption by mutableStateOf("")
    var invite by mutableStateOf<SharedInvite?>(null)
        private set
    val selected = mutableStateListOf<ChatKey>()
    private var batch: ShareBatch? = null
    private val owned = linkedSetOf<String>()
    private var fetch: Job? = null
    private var submit: Job? = null
    private var closed = false
    val locked get() = sending || completed || remaining > 0
    private val valid get() = !closed && origin == store.accountId && store.profiles.any { it.id == account }

    fun load() {
        if (locked) return
        fetch?.cancel()
        loading = true
        failure = null
        loadFailed = false
        fetch = store.scope.launch {
            try {
                val content = withContext(Dispatchers.IO) { store.app.sharedSources(source) }
                val copies = mutableListOf<PickedFile>()
                for (uri in content.files) {
                    val copy = store.app.copyFile(uri, if (content.open) AppCatalog.maxApp.toLong() else Long.MAX_VALUE)
                    owned += copy.file.path
                    copies += copy
                    if (content.open || copy.isApp()) AppLibrary.validate(copy.file)
                }
                val parts = if (store.options.linkCleaner) {
                    val filters = store.filters
                    withContext(Dispatchers.Default) { content.text.map { PastedLinkCleaner.clean(it, filters) } }
                } else content.text
                ensureActive()
                if (!valid) return@launch
                files = copies
                text = parts
                invite = invitation(account)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                loadFailed = true
                failure = e.userMessage(R.string.d_digues_can_t_send_this_content)
                clean()
            } finally {
                if (isActive) loading = false
            }
        }
    }

    private fun PickedFile.isApp() = name.endsWith(".xdc", true) || mime == "application/webxdc+zip"

    private suspend fun invitation(id: Long): SharedInvite? {
        if (files.isNotEmpty()) return null
        val code = DeepLink.sharedInvite(text) ?: return null
        val result = optional { store.client.checkQr(id, code) } ?: return null
        val name = when (result.kind) {
            "askVerifyContact" -> store.client.getContact(id, result.contactId ?: return null).displayName
            "askVerifyGroup" -> result.grpname.orEmpty()
            "askJoinBroadcast" -> result.name.orEmpty()
            else -> return null
        }
        return SharedInvite(result, code, name)
    }

    fun choose(id: Long) {
        if (locked || loading || account == id || store.profiles.none { it.id == id }) return
        account = id
        query = ""
        selected.clear()
        if (invite == null && (files.isNotEmpty() || DeepLink.sharedInvite(text) == null)) return
        invite = null
        loading = true
        fetch = store.scope.launch {
            try { invite = invitation(id) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { loadFailed = true; failure = e.userMessage(R.string.d_couldn_t_load_items) }
            finally { if (isActive) loading = false }
        }
    }

    fun toggle(chat: ChatKey) {
        if (!locked && !loading && valid && chat.accountId == account && !selected.remove(chat)) selected.add(chat)
    }

    private suspend fun prepare(): ShareBatch {
        val messages = mutableListOf<MessageData>()
        val opts = store.options
        for (copy in files) {
            if (source.action == Intent.ACTION_VIEW || copy.isApp()) {
                val name = safeName(copy.name).let { if (it.endsWith(".xdc", true)) it else "$it.xdc" }
                messages += MessageData(viewtype = "Webxdc", filename = name, file = copy.file.path)
            } else {
                val item = LibraryItem.privateFile(copy.file, copy.mime, copy.name)
                val message = store.app.prepareMedia(account, item, opts, false)
                message.file?.let(owned::add)
                messages += message
            }
        }
        return ShareBatch(selected.toList(), shareMessages(caption, text, messages))
    }

    fun send() {
        if (loading || sending || completed || !valid || invite == null && selected.isEmpty()) return
        sending = true
        failure = null
        submit = store.scope.launch {
            try {
                val join = invite
                if (join != null) {
                    ChatInvitation(account, join.result, join.code).join(store.client)
                } else {
                    val prepared = batch ?: prepare().also { batch = it }
                    check(valid)
                    remaining = prepared.remaining
                    prepared.deliver(store.client) { remaining = it }
                }
                store.refresh()
                completed = true
                clean()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = e.userMessage(R.string.d_couldn_t_send)
            } finally {
                sending = false
                if (closed) clean()
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        fetch?.cancel()
        if (submit?.isActive != true) clean()
    }

    private fun clean() {
        val paths = owned.toList()
        owned.clear()
        store.scope.launch(Dispatchers.IO) {
            for (path in paths) store.app.discardAttachment(account, path)
        }
    }
}
