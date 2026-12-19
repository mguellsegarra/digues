package dev.ondori.digues.media

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import dev.ondori.digues.*
import dev.ondori.digues.core.ChatMessage
import dev.ondori.digues.domain.TextBody
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*

internal val ChatMessage.visual get() = viewType == "Image" || viewType == "Video" || viewType == "Gif" || viewType == "Sticker"
internal data class Gallery(val items: List<GalleryItem>, val index: Int)
internal data class GalleryItem(val message: ChatMessage, val file: MediaFile, val caption: TextBody? = null) {
    val name get() = safeName(message.fileName ?: File(file.path).name)
    val mime get() = message.fileMime?.takeIf { it.isNotBlank() }
        ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(File(name).extension.lowercase()) ?: "application/octet-stream"
}

internal fun safeName(value: String): String = value.substringAfterLast('/').substringAfterLast('\\')
    .filterNot { it.isISOControl() || it in '\u202A'..'\u202E' || it in '\u2066'..'\u2069' }
    .trim().trimStart('.').takeLast(120).ifBlank { "Digues" }

internal suspend fun Context.saveFile(source: File, target: Uri) = withContext(Dispatchers.IO) {
    source.inputStream().use { input ->
        requireNotNull(contentResolver.openOutputStream(target, "wt")).use { output -> input.copyTo(output) }
    }
}

internal suspend fun AppStore.offerFile(item: GalleryItem, open: Boolean = false) =
    offerFile(item.file.account, File(item.file.path), item.name, item.mime, open)

internal suspend fun AppStore.offerFile(account: Long, source: File, name: String, mime: String, open: Boolean = false) {
    val label = safeName(name)
    val uris = app.shareCopies(account, listOf(source to label))
    if (accountId != account || changing) return
    launchFileIntent(fileIntent(uris, mime, label, open))
}

internal suspend fun Context.shareCopies(account: Long, files: List<Pair<File, String>>) = withContext(Dispatchers.IO) {
    require(files.isNotEmpty())
    val folder = File(cacheDir, "shared/$account/${UUID.randomUUID()}")
    check(folder.mkdirs())
    var complete = false
    try {
        files.mapTo(ArrayList<Uri>(files.size)) { (source, name) ->
            ensureActive()
            val dest = File(folder, name)
            require(dest.parentFile == folder && name !in listOf("", ".", ".."))
            source.copyTo(dest)
            FileProvider.getUriForFile(this@shareCopies, "$packageName.shared", dest)
        }.also { complete = true }
    } finally {
        if (!complete) folder.deleteRecursively()
    }
}

internal fun fileIntent(uris: ArrayList<Uri>, mime: String, label: String, open: Boolean = false): Intent {
    val first = uris.first()
    val intent = when {
        open -> Intent(Intent.ACTION_VIEW).setDataAndType(first, mime)
        uris.size == 1 -> Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, first)
        else -> Intent(Intent.ACTION_SEND_MULTIPLE).setType(mime).putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
    }
    intent.clipData = ClipData.newRawUri(label, first).apply {
        for (i in 1 until uris.size) addItem(ClipData.Item(uris[i]))
    }
    return intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
}

internal fun AppStore.launchFileIntent(intent: Intent) {
    val chooser = if (intent.action == Intent.ACTION_VIEW) intent else Intent.createChooser(intent, null)
    app.startActivity(chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}
