package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.io.IOException
import kotlinx.coroutines.*
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*

class DraftsTest {
    private val key = ChatKey(7, 42)
    @get:org.junit.Rule val directory = org.junit.rules.TemporaryFolder()
    private val files = DraftFiles { directory.root }

    @Test fun failedReadStaysUnknownAndDoesNotDeleteAnything() = runTest {
        val calls = mutableListOf<String>()
        val drafts = Drafts(FakeCoreClient { name, _ ->
            calls += name
            throw IOException("offline")
        }, key, files)
        assertTrue(runCatching { drafts.load() }.exceptionOrNull() is IOException)
        drafts.save(Draft("", null))
        assertEquals(listOf("get_draft"), calls)
    }

    @Test fun writesWaitForTheEarlierReadAndChangesAreNotDuplicated() = runTest {
        val reading = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        val calls = mutableListOf<Pair<String, JsonArray>>()
        val drafts = Drafts(FakeCoreClient { name, args ->
            calls += name to args
            if (name == "get_draft") {
                reading.complete(Unit)
                resume.await()
            }
            JsonNull
        }, key, files)
        val read = async { drafts.load() }
        reading.await()
        val save = launch(start = CoroutineStart.UNDISPATCHED) { drafts.save(Draft("  Hola! ", 103)) }
        assertFalse(save.isCompleted)
        resume.complete(Unit)
        assertNull(read.await())
        save.join()
        drafts.save(Draft("Hola!", 103))
        drafts.save(Draft("", null))
        drafts.save(Draft("", null))
        assertEquals(listOf("get_draft", "misc_set_draft", "remove_draft"), calls.map { it.first })
        assertEquals("[7,42,\"Hola!\",null,null,103,null]", calls[1].second.toString())
        assertEquals("[7,42]", calls.last().second.toString())
    }

    @Test fun failedSaveLeavesTheSameDraftRetryable() = runTest {
        var attempts = 0
        val drafts = Drafts(FakeCoreClient { name, _ ->
            if (name == "misc_set_draft" && ++attempts == 1) throw IOException("write failed")
            JsonNull
        }, key, files)
        drafts.load()
        val draft = Draft("Hola", null)
        assertTrue(runCatching { drafts.save(draft) }.isFailure)
        drafts.save(draft)
        drafts.save(draft)
        assertEquals(2, attempts)
    }

    private val saved = ChatMessage(150, 42, 1, "Hola", 19, 110, 110, 110, ContactInfo(1, "Ada", "", ""), "Text",
        quote = MessageQuote("WithMessage", "Bon dia", 45))

    private class Recovering(var source: ChatMessage) {
        var readable = false
        var item = source.id
        var kind = "Text"
        var afterSummary: Long? = null
        var failWrite = false
        val writes = mutableListOf<JsonArray>()
        val client = FakeCoreClient { name, args ->
            when (name) {
                "get_draft" -> if (!readable) throw CoreError(-32000, "missing sender") else
                    wire.encodeToJsonElement(ChatMessage.serializer(), source)
                "get_chatlist_items_by_entries" -> {
                    assertEquals("[7,[42]]", args.toString())
                    val entry = ChatListItem(42, "Núria", "#008800", "Single", summaryStatus = 19,
                        lastMessageId = item, lastMessageType = kind)
                    val value = wire.encodeToJsonElement(ChatListItem.serializer(), entry).jsonObject
                    JsonObject(mapOf("42" to JsonObject(value + ("kind" to JsonPrimitive("ChatListItem")))))
                }
                "get_message_summary_text" -> {
                    assertEquals("[7,$item,false,false,0]", args.toString())
                    afterSummary?.let { item = it }
                    JsonPrimitive(source.text)
                }
                "misc_set_draft", "remove_draft" -> {
                    if (failWrite) throw CoreError(-32000, "storage")
                    writes += args
                    JsonNull
                }
                else -> error(name)
            }
        }
    }

    @Test fun anUnreadableQuotedDraftKeepsEditsPrivateUntilTheQuoteCanBeRestored() = runTest {
        val state = Recovering(saved)
        fun editor() = Drafts(state.client, key, files)
        val a = editor()
        assertEquals(Draft("Hola", null), a.load())
        a.save(Draft("  Hola, què tal? ", null))
        assertTrue(state.writes.isEmpty())
        val pending = files.path(key)
        assertTrue(pending.isFile)
        assertFalse(files.path(ChatKey(70, 42)).exists())
        assertFalse(files.path(ChatKey(7, 420)).exists())
        assertEquals(Draft("Hola, què tal?", null), editor().load())
        state.readable = true
        state.failWrite = true
        assertEquals(Draft("Hola, què tal?", 45L), editor().load())
        assertTrue(pending.isFile)
        state.failWrite = false
        assertEquals(Draft("Hola, què tal?", 45L), editor().load())
        assertEquals("[7,42,\"Hola, què tal?\",null,null,45,null]", state.writes.single().toString())
        assertFalse(pending.exists())
    }

    @Test fun anotherDraftWithTheSameIdButDifferentTextNeverGetsAnOldEdit() = runTest {
        val state = Recovering(saved)
        val drafts = Drafts(state.client, key, files)
        drafts.load()
        drafts.save(Draft("Oficina", null))
        state.source = saved.copy(text = "Tren")
        assertTrue(runCatching { drafts.save(Draft("Oficina 2", null)) }.exceptionOrNull() is dev.ondori.digues.UserError)
        assertTrue(state.writes.isEmpty())
        state.readable = true
        assertEquals(Draft("Tren", 45L), Drafts(state.client, key, files).load())
        assertFalse(files.path(key).exists())
        assertTrue(state.writes.isEmpty())
    }

    @Test fun onlyAStableTextSummaryIsAllowedToReplaceAFailedRead() = runTest {
        for (state in listOf(Recovering(saved).also { it.kind = "File" }, Recovering(saved).also { it.afterSummary = 151L },
            Recovering(saved.copy(text = "")))) {
            val drafts = Drafts(state.client, key, files)
            assertTrue(runCatching { drafts.load() }.exceptionOrNull() is CoreError)
            drafts.save(Draft("", null))
            drafts.save(Draft("No", null))
            assertTrue(state.writes.isEmpty())
            assertFalse(files.path(key).exists())
        }
    }

    @Test fun aFileDraftKeepsItsFileAndQuoteWhenOnlyTheCaptionChanges() = runTest {
        val state = Recovering(saved.copy(viewType = "File", file = "/docs/a", fileName = "horari.pdf"))
        state.readable = true
        val drafts = Drafts(state.client, key, files)
        val original = requireNotNull(drafts.load())
        assertEquals("horari.pdf", original.attachment?.filename)
        drafts.save(original.copy(text = "Horari de demà"))
        assertEquals("[7,42,\"Horari de demà\",\"/docs/a\",\"horari.pdf\",45,\"File\"]", state.writes.single().toString())
        drafts.save(Draft("", null))
        assertEquals("[7,42]", state.writes.last().toString())
    }

    @Test fun aSecondControllerWaitsForAnInFlightSaveBeforeLoading() = runTest {
        val saving = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        val methods = mutableListOf<String>()
        val client = FakeCoreClient { method, _ ->
            methods += method
            if (method == "misc_set_draft") {
                saving.complete(Unit)
                resume.await()
            }
            JsonNull
        }
        val original = Drafts(client, key, files)
        original.load()
        val writing = launch { original.save(Draft("Ahir", null)) }
        saving.await()
        val reopening = async(start = CoroutineStart.UNDISPATCHED) { Drafts(client, key, files).load() }
        assertFalse(reopening.isCompleted)
        resume.complete(Unit)
        writing.join()
        assertNull(reopening.await())
        assertEquals(listOf("get_draft", "misc_set_draft", "get_draft"), methods)
    }
}
