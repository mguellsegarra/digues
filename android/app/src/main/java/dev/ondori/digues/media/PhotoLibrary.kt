package dev.ondori.digues.media

import android.content.ContentUris
import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.provider.MediaStore
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.*
import java.text.Collator

internal data class LibraryAlbum(val id: Long?, val title: String, val count: Int, val cover: LibraryItem?)

internal fun libraryUri(row: Long, mime: String): Uri {
    val table = if (mime.startsWith("video/")) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
    return ContentUris.withAppendedId(table, row)
}

internal suspend fun Context.galleryAlbums(): List<LibraryAlbum> = withContext(Dispatchers.IO) {
    class Bucket(val name: String, var count: Int = 0, var cover: LibraryItem? = null)
    val buckets = mutableMapOf<Long, Bucket>()
    var recent: LibraryItem? = null
    val fields = arrayOf(MediaStore.Images.ImageColumns.BUCKET_ID, MediaStore.Images.ImageColumns.BUCKET_DISPLAY_NAME,
        MediaStore.MediaColumns._ID, MediaStore.MediaColumns.MIME_TYPE, MediaStore.MediaColumns.DATE_MODIFIED)
    val types = arrayOf(MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE.toString(), MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO.toString())
    val collection = MediaStore.Files.getContentUri("external")
    val condition = MediaStore.Files.FileColumns.MEDIA_TYPE + " IN (?, ?)"
    val order = "date_added DESC, _id DESC"
    val total = requireNotNull(contentResolver.query(collection, fields, condition, types, order)).use { cursor ->
        while (cursor.moveToNext()) {
            ensureActive()
            val bucket = if (cursor.isNull(0)) null else {
                val id = cursor.getLong(0)
                buckets[id] ?: cursor.getString(1)?.takeUnless(String::isBlank)?.let { Bucket(it).also { b -> buckets[id] = b } }
            }
            if (bucket != null) bucket.count++
            if (recent == null || bucket != null && bucket.cover == null) {
                val mime = cursor.getString(3) ?: continue
                val item = LibraryItem(libraryUri(cursor.getLong(2), mime), mime, "", cursor.getLong(4))
                if (recent == null) recent = item
                if (bucket != null) bucket.cover = item
            }
        }
        cursor.count
    }
    val collator = Collator.getInstance()
    listOf(LibraryAlbum(null, "", total, recent)) + buckets.map { (id, bucket) ->
        LibraryAlbum(id, bucket.name, bucket.count, bucket.cover)
    }.sortedWith(compareBy(collator) { it.title })
}

internal fun Context.galleryChanges(): Flow<Unit> = callbackFlow {
    val observer = object : ContentObserver(null) {
        override fun onChange(selfChange: Boolean, uri: Uri?) {
            trySend(Unit)
        }
    }
    val collections = listOf(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, MediaStore.Video.Media.EXTERNAL_CONTENT_URI)
    try {
        collections.forEach { contentResolver.registerContentObserver(it, true, observer) }
        awaitClose()
    } finally { contentResolver.unregisterContentObserver(observer) }
}.conflate().flowOn(Dispatchers.IO)

internal suspend fun Context.missingGalleryItems(photos: List<LibraryItem>): Set<Uri> = withContext(Dispatchers.IO) {
    val missing = mutableSetOf<Uri>()
    val fields = arrayOf(MediaStore.MediaColumns._ID)
    for (item in photos) {
        ensureActive()
        if (item.owned != null) continue
        val gone = try {
            contentResolver.query(item.uri, fields, null, null, null)?.use { !it.moveToFirst() }
        } catch (_: SecurityException) {
            true
        }
        if (gone == true) missing.add(item.uri)
    }
    missing
}
