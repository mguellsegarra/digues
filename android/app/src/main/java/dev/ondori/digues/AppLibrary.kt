package dev.ondori.digues

import android.util.AtomicFile
import android.util.LruCache
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.File
import java.security.MessageDigest
import java.util.Base64
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.*
import kotlinx.serialization.json.*

internal class AppLibrary(private val store: AppStore) {
    private data class Catalog(val apps: List<CatalogApp>, val refreshed: Boolean)

    private val requests = Array(8) { Mutex() }
    private val io = Dispatchers.IO.limitedParallelism(3)
    private val downloads = Semaphore(3)
    private val icons = object : LruCache<Pair<Long, String>, ByteArray>(6 shl 20) {
        override fun sizeOf(key: Pair<Long, String>, value: ByteArray) = value.size
    }
    private val lists = LruCache<Pair<Long, String>, Catalog>(8)
    private val locks = Array(8) { Mutex() }

    private fun cache(id: Long, url: String): AtomicFile {
        val hash = MessageDigest.getInstance("SHA-256").digest(url.toByteArray()).joinToString("") { "%02x".format(it) }
        return AtomicFile(File(store.app.cacheDir, "apps/$id/$hash"))
    }

    private suspend fun download(id: Long, url: String, limit: Int): ByteArray = withContext(io) {
        downloads.withPermit {
            require(PublicWeb.fetchable(url))
            if (store.options.offline) throw UserError(R.string.d_offline_mode)
            val result = store.client.rpc<JsonObject>("get_http_response", id, url)
            val encoded = requireNotNull(result.string("blob"))
            require(encoded.length.toLong() <= (limit + 2L) / 3 * 4)
            val bytes = Base64.getDecoder().decode(encoded)
            require(bytes.size in 1..limit)
            bytes
        }
    }

    fun forget() { icons.evictAll(); lists.evictAll() }

    fun cached(id: Long, base: String) = lists[id to base]?.apps
    private fun request(id: Long, base: String) = requests[(id to base).hashCode().and(7)]
    suspend fun saved(id: Long, base: String): List<CatalogApp>? = withContext(io) {
        request(id, base).withLock {
            cached(id, base) ?: optional {
                val apps = AppCatalog.parse(cache(id, base).readFully(), base).takeIf { it.isNotEmpty() } ?: return@optional null
                ensureActive()
                lists.put(id to base, Catalog(apps, false))
                apps
            }
        }
    }

    suspend fun fetch(id: Long, base: String, force: Boolean = false): List<CatalogApp> = withContext(io) {
        request(id, base).withLock {
            if (!force) lists[id to base]?.takeIf { it.refreshed }?.let { return@withLock it.apps }
            val url = requireNotNull(AppCatalog.resolve(base, AppCatalog.file))
            val data = download(id, url, AppCatalog.maxList)
            val entries = AppCatalog.parse(data, base)
            if (entries.isEmpty()) throw UserError(R.string.d_no_app_catalog_was_found_at_this_address)
            ensureActive()
            optional { cache(id, base).replace(data) }
            ensureActive()
            lists.put(id to base, Catalog(entries, true))
            entries
        }
    }

    fun warm(id: Long, url: String) = icons[id to url]

    suspend fun icon(id: Long, url: String): ByteArray? = withContext(io) {
        locks[url.hashCode().and(7)].withLock {
            warm(id, url) ?: optional {
                val file = cache(id, url)
                val image = optional { file.readFully() } ?: download(id, url, 1_000_000).also {
                    ensureActive()
                    optional { file.replace(it) }
                }
                ensureActive()
                icons.put(id to url, image)
                image
            }
        }
    }

    suspend fun app(id: Long, item: CatalogApp): File = withContext(io) {
        val name = item.file.substringAfterLast('/')
        require(name.endsWith(".xdc", true) && name.length <= 180)
        val data = download(id, item.file, AppCatalog.maxApp)
        val file = File.createTempFile("app-$id-", ".xdc", store.app.cacheDir)
        try {
            file.writeBytes(data)
            validate(file)
            file
        } catch (e: Exception) {
            file.delete()
            throw e
        }
    }

    suspend fun recent(account: Long): List<ChatMessage> {
        val keys = store.options.profile(account).recentApps
        val ids = store.client.rpc<List<Long>>("get_chat_media", account, null, "Webxdc", null, null)
        val messages = mutableListOf<ChatMessage>()
        val used = mutableSetOf<String>()
        for (batch in (keys + ids.asReversed()).distinct().chunked(50)) {
            val rows = store.client.getMessages(account, batch)
            for (id in batch) {
                val row = (rows[id] as? MessageResult.Message)?.message ?: continue
                val name = row.fileName ?: continue
                if (!row.isOutgoing || row.needsDownload || row.file == null || row.viewType != "Webxdc" ||
                    StickerFiles.catalog(name) || StickerFiles.pack(name) || !used.add(name)) continue
                messages.add(row)
                if (messages.size == 18) return messages
            }
        }
        return messages
    }

    fun forget(id: Long) {
        for (key in lists.snapshot().keys) if (key.first == id) lists.remove(key)
        for (key in icons.snapshot().keys) if (key.first == id) icons.remove(key)
    }

    companion object {
        suspend fun validate(file: File) = withContext(Dispatchers.IO) {
            try {
                require(file.length() in 1..AppCatalog.maxApp.toLong())
                AppArchive.open(file.path) { archive ->
                    require(requireNotNull(archive.entries["index.html"]).size in 1..(8L shl 20))
                    require(archive.entries.values.all { it.size in 0..(32L shl 20) })
                    require(archive.entries.values.sumOf { it.size } <= 128L shl 20)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                throw UserError(R.string.d_this_file_isn_t_a_chat_app)
            }
        }
    }
}
