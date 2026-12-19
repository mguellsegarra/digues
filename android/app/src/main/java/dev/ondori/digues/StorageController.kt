package dev.ondori.digues

import androidx.compose.runtime.*
import coil3.imageLoader
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.MediaCache
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.*

internal fun File.cacheEntries(
    names: List<String> = listOf("links", "apps", "tiles", "stickers")
): Sequence<File> = sequence {
    for (name in names) {
        val root = resolve(name)
        // Android can provide several paths to the same sandbox. Check the entries inside it.
        if (!Files.isDirectory(root.toPath(), NOFOLLOW_LINKS)) continue
        yieldAll(root.walkTopDown().maxDepth(3).onEnter { Files.isDirectory(it.toPath(), NOFOLLOW_LINKS) }
            .filter { !it.name.startsWith("journal") && Files.isRegularFile(it.toPath(), NOFOLLOW_LINKS) })
    }
}

internal suspend fun AppStore.cacheSize(): Long = withContext(Dispatchers.IO) {
    app.cacheDir.cacheEntries().sumOf { it.length() } + (app.imageLoader.diskCache?.size ?: 0L)
}

internal suspend fun AppStore.clearCaches() = withContext(Dispatchers.IO) {
    app.imageLoader.diskCache?.clear()
    app.imageLoader.memoryCache?.clear()
    previews.forget()
    stickers.archives.clear()
    MediaCache.clear()
    mapImages.clear()
    for (file in app.cacheDir.cacheEntries(listOf("apps"))) {
        if (file.extension in setOf("new", "bak")) continue
        check(file.delete() || !file.exists())
    }
    appLibrary.forget()
}

internal class StorageController(private val store: AppStore, private val account: Long) {
    private val pending = Channel<Unit>(Channel.CONFLATED)
    private val serial = Mutex()
    var usage by mutableStateOf<StorageUsage?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var busy by mutableStateOf(false)
        private set

    fun refresh() { pending.trySend(Unit) }

    suspend fun observe() = coroutineScope {
        launch {
            store.events.filter {
                it.overflow || it.contextId == account &&
                    it.kind in setOf("MsgsChanged", "IncomingMsg", "MsgDeleted", "ChatModified", "MsgDownloadProgress")
            }.collect { refresh() }
        }
        refresh()
        for (request in pending) serial.withLock {
            val result = optional { store.client.storageUsage(account, store.cacheSize()) }
            ensureActive()
            if (store.accountId != account) return@withLock
            failed = result == null
            if (result != null) usage = result
        }
    }

    private fun change(action: suspend () -> Unit) {
        if (busy || store.accountId != account) return
        busy = true
        store.action {
            try {
                serial.withLock {
                    check(store.accountId == account)
                    action()
                }
            } finally {
                refresh()
                busy = false
            }
        }
    }

    fun clear() = change { store.clearCaches() }

    fun delete(items: List<StorageItem>, chatId: Long?) = change {
        val fresh = store.client.storageUsage(account, 0)
        val ids = fresh.deletionIds(items, chatId)
        check(store.accountId == account)
        store.client.deleteMessages(account, ids)
    }
}
