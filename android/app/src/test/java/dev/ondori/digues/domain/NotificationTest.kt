package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class NotificationTest {
    private val route = MessageRoute(ChatKey(4, 17), 25)
    private val chat = ChatInfo(17, "Test", "Group", "#101010", canSend = true)
    private val sender = ContactInfo(13, "Test", "test@example.org", "#101010")
    private val message = ChatMessage(25, 17, 13, "reply", 10, 5, 5, 5, sender, "Text",
        quote = MessageQuote("message", "old", messageId = 20))

    @Test fun destinationsAreScopedAndRejectExternalOrInvalidIds() {
        assertEquals(route, MessageRoute.parse(route.uri))
        assertNotEquals(route.uri, route.copy(chat = ChatKey(1, 17)).uri)
        assertNotEquals(route.tag, route.copy(chat = ChatKey(1, 17)).tag)
        for (invalid in listOf("https://message/4/17/25", route.uri + "?from=3", "digues-private://message/0/17/25",
            "digues-private://message/4/4294967296/25", "digues-private://message/4/2/25", "digues-private://message/4/17/0")) {
            assertNull(MessageRoute.parse(invalid))
        }
    }

    @Test fun oldNotificationOnlyMarksThroughItsOwnPosition() = runBlocking {
        val marked = mutableListOf<Long>()
        val client = FakeCoreClient { op, args ->
            assertEquals(4L, args[0].jsonPrimitive.long)
            when (op) {
                "get_message_ids" -> arg(listOf(95, 98, 25, 22, 27))
                "get_fresh_msgs" -> arg(listOf(98, 25, 22, 27, 2048))
                "markseen_msgs" -> { marked.addAll(args[1].jsonArray.map { it.jsonPrimitive.long }); JsonNull }
                else -> error(op)
            }
        }
        client.markThrough(route)
        client.markThrough(route.copy(messageId = 128))
        assertEquals(listOf(98L, 25L), marked)
    }

    @Test fun mutedGroupRequiresDirectReplyAndOptIn() = runBlocking {
        var flag = "0"
        var source = message.copy(id = 20, fromId = 1)
        val client = FakeCoreClient { op, args ->
            assertEquals(4L, args[0].jsonPrimitive.long)
            when (op) {
                "get_config" -> arg(flag)
                "get_message" -> wire.encodeToJsonElement(source)
                else -> error(op)
            }
        }
        val muted = chat.copy(isMuted = true)
        assertTrue(client.shouldNotify(route, muted, message))
        assertFalse(client.shouldNotify(route, muted, message.copy(quote = null)))
        assertFalse(client.shouldNotify(route, muted, message.copy(chatId = 18)))
        assertFalse(client.shouldNotify(route, muted.copy(chatType = "Single"), message))
        flag = "1"
        assertFalse(client.shouldNotify(route, muted, message))
        flag = "0"
        source = source.copy(chatId = 19)
        assertFalse(client.shouldNotify(route, muted, message))
    }

    @Test fun directReplyRechecksDestinationBeforeSending() = runBlocking {
        var target = chat
        var source = message
        var sent = 0
        val client = FakeCoreClient { op, args ->
            assertEquals(4L, args[0].jsonPrimitive.long)
            when (op) {
                "get_full_chat_by_id" -> wire.encodeToJsonElement(target)
                "get_message" -> wire.encodeToJsonElement(source)
                "send_msg" -> {
                    assertEquals(17L, args[1].jsonPrimitive.long)
                    assertEquals("hello", args[2].jsonObject["text"]?.jsonPrimitive?.content)
                    sent++
                    arg(100)
                }
                else -> error(op)
            }
        }
        assertEquals(100L, client.sendReply(route, "  hello "))
        for (invalid in listOf(chat.copy(canSend = false), chat.copy(isContactRequest = true),
            chat.copy(isDeviceChat = true), chat.copy(chatType = "InBroadcast"), chat.copy(id = 18))) {
            target = invalid
            assertTrue(runCatching { client.sendReply(route, "hello") }.isFailure)
        }
        target = chat
        source = source.copy(chatId = 18)
        assertTrue(runCatching { client.sendReply(route, "hello") }.isFailure)
        assertEquals(1, sent)
    }

    @Test fun queuedReplyChecksAllAccountsWithoutResending() = runBlocking {
        var requests = 0
        val client = FakeCoreClient { op, args ->
            assertEquals("is_sending_finished", op)
            assertTrue(args.isEmpty())
            requests++
            JsonPrimitive(true)
        }
        awaitBackgroundDelivery({ true }, client::isSendingFinished)
        assertEquals(1, requests)
    }

    @Test fun failedQueueReadDoesNotReportDeliveryAndReturningToForegroundStopsWaiting() =
        kotlinx.coroutines.test.runTest {
            var reads = 0
            awaitBackgroundDelivery({ reads < 2 }) { reads++; if (reads == 1) null else false }
            assertEquals(2, reads)
            awaitBackgroundDelivery({ false }) { error("Offline or already visible") }
        }

    @Test fun pendingMailCannotKeepTheReceiverAliveIndefinitely() = kotlinx.coroutines.test.runTest {
        var reads = 0
        awaitBackgroundDelivery({ true }) { reads++; false }
        assertEquals(14, reads)
    }

    @Test fun failedReplyCanOnlyFillAnEmptyDraftInItsOriginalAccount() = runBlocking {
        val files = DraftFiles { error("No disk access needed") }
        var allowed = true
        var draft: JsonElement = JsonNull
        var fail = false
        var opening = false
        var incoming = message
        val writes = mutableListOf<JsonArray>()
        val client = FakeCoreClient { op, args ->
            assertEquals(4L, args[0].jsonPrimitive.long)
            when (op) {
                "get_full_chat_by_id" -> wire.encodeToJsonElement(chat)
                "get_message" -> wire.encodeToJsonElement(incoming)
                "get_draft" -> {
                    assertEquals("[4,17]", args.toString())
                    if (fail) throw CoreError(-2, "read")
                    if (opening) allowed = false
                    draft
                }
                "misc_set_draft" -> {
                    writes += args
                    JsonNull
                }
                else -> error(op)
            }
        }
        suspend fun recover() = client.saveFailedReply(route, "  Hi! ", files) { allowed }
        assertTrue(recover())
        assertEquals("[4,17,\"Hi!\",null,null,null,null]", writes.single().toString())
        draft = wire.encodeToJsonElement(message.copy(file = "/cache/doc.pdf", viewType = "File", text = ""))
        assertFalse(recover())
        fail = true
        assertTrue(runCatching { recover() }.isFailure)
        fail = false
        draft = JsonNull
        opening = true
        assertFalse(recover())
        assertFalse(recover())
        allowed = true
        incoming = message.copy(chatId = 20)
        assertTrue(runCatching { recover() }.isFailure)
        assertEquals(1, writes.size)
    }
}
