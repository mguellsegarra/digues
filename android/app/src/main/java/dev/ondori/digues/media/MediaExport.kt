package dev.ondori.digues.media

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.effect.Presentation
import androidx.media3.transformer.*
import dev.ondori.digues.*
import dev.ondori.digues.core.MessageData
import dev.ondori.digues.domain.UserOptions
import dev.ondori.digues.domain.VideoQuality
import dev.ondori.digues.domain.MediaSize
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.*

internal data class LibraryItem(
    val uri: Uri, val mime: String, val name: String, val modified: Long, val duration: Long = 0,
    val owned: String? = null
) {
    val video get() = mime.startsWith("video/")
    val type get() = when {
        video -> "Video"
        mime == "image/gif" -> "Gif"
        mime.startsWith("image/") -> "Image"
        mime.startsWith("audio/") -> "Audio"
        mime == "text/vcard" || mime == "text/x-vcard" -> "Vcard"
        else -> "File"
    }

    suspend fun copied(context: Context): PickedFile = if (owned != null) PickedFile(File(owned), name, mime)
        else context.copyFile(uri)

    companion object {
        fun privateFile(file: File, mime: String, filename: String = file.name): LibraryItem =
            LibraryItem(Uri.fromFile(file), mime, filename, System.currentTimeMillis(), owned = file.path)
    }
}

internal data class LibraryCursor(val date: Long, val id: Long)
internal data class LibraryPage(val items: List<LibraryItem>, val next: LibraryCursor?)

internal suspend fun Context.library(
    before: LibraryCursor? = null,
    pageSize: Int = 60,
    albumId: Long? = null,
): LibraryPage = withContext(Dispatchers.IO) {
    require(pageSize in 1..300)
    val rows = mutableListOf<LibraryItem>()
    val collection = MediaStore.Files.getContentUri("external")
    val fields = mutableListOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.MIME_TYPE,
        MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.DATE_MODIFIED, MediaStore.MediaColumns.DATE_ADDED)
    if (Build.VERSION.SDK_INT >= 29) fields += MediaStore.MediaColumns.DURATION
    val args = mutableListOf(MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE.toString(), MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO.toString())
    var query = MediaStore.Files.FileColumns.MEDIA_TYPE + " IN (?, ?)"
    if (albumId != null) {
        query += " AND ${MediaStore.Images.ImageColumns.BUCKET_ID} = ?"
        args += albumId.toString()
    }
    if (before != null) {
        query += " AND (date_added < ? OR (date_added = ? AND _id < ?))"
        args += listOf(before.date.toString(), before.date.toString(), before.id.toString())
    }
    val params = android.os.Bundle().apply {
        putString(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION, query)
        putStringArray(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args.toTypedArray())
        putString(android.content.ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "date_added DESC, _id DESC")
        putInt(android.content.ContentResolver.QUERY_ARG_LIMIT, pageSize + 1)
    }
    var next: LibraryCursor? = null
    requireNotNull(contentResolver.query(collection, fields.toTypedArray(), params, null)).use { cursor ->
        while (rows.size < pageSize && cursor.moveToNext()) {
            ensureActive()
            val mime = cursor.getString(1) ?: continue
            val uri = libraryUri(cursor.getLong(0), mime)
            rows += LibraryItem(uri, mime, cursor.getString(2).orEmpty(), cursor.getLong(3),
                if (fields.size > 5) cursor.getLong(5) else 0)
            if (rows.size == pageSize) {
                val last = LibraryCursor(cursor.getLong(4), cursor.getLong(0))
                if (cursor.moveToNext()) next = last
            }
        }
    }
    LibraryPage(rows, next)
}

internal fun Context.outgoing(account: Long, extension: String): File {
    val directory = File(cacheDir, "outgoing/$account")
    if (!directory.exists()) check(directory.mkdirs() || directory.isDirectory)
    return File(directory, "${UUID.randomUUID()}.$extension")
}

internal suspend fun Context.discardAttachment(account: Long, path: String?) = withContext(NonCancellable + Dispatchers.IO) {
    if (path == null) return@withContext
    val file = File(path)
    val root = cacheDir.canonicalFile
    val parent = file.canonicalFile.parentFile
    if (parent == File(root, "outgoing/$account") || parent == root &&
        (file.name.startsWith("picked-") || file.name.startsWith("inline-"))) file.delete()
}

internal suspend fun Context.avatarFile(account: Long, uri: Uri): File = withContext(Dispatchers.IO) {
    val target = outgoing(account, "jpg")
    val source = copyFile(uri, 32L shl 20).file
    try {
        val image = requireNotNull(MediaCache.decode(source.path, 1024))
        try { writeJpeg(image, target) } finally { image.recycle() }
        ensureActive()
        target
    } catch (e: Exception) {
        target.delete()
        throw e
    } finally { source.delete() }
}

internal suspend fun Context.prepareMedia(account: Long, item: LibraryItem, options: UserOptions, original: Boolean): MessageData =
    withContext(Dispatchers.IO) {
        val picked = item.copied(this@prepareMedia)
        val file = picked.file
        val name = safeName(item.name.ifBlank { picked.name })
        val type = if (original) "File" else if (item.type == "File" && picked.mime != item.mime)
            item.copy(mime = picked.mime).type else item.type
        var processed: File? = null
        try {
            val label = name.substringBeforeLast('.', name).ifBlank { "Digues" }
            val result = when {
                type == "Image" && (options.stripMetadata || picked.mime != "image/jpeg") -> {
                    val image = requireNotNull(MediaCache.decode(file.path, 4096))
                    val output = outgoing(account, "jpg")
                    processed = output
                    try { writeJpeg(image, output) } finally { image.recycle() }
                    MessageData(viewtype = "Image", filename = "$label.jpg", file = output.path)
                }
                type == "Video" && options.compression != "original" -> {
                    val output = outgoing(account, "mp4")
                    processed = output
                    val quality = VideoQuality.from(options.compression)
                    val dimensions = requireNotNull(MediaCache.describe(account, file.path, type)).size
                    transformVideo(file, output, quality.outputSize(dimensions), quality.rate(sourceRate(file)))
                    MessageData(viewtype = type, filename = "$label.mp4", file = output.path)
                }
                else -> MessageData(viewtype = type, filename = name, file = file.path)
            }
            ensureActive()
            if (processed != null && item.owned == null) file.delete()
            result
        } catch (e: Exception) {
            processed?.delete()
            if (item.owned == null) file.delete()
            throw e
        }
    }

internal fun writeJpeg(bitmap: Bitmap, file: File) {
    file.outputStream().buffered().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it)) }
}

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
private suspend fun Context.transformVideo(input: File, output: File, dimensions: MediaSize, bitrate: Int) = withContext(Dispatchers.Main.immediate) {
    suspendCancellableCoroutine<Unit> { continuation ->
        val scale = Presentation.createForWidthAndHeight(dimensions.width, dimensions.height,
            Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP)
        val media = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(input)))
            .setEffects(Effects(emptyList(), listOf(scale))).build()
        val encoder = DefaultEncoderFactory.Builder(applicationContext)
            .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(64_000).build())
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitrate).build()).build()
        val transformer = Transformer.Builder(applicationContext).setEncoderFactory(encoder)
            .setVideoMimeType(MimeTypes.VIDEO_H264).setAudioMimeType(MimeTypes.AUDIO_AAC)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) = continuation.resume(Unit)
                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) =
                    continuation.resumeWithException(exportException)
            }).build()
        continuation.invokeOnCancellation { Handler(Looper.getMainLooper()).post { transformer.cancel() } }
        transformer.start(media, output.path)
    }
}

private fun sourceRate(input: File): Int? {
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(input.path)
        for (index in 0 until extractor.trackCount) {
            val track = extractor.getTrackFormat(index)
            if (track.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true && track.containsKey(MediaFormat.KEY_BIT_RATE))
                return track.getInteger(MediaFormat.KEY_BIT_RATE)
        }
        return null
    } finally { extractor.release() }
}

internal suspend fun Context.makeCard(account: Long, contents: String) = withContext(Dispatchers.IO) {
    val file = outgoing(account, "vcf")
    file.writeText(contents)
    MessageData(viewtype = "Vcard", file = file.path, filename = "contact.vcf")
}
