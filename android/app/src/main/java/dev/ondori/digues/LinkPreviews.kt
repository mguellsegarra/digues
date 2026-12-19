package dev.ondori.digues

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.AtomicFile
import android.util.LruCache
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.security.MessageDigest
import java.util.Base64
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient
import dev.ondori.digues.media.*
import kotlinx.serialization.json.*

@Serializable
internal data class LinkCard(
    val url: String, val site: String, val title: String?, val description: String?, val imagePath: String?,
    val width: Int, val height: Int, @Transient val image: MediaFile? = null
) {
    val wide get() = width >= 200 && width >= height * .9f
}

internal data class ComposerPreview(val url: String, val card: LinkCard? = null)

internal fun digest(value: String): String = MessageDigest.getInstance("SHA-256").digest(value.encodeToByteArray())
    .joinToString("") { "%02x".format(it) }

internal class LinkPreviews(
    private val context: Context,
    private val download: suspend (String, Int, Boolean, (String) -> Boolean) -> Downloaded = PublicWeb::get
) {
    private data class Key(val account: Long, val url: String)
    private val cache = LruCache<Key, LinkCard>(200)
    private val failed = LruCache<Key, Long>(100)
    private val disk = Mutex()
    private val downloads = Array(8) { Mutex() }
    private val requests = Semaphore(3)
    private val removed = mutableSetOf<Long>()
    @Volatile private var generation = 0L
    private val folder get() = File(context.cacheDir, "links")

    fun warm(account: Long, url: String): LinkCard? = cache[Key(account, url)]

    suspend fun forget() = withContext(Dispatchers.IO) {
        disk.withLock {
            generation++
            cache.evictAll()
            failed.evictAll()
            val root = folder.toPath()
            if (Files.isDirectory(root, NOFOLLOW_LINKS)) {
                Files.newDirectoryStream(root).use { entries ->
                    for (file in entries) {
                        if (Files.isRegularFile(file, NOFOLLOW_LINKS)) Files.deleteIfExists(file)
                    }
                }
            }
        }
    }

    suspend fun forget(account: Long) = disk.withLock {
        // The core never reuses a removed account id. Profile cleanup owns the on-disk files.
        removed.add(account)
        cache.snapshot().keys.filter { it.account == account }.forEach(cache::remove)
        failed.snapshot().keys.filter { it.account == account }.forEach(failed::remove)
    }

    private suspend fun keep(key: Key, card: LinkCard): LinkCard {
        val file = card.imagePath?.let { MediaCache.describe(key.account, it, "Image") }
        val value = card.copy(image = file)
        currentCoroutineContext().ensureActive()
        cache.put(key, value)
        return value
    }

    private suspend fun read(key: Key, index: AtomicFile, jpeg: File): LinkCard? {
        cache[key]?.let {
            if (it.imagePath == null || File(it.imagePath).isFile) return it
            cache.remove(key)
        }
        if (!index.baseFile.isFile || index.baseFile.length() > 64 * 1024) return null
        val hit = optional { wire.decodeFromString<LinkCard>(index.readFully().decodeToString()) } ?: return null
        if (hit.url != key.url || hit.imagePath != null && (hit.imagePath != jpeg.path || !jpeg.isFile)) return null
        return keep(key, hit)
    }

    suspend fun fetch(account: Long, url: String, cachedOnly: Boolean = false): LinkCard? {
        val started = generation
        fun valid() = started == generation && account !in removed
        return withContext(Dispatchers.IO) {
            if (!PublicWeb.fetchable(url) || DeepLink.parse(url) != null) return@withContext null
            val key = Key(account, url)
            val stem = "$account-" + digest(url)
            val jpeg = File(folder, "$stem.jpg")
            val index = AtomicFile(File(folder, "$stem.json"))
            // A chat's first layout must never queue behind a page or image download.
            disk.withLock {
                if (!valid()) return@withContext null
                val hit = read(key, index, jpeg)
                if (hit != null || cachedOnly) return@withContext hit
            }
            downloads[Math.floorMod(key.hashCode(), downloads.size)].withLock {
                disk.withLock {
                    if (!valid() || (failed[key] ?: 0L) > System.currentTimeMillis()) return@withContext null
                    cache[key]?.let { return@withContext it }
                }
                requests.withPermit {
                    if (!disk.withLock { valid() }) return@withPermit null
                    val data = optional { download(url, 256 * 1024, true) { it.contains("html") } }
                    if (data == null) {
                        disk.withLock { if (valid()) failed.put(key, System.currentTimeMillis() + 120_000L) }
                        return@withPermit null
                    }
                    val meta = PageMetadata.parse(data.bytes.decodeToString(), data.url)
                    val image = meta.image?.let { link ->
                        if (!disk.withLock { valid() }) return@withPermit null
                        optional {
                            val bytes = download(link, 5 * 1024 * 1024, false) { it.startsWith("image/") }.bytes
                            ensureActive()
                            prepareImage(bytes)
                        }
                    }
                    ensureActive()
                    disk.withLock commit@{
                        if (!valid()) return@commit null
                        val path = image?.let { optional { AtomicFile(jpeg).replace(it.bytes); jpeg.path } }
                        if (path == null && meta.title == null && meta.description == null) return@commit null
                        val result = LinkCard(url, meta.site, meta.title, meta.description, path,
                            image?.width ?: 0, image?.height ?: 0)
                        optional { index.replace(wire.encodeToString(result).encodeToByteArray()) }
                        keep(key, result)
                    }
                }
            }
        }
    }

    private class Picture(val bytes: ByteArray, val width: Int, val height: Int)

    private fun prepareImage(data: ByteArray): Picture? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, options)
        if (options.outWidth < 1 || options.outHeight < 1) return null
        options.inJustDecodeBounds = false
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 1024) {
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        }
        val bitmap = BitmapFactory.decodeByteArray(data, 0, data.size, options) ?: return null
        return try {
            val stream = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 85, stream)) return null
            Picture(stream.toByteArray(), bitmap.width, bitmap.height)
        } finally { bitmap.recycle() }
    }
}

internal suspend fun CoreClient.readTrackingFilter(context: Context, account: Long, url: String, force: Boolean, offline: Boolean):
    TrackingFilter = withContext(Dispatchers.IO) {
    require(PublicWeb.fetchable(url))
    val file = AtomicFile(File(context.noBackupFilesDir, "filters/$account-${digest(url)}.txt"))
    val old = optional { TrackingFilter.parse(file.readFully().decodeToString()) }
    if (old != null && !force && (offline || file.baseFile.lastModified() + old.lifetime * 1000L >= System.currentTimeMillis())) {
        return@withContext old
    }
    check(!offline)
    val fetched = try {
        val result = rpc<JsonObject>("get_http_response", account, url)
        val data = result.getValue("blob").jsonPrimitive.content
        require(data.length <= 4_000_000)
        val bytes = Base64.getDecoder().decode(data)
        val list = requireNotNull(TrackingFilter.parse(bytes.decodeToString(throwOnInvalidSequence = true)))
        file.replace(bytes)
        list
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        if (force || old == null) throw e
        old
    }
    fetched
}
