package dev.ondori.digues.media

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import dev.ondori.digues.domain.StickerDocument
import dev.ondori.digues.domain.stickerTree
import kotlinx.coroutines.*

internal data class StickerInput(val name: String, val uri: Uri)

internal suspend fun ContentResolver.stickerFolder(uri: Uri): List<StickerInput> = withContext(Dispatchers.IO) {
    require(uri.scheme == ContentResolver.SCHEME_CONTENT && !uri.authority.isNullOrBlank() && DocumentsContract.isTreeUri(uri))
    val fields = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
    val entries = stickerTree(DocumentsContract.getTreeDocumentId(uri)) { parent, visit ->
        ensureActive()
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(uri, parent)
        checkNotNull(query(children, fields, null, null, null)).use { cursor ->
            check(!cursor.extras.getBoolean(DocumentsContract.EXTRA_LOADING))
            check(!cursor.extras.containsKey(DocumentsContract.EXTRA_ERROR))
            val id = cursor.getColumnIndexOrThrow(Document.COLUMN_DOCUMENT_ID)
            val title = cursor.getColumnIndexOrThrow(Document.COLUMN_DISPLAY_NAME)
            val type = cursor.getColumnIndexOrThrow(Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                ensureActive()
                val name = cursor.getString(title) ?: continue
                visit(StickerDocument(checkNotNull(cursor.getString(id)), name, cursor.getString(type) == Document.MIME_TYPE_DIR))
            }
        }
    }
    entries.map { StickerInput(it.name, DocumentsContract.buildDocumentUriUsingTree(uri, it.id)) }
}

internal suspend fun ContentResolver.stickerFiles(uris: List<Uri>) = withContext(Dispatchers.IO) {
    require(uris.size in 1..8192)
    val column = OpenableColumns.DISPLAY_NAME
    uris.distinct().map { uri ->
        ensureActive()
        check(uri.scheme == ContentResolver.SCHEME_CONTENT && !uri.authority.isNullOrBlank())
        val name = checkNotNull(query(uri, arrayOf(column), null, null, null)).use { cursor ->
            check(cursor.moveToFirst())
            checkNotNull(cursor.getString(cursor.getColumnIndexOrThrow(column)))
        }
        StickerInput(name, uri)
    }
}
