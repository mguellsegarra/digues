package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class SharingTest {
    @Test fun shareCaptionAndFileOrder() {
        val files = listOf(MessageData(filename = "one"), MessageData(filename = "two"))
        assertEquals(listOf(files.first(), files.last().copy(text = "Note\nLink\nText")),
            shareMessages(" Note ", listOf(" Link", " ", "Text  "), files))
        assertEquals(listOf(MessageData(text = "hello")), shareMessages("", listOf("hello"), emptyList()))
        assertEquals(emptyList<MessageData>(), shareMessages("  ", emptyList(), emptyList()))
    }

    @Test fun oneShotInviteIsNotExtractedFromMixedPlainText() {
        val link = "https://i.digues.me/#ABCDEF"
        assertNotNull(DeepLink.sharedInvite(listOf(" $link ")))
        assertNull(DeepLink.sharedInvite(listOf(link, "hello")))
        assertNull(DeepLink.sharedInvite(listOf("mailto:test@example.org")))
        assertNull(DeepLink.sharedInvite(listOf("https://i.digues.me.example.org/#ABCDEF")))
        assertNull(DeepLink.sharedInvite(listOf("dcaccount:https://example.org/new")))
    }

    @Test fun forwardedSearchStillFiltersReadOnlyChats() = runBlocking {
        val client = FakeCoreClient { op, args ->
            assertEquals(2L, args[0].jsonPrimitive.long)
            when (op) {
                "get_chatlist_entries" -> {
                    assertEquals(10, args[1].jsonPrimitive.int)
                    assertEquals("days", args[2].jsonPrimitive.content)
                    arg(listOf(10, 11, 12, 13))
                }
                "get_chatlist_items_by_entries" -> buildJsonObject {
                    for (n in 10..13) put(n.toString(), buildJsonObject {
                        put("kind", "ChatListItem")
                        put("id", n)
                        put("name", "days")
                        put("color", "#123456")
                        put("isDeviceTalk", n == 11)
                        put("isContactRequest", n == 12)
                        put("chatType", if (n == 10) "InBroadcast" else "Group")
                    })
                }
                else -> error(op)
            }
        }
        assertEquals(listOf(13L), client.shareDestinations(2, " days ").map { it.id })
    }

    @Test fun retryResumesAtLastUnsentPartAndNeverCrossesProfiles() = runBlocking {
        val a = ChatKey(2, 14)
        val b = ChatKey(2, 15)
        val files = listOf(MessageData(filename = "a"), MessageData(filename = "b"))
        assertTrue(runCatching { ShareBatch(listOf(a, b.copy(accountId = 3)), files) }.isFailure)
        val batch = ShareBatch(listOf(a, a, b), files)
        val sent = mutableListOf<String>()
        var failOnce = true
        val client = FakeCoreClient { op, args ->
            val to = args[1].jsonPrimitive.long
            assertEquals(2L, args[0].jsonPrimitive.long)
            when (op) {
                "get_full_chat_by_id" -> wire.encodeToJsonElement(ChatInfo(to, "Test", "Single", "#001122", canSend = true))
                "send_msg" -> {
                    val filename = args[2].jsonObject["filename"]!!.jsonPrimitive.content
                    if (to == 15L && filename == "b" && failOnce) { failOnce = false; error("offline") }
                    sent += "$to/$filename"
                    arg(23)
                }
                else -> error(op)
            }
        }
        assertTrue(runCatching { batch.deliver(client) }.isFailure)
        assertEquals(1, batch.remaining)
        coroutineScope { launch { batch.deliver(client) }; launch { batch.deliver(client) } }
        assertEquals(listOf("14/a", "14/b", "15/a", "15/b"), sent)
        assertEquals(0, batch.remaining)
    }
}
