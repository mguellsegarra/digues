package dev.ondori.digues.media

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.util.LruCache
import androidx.exifinterface.media.ExifInterface
import com.airbnb.lottie.LottieComposition
import com.airbnb.lottie.LottieCompositionFactory
import dev.ondori.digues.core.ChatMessage
import dev.ondori.digues.domain.AnimatedStickers
import dev.ondori.digues.domain.StickerFiles
import dev.ondori.digues.domain.MediaSize
import dev.ondori.digues.domain.Music
import dev.ondori.digues.optional
import java.io.DataInputStream
import java.io.File
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.math.*

internal data class MediaFile(
    val account: Long, val path: String, val modified: Long, val type: String,
    val size: MediaSize, val durationMs: Long, val bytes: Long,
    val tgs: Boolean = type == "Sticker" && path.endsWith(".tgs", true),
    val animated: Boolean = type == "Gif",
    val music: Music? = null
) {
    val video get() = type == "Video"
    fun key(maxPx: Int) = ThumbnailKey(account, path, modified, maxPx)
}

internal data class ThumbnailKey(val account: Long, val path: String, val modified: Long, val maxPx: Int,
                                 val messageId: Long? = null, val contactIndex: Int? = null)

internal object MediaCache {
    private val cache = object : LruCache<ThumbnailKey, Bitmap>((Runtime.getRuntime().maxMemory() / 6)
        .coerceIn(12L shl 20, 72L shl 20).toInt()) {
        override fun sizeOf(key: ThumbnailKey, value: Bitmap) = value.allocationByteCount
    }
    private val animations = LruCache<ThumbnailKey, LottieComposition>(24)
    private val files = LruCache<ThumbnailKey, MediaFile>(512)
    private val locks = Array(8) { Mutex() }
    private val io = Dispatchers.IO.limitedParallelism(3)

    private val retired = mutableSetOf<Long>()
    @Volatile private var generation = 0L

    @Synchronized fun clear() {
        generation++
        cache.evictAll()
        files.evictAll()
        animations.evictAll()
    }

    @Synchronized fun forget(account: Long) {
        retired.add(account)
        cache.snapshot().keys.filter { it.account == account }.forEach(cache::remove)
        animations.snapshot().keys.filter { it.account == account }.forEach(animations::remove)
        files.snapshot().keys.filter { it.account == account }.forEach(files::remove)
    }
    fun warm(file: MediaFile, maxPx: Int): Bitmap? = cache[file.key(maxPx)]

    fun preview(file: MediaFile, maxPx: Int): Bitmap? =
        warm(file, maxPx) ?: (if (maxPx > 800) warm(file, 800) else null)
            ?: (if (maxPx > 400) warm(file, 400) else null)

    suspend fun describeAll(account: Long, messages: List<ChatMessage>): Map<Long, MediaFile> = coroutineScope {
        val result = mutableMapOf<Long, MediaFile>()
        val pending = messages.filter { it.file != null && !it.needsDownload }
        for (group in pending.chunked(3)) {
            group.map { message -> async(io) { message.id to optional { describe(account, message) } } }
                .awaitAll().forEach { (id, file) -> if (file != null) result[id] = file }
        }
        result
    }

    suspend fun describe(account: Long, message: ChatMessage) : MediaFile? {
        val path = message.file ?: return null
        if (message.needsDownload) return null
        val file = describe(account, path, message.viewType, MediaSize(message.dimensionsWidth, message.dimensionsHeight),
            message.duration.toLong(), message.viewType == "Sticker" && StickerFiles.vectorSource(message)) ?: return null
        if (!file.tgs) return file
        val rect = animation(file)?.bounds ?: return null
        return file.copy(size = MediaSize(rect.width(), rect.height()))
    }

    suspend fun describe(account: Long, path: String, type: String, hint: MediaSize = MediaSize(0, 0), duration: Long = 0L,
                         vector: Boolean = type == "Sticker" && path.endsWith(".tgs", true)):
        MediaFile? = withContext(io) {
        val started = generation
        if (synchronized(this@MediaCache) { account in retired }) return@withContext null
        val source = File(path)
        val stamp = source.lastModified()
        if (stamp == 0L && !source.exists()) return@withContext null
        val key = ThumbnailKey(account, path, stamp, 0)
        files[key]?.takeIf { it.type == type && it.tgs == vector }?.let { return@withContext it }
        var bounds = hint
        var length = duration
        var music: Music? = null
        var animated = type == "Gif" || path.endsWith(".gif", true)
        if (type in listOf("Audio", "Voice", "Video")) {
            optional {
                withMetadata(path) { reader ->
                    length = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: length
                    if (type == "Audio") {
                        music = Music.fromTags(
                            reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE),
                            reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST),
                            reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST)
                        )
                    }
                    if (type == "Video") {
                        val w = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: hint.width
                        val h = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: hint.height
                        val rotation = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                        bounds = if (rotation % 180 == 0) MediaSize(w, h) else MediaSize(h, w)
                    }
                }
            }
        } else if (type in listOf("Image", "Gif", "Sticker") && !vector) {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, options)
            animated = when (options.outMimeType) {
                "image/webp" -> source.hasAnimatedWebpHeader()
                "image/gif" -> true
                null -> animated
                else -> false
            }
            if (options.outWidth > 0 && options.outHeight > 0) {
                val rotated = type == "Image" && (optional { ExifInterface(path).rotationDegrees } ?: 0) % 180 != 0
                bounds = if (rotated) MediaSize(options.outHeight, options.outWidth) else MediaSize(options.outWidth, options.outHeight)
            }
        }
        ensureActive()
        val file = MediaFile(account, path, stamp, type, bounds, length.coerceAtLeast(0L), source.length(), vector, animated, music)
        if (!source.isFile || source.lastModified() != stamp) return@withContext null
        synchronized(this@MediaCache) {
            if (account in retired) return@withContext null
            if (started == generation) files.put(key, file)
        }
        file
    }

    // Only the VP8X animation flag requires a second, timed decoder after the cached poster.
    private fun File.hasAnimatedWebpHeader(): Boolean {
        if (length() < 30) return false
        val head = ByteArray(21)
        DataInputStream(inputStream()).use { it.readFully(head) }
        return head[20].toInt() and 2 != 0 && String(head, 0, 4, Charsets.US_ASCII) == "RIFF" &&
            String(head, 8, 8, Charsets.US_ASCII) == "WEBPVP8X"
    }

    private inline fun <R> withMetadata(path: String, block: (MediaMetadataRetriever) -> R): R {
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(path)
            return block(reader)
        } finally { reader.release() }
    }

    fun cardImage(file: MediaFile, messageId: Long, index: Int) =
        cache[file.key(132).copy(messageId = messageId, contactIndex = index)]

    suspend fun cardImage(file: MediaFile, messageId: Long, index: Int, data: String?): Bitmap? {
        if (data.isNullOrEmpty() || data.length > 4_000_000) return null
        val key = file.key(132).copy(messageId = messageId, contactIndex = index)
        val started = generation
        cache[key]?.let { return it }
        return withContext(io) {
            locks[Math.floorMod(key.hashCode(), locks.size)].withLock {
                cache[key]?.let { return@withLock it }
                if (synchronized(this@MediaCache) { file.account in retired }) return@withLock null
                val source = File(file.path)
                if (source.lastModified() != file.modified || source.length() != file.bytes) return@withLock null
                val bitmap = optional { decodeCardImage(data, key.maxPx) } ?: return@withLock null
                ensureActive()
                if (source.lastModified() != file.modified || source.length() != file.bytes) return@withLock null
                synchronized(this@MediaCache) {
                    if (file.account in retired) return@withLock null
                    if (started == generation) cache.put(key, bitmap)
                }
                bitmap
            }
        }
    }

    private suspend fun decodeCardImage(data: String, size: Int): Bitmap? {
        val bytes = android.util.Base64.decode(data, android.util.Base64.DEFAULT)
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        val side = max(options.outWidth, options.outHeight)
        if (options.outWidth <= 0 || options.outHeight <= 0) return null
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (side / options.inSampleSize >= size * 2) options.inSampleSize *= 2
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        return oriented(bitmap, size, optional { ExifInterface(bytes.inputStream()) })
    }

    fun warmAnimation(file: MediaFile): LottieComposition? = animations[file.key(0)]

    suspend fun animation(file: MediaFile): LottieComposition? {
        if (!file.tgs || file.bytes !in 1..StickerFiles.maxAnimation.toLong()) return null
        warmAnimation(file)?.let { return it }
        val started = generation
        val key = file.key(0)
        return withContext(io) {
            locks[Math.floorMod(key.hashCode(), locks.size)].withLock {
                warmAnimation(file)?.let { return@withLock it }
                if (synchronized(this@MediaCache) { file.account in retired }) return@withLock null
                val source = File(file.path)
                fun unchanged() = source.lastModified() == file.modified && source.length() == file.bytes
                if (!unchanged()) return@withLock null
                val result = optional {
                    val json = AnimatedStickers.read(file.path).toString()
                    // Use the profile cache only so clearing an account drops all of its animations.
                    LottieCompositionFactory.fromJsonStringSync(json, null).value
                }
                ensureActive()
                if (result == null || !unchanged()) return@withLock null
                synchronized(this@MediaCache) {
                    if (file.account in retired) return@withLock null
                    if (started == generation) animations.put(key, result)
                }
                result
            }
        }
    }

    suspend fun thumbnail(file: MediaFile, maxPx: Int): Bitmap? {
        if (file.tgs) return null
        val started = generation
        val key = file.key(maxPx)
        cache[key]?.let { return it }
        return withContext(io) {
            locks[Math.floorMod(key.hashCode(), locks.size)].withLock {
                cache[key]?.let { return@withLock it }
                if (synchronized(this@MediaCache) { file.account in retired }) return@withLock null
                val source = File(file.path)
                fun unchanged() = source.lastModified() == file.modified && source.length() == file.bytes
                if (!unchanged()) return@withLock null
                val result = optional {
                    if (file.video) withMetadata(file.path) { reader ->
                        val ratio = file.size.ratio
                        val width = (maxPx * minOf(ratio, 1f)).roundToInt().coerceAtLeast(1)
                        val height = (maxPx / maxOf(1f, ratio)).roundToInt().coerceAtLeast(1)
                        if (android.os.Build.VERSION.SDK_INT >= 27)
                            reader.getScaledFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, width, height)
                        else reader.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    } else decode(file.path, maxPx)
                }
                ensureActive()
                if (result == null || !unchanged()) return@withLock null
                synchronized(this@MediaCache) {
                    if (file.account in retired) return@withLock null
                    if (started == generation) cache.put(key, result)
                }
                result
            }
        }
    }

    fun firstFrame(data: ByteArray, maxPx: Int, limit: Int = Int.MAX_VALUE): Bitmap? {
        require(maxPx > 0)
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, options)
        if (options.outWidth !in 1..limit || options.outHeight !in 1..limit) return null
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        val longest = max(options.outWidth, options.outHeight)
        while (longest / options.inSampleSize > maxPx * 1.65f) options.inSampleSize *= 2
        val image = BitmapFactory.decodeByteArray(data, 0, data.size, options) ?: return null
        return oriented(image, maxPx, null)
    }

    fun decode(path: String, maxPx: Int): Bitmap? = decodeSampled(maxPx,
        { BitmapFactory.decodeFile(path, it) }, { ExifInterface(path) })

    fun decode(input: java.io.FileDescriptor, maxPx: Int): Bitmap? = decodeSampled(maxPx,
        { BitmapFactory.decodeFileDescriptor(input, null, it) }, { ExifInterface(input) })

    private inline fun decodeSampled(maxPx: Int, read: (BitmapFactory.Options) -> Bitmap?, metadata: () -> ExifInterface): Bitmap? {
        require(maxPx > 0)
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        read(options)
        if (options.outWidth <= 0 || options.outHeight <= 0) return null
        val longSide = max(options.outWidth, options.outHeight)
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (longSide / options.inSampleSize > maxPx * 1.65f ||
            options.outWidth.toLong() * options.outHeight / options.inSampleSize / options.inSampleSize > 12_000_000L) {
            options.inSampleSize *= 2
        }
        val bitmap = read(options) ?: return null
        return oriented(bitmap, maxPx, runCatching(metadata).getOrNull())
    }

    private fun oriented(bitmap: Bitmap, maxPx: Int, exif: ExifInterface?): Bitmap {
        val rotation = exif?.rotationDegrees ?: 0
        val flipped = exif?.isFlipped == true
        val scale = min(1f, maxPx.toFloat() / max(bitmap.width, bitmap.height))
        if (rotation == 0 && !flipped && scale == 1f) return bitmap
        val matrix = Matrix().apply {
            postScale(if (flipped) -scale else scale, scale)
            postRotate(rotation.toFloat())
        }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true).also {
            if (it !== bitmap) bitmap.recycle()
        }
    }
}
