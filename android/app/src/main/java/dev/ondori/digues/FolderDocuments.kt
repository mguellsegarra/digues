package dev.ondori.digues

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import dev.ondori.digues.domain.*

internal class FolderDocuments(private val resolver: ContentResolver, private val tree: Uri) : FolderDirectory {
    private val parent = DocumentsContract.getTreeDocumentId(tree)
    private fun document(id: String) = DocumentsContract.buildDocumentUriUsingTree(tree, id)
    val children: Uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parent)

    init {
        require(tree.scheme == ContentResolver.SCHEME_CONTENT && tree.authority != null)
    }

    override fun find(name: String): String? {
        val fields = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
        val rows = checkNotNull(resolver.query(children, fields, null, null, null))
        return rows.use {
            check(!it.extras.getBoolean(DocumentsContract.EXTRA_LOADING))
            check(!it.extras.containsKey(DocumentsContract.EXTRA_ERROR))
            val id = it.getColumnIndexOrThrow(Document.COLUMN_DOCUMENT_ID)
            val title = it.getColumnIndexOrThrow(Document.COLUMN_DISPLAY_NAME)
            val mime = it.getColumnIndexOrThrow(Document.COLUMN_MIME_TYPE)
            var result: String? = null
            while (it.moveToNext()) {
                if (checkNotNull(it.getString(title)) == name) {
                    check(result == null && it.getString(mime) != Document.MIME_TYPE_DIR)
                    result = checkNotNull(it.getString(id))
                    check(result != parent)
                }
            }
            result
        }
    }

    override fun read(id: String) = checkNotNull(resolver.openInputStream(document(id))).use { it.bounded(folderFileLimit) }

    override fun create(name: String): String {
        check(find(name) == null)
        val created = checkNotNull(DocumentsContract.createDocument(resolver, document(parent), "application/json", name))
        return DocumentsContract.getDocumentId(created).also { check(it != parent) }
    }

    override fun write(id: String, data: ByteArray) {
        checkNotNull(resolver.openOutputStream(document(id), "wt")).use { it.write(data) }
    }

    override fun rename(id: String, name: String): String {
        val renamed = checkNotNull(DocumentsContract.renameDocument(resolver, document(id), name))
        return DocumentsContract.getDocumentId(renamed).also { check(it != parent) }
    }

    override fun delete(id: String) {
        check(DocumentsContract.deleteDocument(resolver, document(id)))
    }
}
