package dev.ondori.digues.domain

import dev.ondori.digues.R
import dev.ondori.digues.UserError
import dev.ondori.digues.core.*
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption.*
import java.security.MessageDigest
import java.util.Base64
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

internal data class Draft(val text: String, val reply: Long?, val attachment: MessageData? = null)

@Serializable
private data class DraftSource(val id: Long, val digest: String)

@Serializable
private data class PendingDraft(val source: DraftSource, val text: String)

// A newly opened conversation waits for a preceding editor to finish its save, including across profile switches.
internal class DraftFiles(private val base: () -> File) {
    internal val lock = Mutex()
    fun path(key: ChatKey) = File(base(), "drafts/${key.accountId}/${key.chatId}.json")
}

internal class Drafts(private val client: CoreClient, private val key: ChatKey, private val files: DraftFiles) {
    private var persisted: Draft? = null
    private var recovered: DraftSource? = null

    private class Read(val id: Long?, val value: Draft?, val incomplete: Boolean = false) {
        fun source(): DraftSource? {
            if (value == null || value.attachment != null || id == null) return null
            val bytes = MessageDigest.getInstance("SHA-256").digest(value.text.trim().toByteArray())
            return DraftSource(id, Base64.getEncoder().encodeToString(bytes))
        }
    }

    private suspend fun textDraftId(): Long? {
        val chat = client.getChatlistItemsByEntries(key.accountId, listOf(key.chatId))[key.chatId]
        val entry = (chat as? ChatListEntry.Chat)?.item ?: return null
        return entry.lastMessageId?.takeIf {
            entry.id == key.chatId && entry.summaryStatus == 19 && entry.lastMessageType == "Text"
        }
    }

    private suspend fun read(): Read {
        val message = try {
            client.getDraft(key)
        } catch (e: Exception) {
            if (e !is CoreError && e !is SerializationException) throw e
            // A missing sender can prevent serialization while the original text is still readable.
            val id = textDraftId() ?: throw e
            val text = client.rpc<String>("get_message_summary_text", key.accountId, id, false, false, 0)
            if (text.isEmpty() || textDraftId() != id) throw e
            return Read(id, Draft(text, null), incomplete = true)
        } ?: return Read(null, null)
        check(message.chatId == key.chatId)
        val file = message.file?.takeIf(String::isNotBlank)?.let {
            MessageData(file = it, filename = message.fileName, viewtype = message.viewType)
        }
        return Read(message.id, Draft(message.text, message.quote?.messageId, file))
    }

    private fun pending(source: DraftSource?): String? {
        val file = files.path(key)
        if (Files.notExists(file.toPath())) return null
        val edit = wire.decodeFromString<PendingDraft>(file.readText())
        if (source == edit.source) return edit.text
        Files.deleteIfExists(file.toPath())
        return null
    }

    private fun keep(source: DraftSource, text: String) {
        val path = files.path(key).toPath()
        val parent = Files.createDirectories(path.parent)
        val temporary = Files.createTempFile(parent, "edit", null)
        try {
            Files.write(temporary, wire.encodeToString(PendingDraft(source, text)).toByteArray())
            Files.move(temporary, path, ATOMIC_MOVE, REPLACE_EXISTING)
        } finally { Files.deleteIfExists(temporary) }
    }

    suspend fun load(): Draft? = files.lock.withLock {
        persisted = null
        recovered = null
        withContext(Dispatchers.IO) {
            val current = read()
            val source = current.source()
            val edited = pending(source)
            var draft = current.value
            if (current.incomplete) recovered = source
            if (draft != null && edited != null) {
                draft = draft.copy(text = edited)
                if (!current.incomplete) {
                    try {
                        client.setDraft(key, edited, draft.reply)
                        Files.deleteIfExists(files.path(key).toPath())
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        // The original still owns the quote and the private copy still holds the edit.
                        recovered = source
                    }
                }
            }
            persisted = draft ?: Draft("", null)
            draft
        }
    }

    suspend fun save(draft: Draft) = files.lock.withLock {
        var value = draft.copy(text = draft.text.trim())
        if (persisted == null || persisted == value) return@withLock
        withContext(Dispatchers.IO) {
            val source = recovered
            val empty = value.text.isEmpty() && value.reply == null && value.attachment == null
            if (source != null) {
                val current = read()
                if (current.source() != source) throw UserError(R.string.d_the_saved_draft_changed_while_you_were_editing)
                if (!empty && value.reply == null && value.attachment == null) {
                    if (current.incomplete) {
                        keep(source, value.text)
                        persisted = value
                        return@withContext
                    }
                    value = value.copy(reply = current.value?.reply)
                }
            }
            if (empty) client.command("remove_draft", key.accountId, key.chatId)
            else client.setDraft(key, value.text, value.reply, value.attachment)
            persisted = value
            recovered = null
            if (source != null) Files.deleteIfExists(files.path(key).toPath())
        }
    }
}
