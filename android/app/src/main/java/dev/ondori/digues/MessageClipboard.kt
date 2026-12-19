package dev.ondori.digues

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import dev.ondori.digues.core.ChatMessage
import java.util.UUID

// Keep the Markdown inside this profile. Other apps can read the system clipboard's plain text.
internal class MessageClipboard(private val context: Context) {
    private data class Source(val account: Long, val token: String, val text: String, val markup: String)
    private var copied: Source? = null
    private val marker = "dev.ondori.digues.markup"

    fun clear() { copied = null }

    fun copy(account: Long, text: String, markup: String) {
        clear()
        val clip = ClipData.newPlainText(null, text)
        val entry = if (markup == text) null else Source(account, UUID.randomUUID().toString(), text, markup)
        if (entry != null) {
            clip.description.extras = PersistableBundle().apply { putString(marker, entry.token) }
        }
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
        copied = entry
    }

    fun markup(account: Long, clip: ClipData): String? {
        val entry = copied ?: return null
        if (entry.account != account || clip.itemCount != 1 || clip.getItemAt(0).text?.toString() != entry.text ||
            clip.description.extras?.getString(marker) != entry.token) return null
        return entry.markup
    }
}

internal fun ChatController.copyMessages(messages: List<ChatMessage>) {
    if (store.accountId != account || messages.isEmpty()) return
    val current = bodies
    store.action {
        val pair = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            val text = messages.joinToString("\n\n") { (current[it.id]?.formatted?.plain() ?: it.text).ifEmpty { it.fileName.orEmpty() } }
            val source = messages.joinToString("\n\n") { (current[it.id]?.displayed ?: it.text).ifEmpty { it.fileName.orEmpty() } }
            text to source
        }
        if (store.accountId == account) store.copiedMessages.copy(account, pair.first, pair.second)
    }
}
