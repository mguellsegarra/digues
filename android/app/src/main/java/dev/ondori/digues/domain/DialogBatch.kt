package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

internal enum class DialogOperation { Read, ReadAll, Pin, Unpin, Mute, Unmute, Archive, Unarchive, Delete }

internal data class DialogBatch(
    val accountId: Long,
    val operation: DialogOperation,
    val chats: Set<ChatKey>
) {
    init {
        require(chats.all { it.accountId == accountId })
        require((operation == DialogOperation.ReadAll) == chats.isEmpty())
    }

    companion object {
        fun readAll(accountId: Long, page: FolderPage, archived: Boolean): DialogBatch? =
            if (page.folder == null && !archived) DialogBatch(accountId, DialogOperation.ReadAll, emptySet())
            else forRows(accountId, DialogOperation.Read, page.rows)

        fun forRows(accountId: Long, operation: DialogOperation, rows: List<ChatListItem>): DialogBatch? {
            val targets = rows.asSequence().filter {
                when (operation) {
                    DialogOperation.Read -> it.freshMessageCounter > 0
                    DialogOperation.Pin -> !it.isPinned
                    DialogOperation.Unpin -> it.isPinned
                    DialogOperation.Mute -> !it.isMuted
                    DialogOperation.Unmute -> it.isMuted
                    DialogOperation.Archive -> !it.isArchived
                    DialogOperation.Unarchive -> it.isArchived
                    DialogOperation.Delete -> true
                    DialogOperation.ReadAll -> error("Use readAll for an account")
                }
            }.mapTo(linkedSetOf()) { ChatKey(accountId, it.id) }
            return if (targets.isEmpty()) null else DialogBatch(accountId, operation, targets)
        }
    }
}

internal data class BatchFailure<K>(val remaining: Set<K>, val error: Exception)

internal suspend fun <K> runInOrder(keys: Set<K>, apply: suspend (K) -> Unit): BatchFailure<K>? {
    val failed = linkedSetOf<K>()
    var first: Exception? = null
    for (key in keys) {
        currentCoroutineContext().ensureActive()
        try {
            apply(key)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            first = first ?: e
            failed += key
        }
    }
    return first?.let { BatchFailure(failed, it) }
}

internal suspend fun CoreClient.perform(batch: DialogBatch): BatchFailure<ChatKey>? {
    val operation = batch.operation
    if (operation == DialogOperation.ReadAll) {
        command("marknoticed_all_chats", batch.accountId)
        return null
    }
    return runInOrder(batch.chats) { chat ->
        val (account, id) = chat
        when (operation) {
            DialogOperation.Read -> marknoticedChat(chat)
            DialogOperation.Pin -> command("set_chat_visibility", account, id, "Pinned")
            DialogOperation.Unpin, DialogOperation.Unarchive -> command("set_chat_visibility", account, id, "Normal")
            DialogOperation.Archive -> command("set_chat_visibility", account, id, "Archived")
            DialogOperation.Mute -> mute(chat, null)
            DialogOperation.Unmute -> mute(chat, 0)
            DialogOperation.Delete -> command("delete_chat", account, id)
            DialogOperation.ReadAll -> error("Account-wide operation has no chat targets")
        }
    }
}
