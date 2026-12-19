package dev.ondori.digues.media

import android.graphics.BitmapFactory
import android.util.AtomicFile
import android.util.LruCache
import dev.ondori.digues.cacheEntries
import dev.ondori.digues.core.ChatMessage
import dev.ondori.digues.domain.*
import dev.ondori.digues.replace
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.security.MessageDigest
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal fun stickerHash(data: ByteArray) = MessageDigest.getInstance("SHA-256").digest(data)
    .joinToString("") { "%02x".format(it) }

internal fun validSticker(name: String, data: ByteArray): Boolean {
    if (data.size !in 1..StickerFiles.limit(name)) return false
    val mime = when (name.substringAfterLast('.').lowercase()) {
        "tgs" -> return runCatching { AnimatedStickers.unpack(data) }.isSuccess
        "png" -> "image/png"
        "jpeg", "jpg" -> "image/jpeg"
        "webp" -> "image/webp"
        "heic" -> "image/heif"
        "gif" -> "image/gif"
        else -> return false
    }
    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(data, 0, data.size, opts)
    val decoded = opts.outMimeType
    return (decoded == mime || (mime == "image/heif" && decoded == "image/heic")) &&
        opts.outWidth in 1..2048 && opts.outHeight in 1..2048
}

internal data class StickerSource(val account: Long, val message: Long, val file: String, val bytes: Long) {
    constructor(account: Long, m: ChatMessage) : this(account, m.id, m.file.orEmpty(), m.fileBytes)
}

internal class StickerBundle(
    val modified: Long, val size: Long, val manifest: PackManifest? = null, val catalog: StickerCatalog? = null
)

// The archive entry can have an opaque path. Its checked display name determines the format.
internal data class StickerAsset(val source: StickerSource, val path: String, val name: String = path)

internal class StickerArchives(private val root: () -> File) {
    private val gate = Mutex()
    private val bundles = LruCache<StickerSource, StickerBundle>(10)
    private class Picture(val modified: Long, val size: Long, val file: MediaFile)
    private val images = LruCache<StickerAsset, Picture>(256)
    private val retired = mutableSetOf<Long>()
    @Volatile private var generation = 0L

    fun warm(key: StickerSource) = bundles[key]
    fun warm(key: StickerAsset): MediaFile? {
        val bundle = warm(key.source) ?: return null
        return images[key]?.takeIf { it.modified == bundle.modified && it.size == bundle.size }?.file
    }

    suspend fun read(key: StickerSource, epoch: Long = generation) = withContext(Dispatchers.IO) {
        gate.withLock {
            check(epoch == generation && key.account !in retired)
            val file = File(key.file)
            val modified = file.lastModified()
            val size = file.length()
            val old = warm(key)
            if (old != null) {
                if (old.modified == modified && old.size == size && size > 0) return@withLock old
                bundles.remove(key)
                images.snapshot().keys.filter { it.source == key }.forEach(images::remove)
            }
            require(size > 0 && file.isFile)
            val bundle = AppArchive.open(key.file) {
                if ("stickers.json" in it.entries) StickerBundle(modified, size, manifest = PackManifest.read(it))
                else StickerBundle(modified, size, catalog = StickerCatalog.read(it))
            }
            ensureActive()
            check(modified == file.lastModified() && size == file.length())
            bundles.put(key, bundle)
            bundle
        }
    }

    suspend fun image(key: StickerAsset): MediaFile {
        val epoch = generation
        val source = key.source
        val bundle = read(source, epoch)
        return withContext(Dispatchers.IO) {
            gate.withLock {
                check(generation == epoch && source.account !in retired)
                require(StickerFiles.accepts(key.name))
                val original = File(source.file)
                fun unchanged() = original.lastModified() == bundle.modified && original.length() == bundle.size
                check(unchanged())
                warm(key)?.let { image ->
                    val saved = File(image.path)
                    if (saved.isFile && saved.lastModified() == image.modified && saved.length() == image.bytes)
                        return@withLock image
                    images.remove(key)
                }
                val data = AppArchive.open(source.file) { it.read(key.path, StickerFiles.limit(key.name)) }
                require(validSticker(key.name, data))
                ensureActive()
                check(unchanged())
                val directory = root().resolve("stickers/${source.account}")
                check(directory.mkdirs() || Files.isDirectory(directory.toPath(), NOFOLLOW_LINKS))
                val file = directory.resolve(stickerHash(data) + "." + key.name.substringAfterLast('.').lowercase())
                if (file.length() != data.size.toLong()) AtomicFile(file).replace(data)
                val image = requireNotNull(MediaCache.describe(source.account, file.path, "Sticker"))
                images.put(key, Picture(bundle.modified, bundle.size, image))
                image
            }
        }
    }

    suspend fun forget(account: Long) = withContext(Dispatchers.IO) {
        gate.withLock {
            retired.add(account)
            bundles.snapshot().keys.filter { it.account == account }.forEach(bundles::remove)
            images.snapshot().keys.filter { it.source.account == account }.forEach(images::remove)
        }
    }

    suspend fun clear() = withContext(Dispatchers.IO) {
        gate.withLock {
            generation++
            bundles.evictAll()
            images.evictAll()
            for (file in root().cacheEntries(listOf("stickers"))) Files.deleteIfExists(file.toPath())
        }
    }
}
