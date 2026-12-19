package dev.ondori.digues

import android.content.Intent
import android.database.ContentObserver
import android.net.Uri
import androidx.compose.runtime.*
import androidx.core.net.toUri
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal class FolderSync(private val store: AppStore) {
    private val grantFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    private val grants = Mutex()
    private val resolver get() = store.app.contentResolver

    private data class Binding(val id: Long, val address: String, val tree: String, val file: String)
    data class Status(val accountId: Long, val failed: Boolean = false, val syncedAt: Long? = null)
    var status by mutableStateOf<Status?>(null)
        private set
    private var requested by mutableLongStateOf(0L)

    private fun binding(): Binding? {
        if (!store.started || !store.foreground || store.changing || store.options.offline) return null
        val profile = store.profile ?: return null
        val link = store.options.profile(profile.id).folderSync ?: return null
        return Binding(profile.id, profile.address, link.tree, link.file)
    }

    init {
        store.scope.launch {
            snapshotFlow { binding() }.collectLatest { owner ->
                status = null
                if (owner == null) return@collectLatest
                try {
                    observe(owner)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    if (binding() == owner) status = Status(owner.id, failed = true)
                }
            }
        }
        store.scope.launch {
            snapshotFlow {
                val dialogs = store.dialogs ?: return@snapshotFlow null
                val profile = store.options.profile(dialogs.accountId)
                if (profile.folders.none { it.pendingIncluded.isNotEmpty() || it.pendingExcluded.isNotEmpty() }) null
                else dialogs to profile.folders
            }.filterNotNull().collectLatest { (dialogs, folders) ->
                val id = dialogs.accountId
                val resolved = withContext(Dispatchers.Default) {
                    ProfileOptions(folders = folders).resolveFolders(dialogs.all).folders
                }
                if (store.dialogs === dialogs && store.options.profile(id).folders == folders && resolved != folders) {
                    applyProfile(id) { it.copy(folders = resolved) }
                }
            }
        }
    }

    fun retry(id: Long) {
        if (id == store.accountId) requested++
    }

    fun select(id: Long, uri: Uri?) = store.action(R.string.android_folder_sync_failed) {
        grants.withLock {
            val profile = store.profile?.takeIf { it.id == id } ?: return@withLock
            val previous = store.options.profile(id).folderSync
            val next = uri?.let {
                withContext(Dispatchers.IO) {
                    val file = folderFileName(profile.address)
                    FolderDocuments(resolver, it)
                    resolver.takePersistableUriPermission(it, grantFlags)
                    FolderLink(it.toString(), file)
                }
            }
            if (store.accountId != id || store.profile?.address != profile.address) {
                releaseUnused(next)
                return@withLock
            }
            applyProfile(id) { it.copy(folderSync = next) }
            releaseUnused(previous)
        }
    }

    suspend fun forget(link: FolderLink?) = grants.withLock { releaseUnused(link) }

    private suspend fun releaseUnused(link: FolderLink?) {
        if (link == null || store.options.profiles.values.any { it.folderSync?.tree == link.tree }) return
        withContext(Dispatchers.IO) {
            // Access may have been revoked by the provider while the profile was inactive.
            optional { resolver.releasePersistableUriPermission(link.tree.toUri(), grantFlags) }
        }
    }

    private fun applyProfile(id: Long, transform: (ProfileOptions) -> ProfileOptions) {
        store.update { options -> options.copy(profiles = options.profiles + (id to transform(options.profile(id)))) }
    }

    private suspend fun observe(owner: Binding): Unit = coroutineScope {
        val events = Channel<Unit>(Channel.CONFLATED)
        val docs = withContext(Dispatchers.IO) {
            check(owner.file == folderFileName(owner.address))
            FolderDocuments(resolver, owner.tree.toUri())
        }
        val observer = object : ContentObserver(null) {
            override fun onChange(selfChange: Boolean) {
                store.scope.launch {
                    if (binding() == owner && status?.failed != true) events.trySend(Unit)
                }
            }
        }
        launch {
            snapshotFlow { store.options.profile(owner.id).folderRevision to requested }
                .collect { events.trySend(Unit) }
        }
        try {
            withContext(Dispatchers.IO) {
                optional { resolver.registerContentObserver(docs.children, true, observer) }
            }
            for (event in events) {
                if (binding() != owner) break
                val local = store.options.profile(owner.id)
                val chats = store.dialogs?.takeIf { it.accountId == owner.id }?.all ?: continue
                fun current(): Boolean {
                    val current = store.options.profile(owner.id)
                    return binding() == owner && current.folderSync == local.folderSync &&
                        current.folderRevision == local.folderRevision && current.sameFolders(local)
                }
                status = Status(owner.id)
                val result = optional {
                    withContext(Dispatchers.IO) {
                        docs.reconcile(local, chats, System.currentTimeMillis()) {
                            withContext(Dispatchers.Main.immediate) { current() }
                        }
                    }
                }
                if (!current()) continue
                if (result == null) {
                    status = Status(owner.id, failed = true)
                    events.tryReceive()
                    continue
                }
                if (result != local) applyProfile(owner.id) { options ->
                    options.copy(folders = result.folders, allChatsPosition = result.allChatsPosition,
                        showTags = result.showTags, folderRevision = result.folderRevision, folderSync = result.folderSync)
                }
                status = Status(owner.id, syncedAt = System.currentTimeMillis())
            }
        } finally {
            events.close()
            withContext(NonCancellable + Dispatchers.IO) { optional { resolver.unregisterContentObserver(observer) } }
        }
    }
}
