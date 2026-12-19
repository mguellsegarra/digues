package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.io.IOException
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class DialogBatchTest {
    private val rows = (21L..24L).map {
        ChatListItem(it, it.toString(), "#902647", "Group", freshMessageCounter = if (it == 21L) 0 else 1,
            isMuted = it == 23L, isArchived = it == 24L)
    }

    @Test fun onlyAllChatsMayReadTheEntireAccount() = runBlocking {
        val calls = mutableListOf<String>()
        val client = FakeCoreClient { name, args -> calls += name + args; JsonNull }
        client.perform(requireNotNull(DialogBatch.readAll(8, FolderPage(null, rows), false)))
        client.perform(requireNotNull(DialogBatch.readAll(8, FolderPage(null, rows.takeLast(1)), true)))
        client.perform(requireNotNull(DialogBatch.readAll(8, FolderPage(Folder("Girona"), rows.take(2)), false)))
        assertEquals(listOf("marknoticed_all_chats[8]", "marknoticed_chat[8,24]", "marknoticed_chat[8,22]"), calls)
        assertNull(DialogBatch.readAll(8, FolderPage(Folder("Girona"), listOf(rows.first())), false))
    }

    @Test fun ignoresDuplicatesAndPreservesAnExistingMuteDeadline() {
        val operation = DialogOperation.Mute
        val batch = requireNotNull(DialogBatch.forRows(8, operation, rows + rows))
        assertEquals(listOf(21L, 22L, 24L), batch.chats.map { it.chatId })
        assertThrows(IllegalArgumentException::class.java) {
            batch.copy(chats = batch.chats + ChatKey(7, 21))
        }
        assertThrows(IllegalArgumentException::class.java) {
            batch.copy(operation = DialogOperation.ReadAll)
        }
    }

    @Test fun midBatchFailuresKeepOnlyFailedChatsAndDoNotReplayDeletes() = runBlocking {
        val calls = mutableListOf<String>()
        val problem = IOException()
        val client = FakeCoreClient { name, args ->
            calls += name + args
            if (calls.size in setOf(2, 4)) throw problem
            JsonNull
        }
        val batch = requireNotNull(DialogBatch.forRows(8, DialogOperation.Delete, rows))
        val retry = requireNotNull(client.perform(batch))
        assertSame(problem, retry.error)
        assertEquals(setOf(ChatKey(8, 22), ChatKey(8, 24)), retry.remaining)
        assertNull(client.perform(batch.copy(chats = retry.remaining)))
        assertEquals(listOf(21, 22, 23, 24, 22, 24).map { "delete_chat[8,$it]" }, calls)
    }

    @Test fun cancellationStopsTheRestImmediately() {
        var count = 0
        val client = FakeCoreClient { _, _ ->
            if (++count == 2) throw CancellationException()
            JsonNull
        }
        assertThrows(CancellationException::class.java) {
            runBlocking { client.perform(requireNotNull(DialogBatch.forRows(8, DialogOperation.Pin, rows))) }
        }
        assertEquals(2, count)
    }
}
